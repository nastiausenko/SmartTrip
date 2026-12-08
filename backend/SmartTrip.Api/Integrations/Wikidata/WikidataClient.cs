using System.Text.Json;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.Wikidata;

public sealed class WikidataClient(
    HttpClient http,
    IOptions<WikidataOptions> configuration,
    WikidataRequestGate gate,
    TimeProvider clock,
    ILogger<WikidataClient> logger
) : IWikidataClient {
    private readonly WikidataOptions options = configuration.Value;
    private const int MaxResponseBytes = 16 * 1024 * 1024;
    public async Task<WikidataLookup> FindAsync(string name, string language, string? qid, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(options.UserAgent)) throw new WikidataUnavailableException("wikidata_not_configured");
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(options.TimeoutSeconds));
        var ct = deadline.Token;
        var budget = options.MaxRequestsPerResolve;
        async Task<JsonDocument> Request(string query)
        {
            if (--budget < 0) throw new WikidataUnavailableException("wikidata_request_budget");
            using var permit = await gate.EnterAsync(ct);
            using var request = new HttpRequestMessage(HttpMethod.Get, "https://www.wikidata.org/w/api.php?format=json&formatversion=2&maxlag=5&" + query);
            request.Headers.TryAddWithoutValidation("User-Agent", options.UserAgent);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            var retry = response.Headers.RetryAfter?.Delta?.TotalSeconds ??
                (response.Headers.RetryAfter?.Date is { } date ? (date - clock.GetUtcNow()).TotalSeconds : 30);
            var retrySeconds = (int)Math.Clamp(Math.Ceiling(retry), 1, int.MaxValue);
            if ((int)response.StatusCode == 429 || (int)response.StatusCode == 503)
            {
                gate.Cooldown(retrySeconds);
                throw new WikidataUnavailableException("wikidata_rate_limited", retrySeconds);
            }
            if (!response.IsSuccessStatusCode) throw new WikidataUnavailableException("wikidata_unavailable");
            if (response.Content.Headers.ContentLength > MaxResponseBytes)
            {
                logger.LogWarning(
                    "Wikidata response exceeds size limit. ContentLength: {Length}, Limit: {Limit}",
                    response.Content.Headers.ContentLength,
                    MaxResponseBytes
                );

                throw new WikidataUnavailableException("wikidata_invalid_response");
            }
            await using var stream = await response.Content.ReadAsStreamAsync(ct);
            using var buffer = new MemoryStream();
            var block = new byte[8192];
            int read;
            while ((read = await stream.ReadAsync(block, ct)) > 0)
            {
                if (buffer.Length + read > MaxResponseBytes)
                {
                    logger.LogWarning(
                        "Wikidata response stream exceeds size limit. Limit: {Limit}",
                        MaxResponseBytes
                    );

                    throw new WikidataUnavailableException("wikidata_invalid_response");
                }
                buffer.Write(block, 0, read);
            }
            logger.LogInformation(
                "Wikidata response received. Status: {Status}, Size: {Size} bytes",
                (int)response.StatusCode,
                buffer.Length
            );
            var doc = JsonDocument.Parse(buffer.ToArray(), new JsonDocumentOptions { MaxDepth = 64 });
            if (doc.RootElement.TryGetProperty("error", out var error))
            {
                var code = String(error, "code");
                doc.Dispose();
                if (code is "maxlag" or "ratelimited") { gate.Cooldown(retrySeconds); throw new WikidataUnavailableException("wikidata_rate_limited", retrySeconds); }
                throw new WikidataUnavailableException("wikidata_unavailable");
            }
            return doc;
        }
        try
        {
            var ids = new HashSet<string>();
            var truncated = false;
            if (qid is not null) ids.Add(qid);
            else
            {
                // Search labels and aliases in the requested project language, then English.
                foreach (var lang in new[] { language.Split('-')[0], "en" }.Distinct())
                {
                    using var search = await Request($"action=wbsearchentities&type=item&limit={options.SearchLimit}&language={Uri.EscapeDataString(lang)}&search={Uri.EscapeDataString(name)}");
                    if (!search.RootElement.TryGetProperty("search", out var hits) || hits.ValueKind != JsonValueKind.Array) throw new JsonException();
                    foreach (var hit in hits.EnumerateArray()) if (String(hit, "id") is { } id && ResolveContract.QidPattern().IsMatch(id)) ids.Add(id); else throw new JsonException();
                    truncated |= search.RootElement.TryGetProperty("search-continue", out _) || hits.GetArrayLength() >= options.SearchLimit;
                }
            }
            if (ids.Count == 0) return new([], false);
            if (ids.Count > options.SearchLimit) truncated = true;
            using var document = await Request("action=wbgetentities&props=info|labels|aliases|claims|sitelinks/urls&ids=" + string.Join('|', ids.Take(options.SearchLimit)));
            var entities = Parse(document.RootElement, ids.Take(options.SearchLimit).ToArray());
            var allRelatedIds = entities.SelectMany(x => x.CountryQids.Concat(x.AdminQids)).Except(ids).Distinct().ToArray();
            var relatedIds = allRelatedIds.Take(40).ToArray();
            truncated |= allRelatedIds.Length > relatedIds.Length;
            WikidataEntity[] related = [];
            if (relatedIds.Length > 0)
            {
                using var context = await Request("action=wbgetentities&props=info|labels|aliases|claims&ids=" + string.Join('|', relatedIds));
                related = Parse(context.RootElement, relatedIds);
            }
            var all = entities.Concat(related).ToDictionary(x => x.Qid);
            return new(entities.Select(entity => entity with
            {
                CountryCode = CountryCode(entity.CountryQids.Select(id => all.GetValueOrDefault(id)?.CountryCode)),
                AdminNames = entity.AdminQids.SelectMany(id => all.GetValueOrDefault(id)?.Names.Select(x => x.Value) ?? []).Distinct().ToArray(),
                ContextEntities = related.Where(x => entity.AdminQids.Contains(x.Qid) || entity.CountryQids.Contains(x.Qid)).ToArray()
            }).ToArray(), truncated);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested) { throw new WikidataUnavailableException("wikidata_timeout"); }
        catch (HttpRequestException) { throw new WikidataUnavailableException("wikidata_unavailable"); }
        catch (Exception error) when (
            error is JsonException
                or InvalidOperationException
                or FormatException
                or OverflowException
                or ArgumentException
                or KeyNotFoundException
                or IOException)
        {
            logger.LogError(
                error,
                "Failed to process Wikidata response"
            );

            throw new WikidataUnavailableException("wikidata_invalid_response");
        }
    }

    private WikidataEntity[] Parse(JsonElement root, string[] expected)
    {
        if (!root.TryGetProperty("entities", out var entities) || entities.ValueKind != JsonValueKind.Object) throw new JsonException();
        if (expected.Any(id => !entities.TryGetProperty(id, out _)) || entities.EnumerateObject().Any(x => !expected.Contains(x.Name))) throw new JsonException();
        var result = new List<WikidataEntity>();
        foreach (var property in entities.EnumerateObject())
        {
            var item = property.Value;
            if (item.TryGetProperty("missing", out _)) continue;
            var id = String(item, "id");
            if (id is null || id != property.Name || !ResolveContract.QidPattern().IsMatch(id) || !item.TryGetProperty("lastrevid", out var revision) || !item.TryGetProperty("claims", out var claims)) throw new JsonException();
            if (!revision.TryGetInt64(out var revisionNumber) || revisionNumber <= 0) throw new JsonException();
            var names = new List<WikidataName>();
            foreach (var field in new[] { "labels", "aliases" })
                if (item.TryGetProperty(field, out var values))
                    foreach (var entry in values.EnumerateObject())
                    {
                        string language;
                        try { language = CatalogCacheKey.Language(entry.Name); } catch (ArgumentException) { continue; }
                        foreach (var text in field == "labels" ? new[] { entry.Value } : entry.Value.EnumerateArray().ToArray())
                            if (String(text, "value") is { Length: > 0 and <= 512 } value) names.Add(new(language, value, field == "labels"));
                    }
            if (names.Count > 2000) throw new JsonException();
            var facts = new Dictionary<string, string[]>();
            foreach (var key in new[] { "P31", "P17", "P131", "P18", "P373", "P856", "P297" })
                if (claims.TryGetProperty(key, out var statements))
                {
                    var values = new List<string>();
                    foreach (var statement in statements.EnumerateArray())
                    {
                        if (String(statement, "rank") == "deprecated" || !statement.TryGetProperty("mainsnak", out var snak) || String(snak, "snaktype") != "value" || !snak.TryGetProperty("datavalue", out var data)) continue;
                        var value = data.GetProperty("value");
                        var text = value.ValueKind == JsonValueKind.String ? value.GetString() : value.ValueKind == JsonValueKind.Object ? String(value, "id") : null;
                        if (text is { Length: > 0 and <= 512 }) values.Add(text);
                    }
                    var distinct = values.Distinct().ToArray();
                    if (distinct.Length > 32) throw new JsonException();
                    facts[key] = distinct;
                }
            ResolveCoordinate? coordinate = null;
            if (claims.TryGetProperty("P625", out var coordinates))
                foreach (var statement in coordinates.EnumerateArray().OrderByDescending(x => String(x, "rank") == "preferred"))
                {
                    if (String(statement, "rank") == "deprecated" || !statement.TryGetProperty("mainsnak", out var snak) || !snak.TryGetProperty("datavalue", out var data)) continue;
                    var value = data.GetProperty("value");
                    if (String(value, "globe") != "http://www.wikidata.org/entity/Q2") continue;
                    var lat = value.GetProperty("latitude").GetDouble(); var lon = value.GetProperty("longitude").GetDouble();
                    if (!double.IsFinite(lat) || !double.IsFinite(lon) || lat is < -90 or > 90 || lon is < -180 or > 180) throw new JsonException();
                    coordinate = new(lat, lon); break;
                }
            var sitelinks = new List<WikidataSitelink>();
            if (item.TryGetProperty("sitelinks", out var links))
                foreach (var link in links.EnumerateObject())
                    if (link.Name.EndsWith("wiki", StringComparison.Ordinal) && String(link.Value, "title") is { Length: > 0 and <= 512 } title &&
                        link.Name.Length <= 64 && String(link.Value, "url") is { Length: <= 4096 } url && Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme == "https" && uri.Host.EndsWith(".wikipedia.org", StringComparison.Ordinal))
                        sitelinks.Add(new(link.Name, title, url));
            var code = facts.GetValueOrDefault("P297")?.FirstOrDefault();
            if (code is not null && (code.Length != 2 || code.Any(c => c is < 'A' or > 'Z'))) code = null;
            result.Add(new(id, revision.ToString(), names.ToArray(), facts.GetValueOrDefault("P31") ?? [],
                facts.GetValueOrDefault("P17") ?? [], code, facts.GetValueOrDefault("P131") ?? [], [], coordinate, facts, sitelinks.ToArray(), RetrievedAt: clock.GetUtcNow()));
        }
        return result.ToArray();
    }
    private static string? CountryCode(IEnumerable<string?> values)
    {
        var codes = values.Where(x => x is not null).Distinct().ToArray();
        return codes.Length == 1 ? codes[0] : null;
    }
    private static string? String(JsonElement element, string name) => element.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
}
