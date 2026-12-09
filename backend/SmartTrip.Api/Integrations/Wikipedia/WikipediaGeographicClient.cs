using System.Diagnostics;
using System.Text.Json;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.Wikipedia;

// Destination lookup is unchanged; Place identity uses Wikidata independently of display language.
public sealed partial class WikipediaGeographicClient(HttpClient http, IOptions<WikimediaOptions> configuration,
    WikimediaRequestGate gate, TimeProvider clock, ILogger<WikipediaGeographicClient> logger) : IGeographicSource
{
    public Task<GeographicLookup> FindAsync(string name, string language, string? qid, CancellationToken ct) =>
        FindAsync(new ResolveRequest(null, name, "place", language), qid, ct);

    public async Task<GeographicLookup> FindAsync(ResolveRequest request, string? qid, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(configuration.Value.UserAgent))
        {
            throw new GeographicProviderUnavailableException("wikipedia_not_configured", 30);
        }
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(configuration.Value.TimeoutSeconds));
        try
        {
            return request.Kind == "place"
                ? await FindPlaceAsync(request, qid, deadline.Token, cancellationToken)
                : await FindPageAsync(request, qid, deadline.Token, cancellationToken);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new GeographicProviderUnavailableException(request.Kind == "place" ? "wikidata_timeout" : "wikipedia_timeout", 5);
        }
        catch (Exception error) when (error is HttpRequestException or JsonException or KeyNotFoundException or InvalidOperationException or FormatException)
        {
            throw new GeographicProviderUnavailableException(request.Kind == "place" ? "wikidata_unavailable" : "wikipedia_unavailable", 5);
        }
    }

    private async Task<GeographicLookup> FindPageAsync(ResolveRequest request, string? qid, CancellationToken ct, CancellationToken caller)
    {
        var requestedLanguage = request.Language.Split('-')[0];
        var cyrillic = request.Name.Any(c => c is >= '\u0400' and <= '\u04ff');
        var language = request.IdentificationLanguage ?? (cyrillic ? requestedLanguage is "uk" or "ru" or "bg" or "be" ? requestedLanguage : "uk" : "en");
        var entity = await Page(request, language, request.Name, ct);
        if (entity is not null && request.Kind == "place" && language != request.Language.Split('-')[0] &&
            entity.Sitelinks.FirstOrDefault(x => x.Wiki == request.Language.Split('-')[0] + "wiki") is { } localized)
        {
            try
            {
                using var optionalDeadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
                optionalDeadline.CancelAfter(TimeSpan.FromSeconds(3));
                var translated = await Page(request, request.Language.Split('-')[0], localized.Title, optionalDeadline.Token);
                if (translated is not null && translated.Qid == entity.Qid)
                {
                    entity = translated with { Names = translated.Names.Concat(entity.Names).Distinct().ToArray() };
                }
            }
            catch (OperationCanceledException) when (!caller.IsCancellationRequested)
            {
                // The primary article remains usable when the optional translation times out.
            }
            catch (Exception error) when (error is GeographicProviderUnavailableException or HttpRequestException or JsonException)
            {
                // Optional localized content cannot discard a confirmed primary article.
            }
        }
        if (entity is null || qid is not null && entity.Qid != qid)
        {
            return new([], false);
        }
        return new([entity], false);
    }

    private async Task<GeographicEntitySnapshot?> Page(ResolveRequest request, string language, string title, CancellationToken ct)
    {
        language = CatalogCacheKey.Language(language);
        if (language.Any(c => c is < 'a' or > 'z'))
        {
            return null;
        }
        var timer = Stopwatch.StartNew();
        using var permit = await gate.EnterAsync(ct);
        var queueMs = timer.Elapsed.TotalMilliseconds;
        using var message = new HttpRequestMessage(HttpMethod.Get, $"https://{language}.wikipedia.org/w/api.php?action=query&format=json&formatversion=2&redirects=1&prop=info|pageprops|coordinates|pageimages|langlinks" +
            (request.Kind == "place" ? "|extracts&exintro=1&explaintext=1&exchars=500&exlimit=1" : "") +
            "&ppprop=wikibase_item|wikibase-shortdesc|disambiguation&coprimary=primary&coprop=globe|type|country&piprop=name&pilicense=free&lllimit=1&lllang=" + Uri.EscapeDataString(request.Language.Split('-')[0]) + "&titles=" + Uri.EscapeDataString(title));
        message.Headers.TryAddWithoutValidation("User-Agent", configuration.Value.UserAgent);
        using var response = await http.SendAsync(message, ct);
        logger.LogDebug("Geographic HTTP operation=page status={Status} queueMs={QueueMs} elapsedMs={ElapsedMs}", (int)response.StatusCode, queueMs, timer.Elapsed.TotalMilliseconds);
        if ((int)response.StatusCode is 429 or 503)
        {
            var retry = (int)Math.Clamp(response.Headers.RetryAfter?.Delta?.TotalSeconds ?? (response.Headers.RetryAfter?.Date - clock.GetUtcNow())?.TotalSeconds ?? 30, 1, int.MaxValue);
            gate.Cooldown(retry);
            throw new GeographicProviderUnavailableException("wikipedia_unavailable", retry);
        }
        if (!response.IsSuccessStatusCode)
        {
            throw new GeographicProviderUnavailableException("wikipedia_unavailable", 5);
        }
        await response.Content.LoadIntoBufferAsync(128 * 1024, ct);
        var bytes = await response.Content.ReadAsByteArrayAsync(ct);
        logger.LogDebug("Geographic HTTP operation=page bytes={Bytes} elapsedMs={ElapsedMs}", bytes.Length, timer.Elapsed.TotalMilliseconds);
        using var doc = JsonDocument.Parse(bytes);
        if (doc.RootElement.TryGetProperty("error", out _))
        {
            throw new GeographicProviderUnavailableException("wikipedia_unavailable", 5);
        }
        if (!doc.RootElement.TryGetProperty("query", out var query) || !query.TryGetProperty("pages", out var pages) || pages.GetArrayLength() != 1)
        {
            return null;
        }
        var page = pages[0];
        if (page.GetProperty("ns").GetInt32() != 0 || page.TryGetProperty("missing", out _) || !page.TryGetProperty("pageprops", out var props) || props.TryGetProperty("disambiguation", out _) ||
            !props.TryGetProperty("wikibase_item", out var id) || id.GetString() is not { } entityQid || !ResolveContract.QidPattern().IsMatch(entityQid) ||
            !page.TryGetProperty("coordinates", out var coordinates) || coordinates.GetArrayLength() != 1)
        {
            return null;
        }
        var coordinate = coordinates[0];
        if (coordinate.GetProperty("globe").GetString() != "earth")
        {
            return null;
        }
        var point = new ResolveCoordinate(coordinate.GetProperty("lat").GetDouble(), coordinate.GetProperty("lon").GetDouble());
        var type = coordinate.TryGetProperty("type", out var value) ? value.GetString() : null;
        // GeoData often omits type. English article short descriptions supply
        // independent city evidence without fetching Wikidata entities or taxonomy.
        var shortDescription = props.TryGetProperty("wikibase-shortdesc", out var summary) ? summary.GetString() : null;
        var cityDescription = shortDescription is not null &&
            new[] { "City ", "City-", "Town ", "Municipality ", "Capital city ", "Capital of ", "Місто ", "Город ", "Столиця ", "Столица " }
                .Any(prefix => shortDescription.StartsWith(prefix, StringComparison.OrdinalIgnoreCase));
        var kind = type == "city" || type is null && cityDescription ? GeoEntityKind.City : GeoEntityKind.Place;
        if (request.Kind == "city" && kind != GeoEntityKind.City)
        {
            return null;
        }
        var canonical = page.GetProperty("title").GetString()!;
        var names = new List<GeographicName> { new(language, canonical, true) };
        foreach (var field in new[] { "redirects", "normalized" })
        {
            if (query.TryGetProperty(field, out var redirects))
            {
                foreach (var redirect in redirects.EnumerateArray())
                {
                    names.Add(new(language, redirect.GetProperty("from").GetString()!, false));
                }
            }
        }
        var links = new List<GeographicSitelink> { new(language + "wiki", canonical, $"https://{language}.wikipedia.org/wiki/" + Uri.EscapeDataString(canonical.Replace(' ', '_'))) };
        if (page.TryGetProperty("langlinks", out var langlinks))
        {
            foreach (var link in langlinks.EnumerateArray())
            {
                var lang = link.GetProperty("lang").GetString()!;
                var name = link.GetProperty("title").GetString()!;
                names.Add(new(lang, name, true));
                links.Add(new(lang + "wiki", name, $"https://{lang}.wikipedia.org/wiki/" + Uri.EscapeDataString(name.Replace(' ', '_'))));
            }
        }
        var metadata = new WikipediaMetadata(page.TryGetProperty("pageimage", out var image) ? image.GetString() : null,
            page.TryGetProperty("extract", out var extract) ? extract.GetString() : null, language, links[0].Url);
        var code = coordinate.TryGetProperty("country", out var country) ? country.GetString() : null;
        if (code is not { Length: 2 } || code.Any(c => c is < 'A' or > 'Z'))
        {
            code = null;
        }
        return new(entityQid, page.GetProperty("lastrevid").ToString(), names.ToArray(), [], [], code,
            [], [], point, [], links.ToArray(), CatalogKind: kind, RetrievedAt: clock.GetUtcNow(), Provider: CatalogProvider.Wikipedia, Metadata: metadata);
    }
}
