using System.Diagnostics;
using System.Text.Json;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikidata;

namespace SmartTrip.Api.Integrations.Wikipedia;

public interface IWikipediaDiscovery
{
    Task<string?> FindQidAsync(ResolveRequest request, CancellationToken cancellationToken);
}

// Candidate discovery only. Wikidata still verifies names, types and coordinates.
public sealed class WikipediaDiscoveryClient(HttpClient http, IOptions<WikidataOptions> configuration,
    WikidataRequestGate gate, ILogger<WikipediaDiscoveryClient> logger) : IWikipediaDiscovery
{
    public async Task<string?> FindQidAsync(ResolveRequest request, CancellationToken cancellationToken)
    {
        if (request.Coordinate is null)
        {
            return null;
        }
        var language = CatalogCacheKey.Language(request.Language).Split('-')[0];
        if (language.Length is < 2 or > 3 || language.Any(c => c is < 'a' or > 'z'))
        {
            return null;
        }
        var timing = Stopwatch.StartNew();
        using var permit = await gate.EnterAsync(cancellationToken);
        var queueMs = timing.Elapsed.TotalMilliseconds;
        timing.Restart();
        using var message = new HttpRequestMessage(HttpMethod.Get,
            $"https://{language}.wikipedia.org/w/api.php?action=query&format=json&formatversion=2&redirects=1&prop=pageprops|coordinates&ppprop=wikibase_item|disambiguation&coprimary=primary&coprop=globe&titles=" + Uri.EscapeDataString(request.Name));
        message.Headers.TryAddWithoutValidation("User-Agent", configuration.Value.UserAgent);
        using var response = await http.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        logger.LogDebug("Enrichment HTTP headers provider={Provider} operation={Operation} status={Status} queueMs={QueueMs} elapsedMs={ElapsedMs}",
            "wikipedia", "title.resolve", (int)response.StatusCode, queueMs, timing.Elapsed.TotalMilliseconds);
        if ((int)response.StatusCode is 429 or 503)
        {
            var delay = response.Headers.RetryAfter?.Delta?.TotalSeconds ??
                (response.Headers.RetryAfter?.Date is { } date ? (date - DateTimeOffset.UtcNow).TotalSeconds : 30);
            var seconds = (int)Math.Clamp(Math.Ceiling(delay), 1, int.MaxValue);
            gate.Cooldown(seconds);
            throw new WikidataUnavailableException("wikipedia_rate_limited", seconds);
        }
        if (!response.IsSuccessStatusCode)
        {
            return null;
        }
        const int maximumBytes = 64 * 1024;
        await response.Content.LoadIntoBufferAsync(maximumBytes, cancellationToken);
        var bytes = await response.Content.ReadAsByteArrayAsync(cancellationToken);
        logger.LogDebug("Enrichment HTTP provider={Provider} operation={Operation} status={Status} queueMs={QueueMs} elapsedMs={ElapsedMs} bytes={Bytes}",
            "wikipedia", "title.resolve", (int)response.StatusCode, queueMs, timing.Elapsed.TotalMilliseconds, bytes.Length);
        try
        {
            using var doc = JsonDocument.Parse(bytes);
            if (doc.RootElement.TryGetProperty("error", out _) || !doc.RootElement.TryGetProperty("query", out var query) ||
                !query.TryGetProperty("pages", out var pages) || pages.ValueKind != JsonValueKind.Array || pages.GetArrayLength() != 1)
            {
                return null;
            }
            var page = pages[0];
            if (page.TryGetProperty("missing", out _) || !page.TryGetProperty("ns", out var ns) || ns.GetInt32() != 0 ||
                !page.TryGetProperty("pageprops", out var props) || props.TryGetProperty("disambiguation", out _) ||
                !props.TryGetProperty("wikibase_item", out var item) || item.ValueKind != JsonValueKind.String ||
                item.GetString() is not { } qid || !ResolveContract.QidPattern().IsMatch(qid) ||
                !page.TryGetProperty("coordinates", out var coordinates) || coordinates.ValueKind != JsonValueKind.Array)
            {
                return null;
            }
            foreach (var coordinate in coordinates.EnumerateArray())
            {
                if (!coordinate.TryGetProperty("primary", out var primary) || primary.ValueKind != JsonValueKind.True ||
                    !coordinate.TryGetProperty("globe", out var globe) || globe.GetString() != "earth")
                {
                    continue;
                }
                var point = new ResolveCoordinate(coordinate.GetProperty("lat").GetDouble(), coordinate.GetProperty("lon").GetDouble());
                if (double.IsFinite(point.Latitude) && double.IsFinite(point.Longitude) && point.Latitude is >= -90 and <= 90 && point.Longitude is >= -180 and <= 180 &&
                    GeographicMatcher.WithinCandidateArea(request, new(qid, "", [], [], [], null, [], [], point, [], [])))
                {
                    return qid;
                }
            }
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        {
            // An unusable discovery response cannot confirm an identity.
        }
        return null;
    }
}
