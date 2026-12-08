using System.Diagnostics;
using System.Text.Json;
using SmartTrip.Api.Integrations.Wikipedia;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.Wikidata;

public sealed class WikidataClient(
    HttpClient http,
    IOptions<WikidataOptions> configuration,
    WikidataRequestGate gate,
    TimeProvider clock,
    ILogger<WikidataClient> logger,
    WikidataTypeCache? typeCache = null,
    IWikipediaDiscovery? discovery = null
) : IWikidataClient
{
    private readonly WikidataOptions options = configuration.Value;
    private const int MaxResponseBytes = 16 * 1024 * 1024;
    public Task<WikidataLookup> FindAsync(string name, string language, string? qid, CancellationToken cancellationToken) =>
        FindCoreAsync(name, language, qid, null, cancellationToken);

    public Task<WikidataLookup> FindAsync(ResolveRequest request, string? qid, CancellationToken cancellationToken) =>
        FindCoreAsync(request.Name, request.Language, qid, request, cancellationToken);

    private async Task<WikidataLookup> FindCoreAsync(string name, string language, string? qid, ResolveRequest? context, CancellationToken cancellationToken, bool allowDiscovery = true, int? remainingBudget = null)
    {
        if (string.IsNullOrWhiteSpace(options.UserAgent)) throw new WikidataUnavailableException("wikidata_not_configured");
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(options.TimeoutSeconds));
        var ct = deadline.Token;
        var budget = remainingBudget ?? options.MaxRequestsPerResolve;
        var siteFilter = "&sitefilter=" + Uri.EscapeDataString(string.Join('|', new[] { language.Split('-')[0] + "wiki", "enwiki" }.Distinct()));
        async Task<JsonDocument> Request(string query, string operation = "entities")
        {
            if (--budget < 0) throw new WikidataUnavailableException("wikidata_request_budget");
            var timing = Stopwatch.StartNew();
            using var permit = await gate.EnterAsync(ct);
            var queueMs = timing.Elapsed.TotalMilliseconds;
            timing.Restart();
            using var request = new HttpRequestMessage(HttpMethod.Get, "https://www.wikidata.org/w/api.php?format=json&formatversion=2&maxlag=5&" + query);
            request.Headers.TryAddWithoutValidation("User-Agent", options.UserAgent);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            var headersMs = timing.Elapsed.TotalMilliseconds;
            var retry = response.Headers.RetryAfter?.Delta?.TotalSeconds ??
                (response.Headers.RetryAfter?.Date is { } date ? (date - clock.GetUtcNow()).TotalSeconds : 30);
            var retrySeconds = (int)Math.Clamp(Math.Ceiling(retry), 1, int.MaxValue);
            if ((int)response.StatusCode == 429 || (int)response.StatusCode == 503)
            {
                logger.LogWarning("Wikidata upstream HTTP {Status} RetryAfterSeconds={RetryAfterSeconds} elapsedMs={ElapsedMs}", (int)response.StatusCode, retrySeconds, timing.Elapsed.TotalMilliseconds);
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
            var bodyMs = timing.Elapsed.TotalMilliseconds;
            var doc = JsonDocument.Parse(buffer.ToArray(), new JsonDocumentOptions { MaxDepth = 64 });
            logger.LogDebug("Enrichment HTTP provider={Provider} operation={Operation} status={Status} queueMs={QueueMs} headersMs={HeadersMs} bodyMs={BodyMs} parseMs={ParseMs} bytes={Bytes}",
                "wikidata", operation, (int)response.StatusCode, queueMs, headersMs, bodyMs - headersMs, timing.Elapsed.TotalMilliseconds - bodyMs, buffer.Length);
            if (doc.RootElement.TryGetProperty("error", out var error))
            {
                var code = String(error, "code");
                doc.Dispose();
                if (code is "maxlag" or "ratelimited")
                {
                    logger.LogWarning("Wikidata upstream API code={Code} RetryAfterSeconds={RetryAfterSeconds}", code, retrySeconds);
                    gate.Cooldown(retrySeconds);
                    throw new WikidataUnavailableException("wikidata_rate_limited", retrySeconds);
                }
                throw new WikidataUnavailableException("wikidata_unavailable");
            }
            return doc;
        }
        try
        {
            var ids = new HashSet<string>();
            var truncated = false;
            var discovered = false;
            if (allowDiscovery && qid is null && context?.Coordinate is not null && discovery is not null)
            {
                budget--;
                try
                {
                    if (await discovery.FindQidAsync(context, ct) is { } candidate)
                    {
                        qid = candidate;
                        discovered = true;
                    }
                }
                catch (HttpRequestException)
                {
                    // Discovery is optional; the Wikidata fallback remains available.
                }
            }
            if (qid is not null) ids.Add(qid);
            else
            {
                // Search labels and aliases in the requested project language, then English.
                foreach (var lang in new[] { language.Split('-')[0], "en" }.Distinct())
                {
                    using var search = await Request($"action=wbsearchentities&type=item&limit={options.SearchLimit}&language={Uri.EscapeDataString(lang)}&search={Uri.EscapeDataString(name)}", "search");
                    if (!search.RootElement.TryGetProperty("search", out var hits) || hits.ValueKind != JsonValueKind.Array) throw new JsonException();
                    foreach (var hit in hits.EnumerateArray()) if (String(hit, "id") is { } id && ResolveContract.QidPattern().IsMatch(id)) ids.Add(id); else throw new JsonException();
                    truncated |= search.RootElement.TryGetProperty("search-continue", out _);
                }
            }
            if (ids.Count == 0) return new([], false);
            if (ids.Count > options.SearchLimit) truncated = true;
            using var document = await Request("action=wbgetentities&props=info|labels|aliases|claims|sitelinks/urls&ids=" + string.Join('|', ids.Take(options.SearchLimit)) + siteFilter);
            var entities = Parse(document.RootElement, ids.Take(options.SearchLimit).ToArray());
            // Discard unrelated search hits before requesting their administrative context.
            if (context is not null && (qid is null || discovered))
            {
                entities = entities.Where(x => GeographicMatcher.WithinCandidateArea(context, x) &&
                    x.Names.Any(n => CatalogCacheKey.NormalizeName(n.Value) == CatalogCacheKey.NormalizeName(name))).ToArray();
            }
            // Exact Wikipedia page + Wikidata name/coordinate verification does not need
            // unrelated admin claims. Country/admin hints are still independently verified.
            var needsCountry = !discovered || context?.CountryCode is not null ||
                context is not null && entities.Any(entity => GeographicMatcher.NeedsCountryForPlaceConfirmation(context, entity));
            var allRelatedIds = entities.SelectMany(x => (needsCountry ? x.CountryQids : [])
                .Concat(context is null || context.AdminName is not null || !discovered ? x.AdminQids : [])).Except(ids).Distinct().ToArray();
            var compactCountries = new List<WikidataEntity>();
            if (discovered && needsCountry)
            {
                foreach (var countryId in entities.SelectMany(x => x.CountryQids).Except(ids).Distinct().Take(4))
                {
                    using var countryDocument = await Request("action=wbgetclaims&property=P297&entity=" + countryId, "country.iso");
                    if (countryDocument.RootElement.TryGetProperty("claims", out var countryClaims) && countryClaims.TryGetProperty("P297", out var codes))
                    {
                        var values = codes.EnumerateArray().Where(x => String(x, "rank") != "deprecated")
                            .Select(x => x.TryGetProperty("mainsnak", out var snak) && snak.TryGetProperty("datavalue", out var data) && data.TryGetProperty("value", out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null)
                            .Where(x => x is { Length: 2 } && x.All(c => c is >= 'A' and <= 'Z')).Distinct().ToArray();
                        if (values.Length == 1)
                        {
                            compactCountries.Add(new(countryId, "", [], [], [], values[0], [], [], null,
                                new() { ["P297"] = [values[0]!] }, [], RetrievedAt: clock.GetUtcNow()));
                        }
                    }
                }
            }
            var relatedIds = allRelatedIds.Except(compactCountries.Select(x => x.Qid)).Take(40).ToArray();
            truncated |= allRelatedIds.Length > relatedIds.Length + compactCountries.Count;
            WikidataEntity[] related = [];
            if (relatedIds.Length > 0)
            {
                using var contextDocument = await Request("action=wbgetentities&props=info|labels|aliases|claims&ids=" + string.Join('|', relatedIds), "context");
                related = Parse(contextDocument.RootElement, relatedIds);
            }
            // Constituent countries can delegate their ISO code to the sovereign state (P17).
            // Follow one independently sourced hop; never infer a code from the request.
            related = related.Concat(compactCountries).ToArray();
            var countryNodes = related.Where(x => x.CountryCode is null && entities.Any(e => e.CountryQids.Contains(x.Qid))).ToArray();
            var parentIds = countryNodes.SelectMany(x => x.CountryQids).Except(ids).Except(related.Select(x => x.Qid)).Distinct().Take(10).ToArray();
            if (parentIds.Length > 0 && budget > 0)
            {
                using var parentsDocument = await Request("action=wbgetentities&props=info|labels|aliases|claims&ids=" + string.Join('|', parentIds), "country");
                var parents = Parse(parentsDocument.RootElement, parentIds);
                related = related.Select(node => node with
                {
                    CountryCode = node.CountryCode ?? CountryCode(node.CountryQids.Select(id => parents.FirstOrDefault(x => x.Qid == id)?.CountryCode))
                }).Concat(parents).ToArray();
            }
            foreach (var candidate in entities.Where(x => x.Coordinate is not null))
            {
                logger.LogDebug("Wikidata input candidate {Qid} types={Types} countryQids={Countries}",
                    candidate.Qid, string.Join(',', candidate.Types), string.Join(',', candidate.CountryQids));
            }
            foreach (var country in related.Where(x => entities.Any(e => e.CountryQids.Contains(x.Qid))))
            {
                logger.LogDebug("Wikidata ISO source {Qid} code={CountryCode}", country.Qid, country.CountryCode);
            }
            // Only inspect classes of exact-name, coordinate-bearing geographic candidates.
            // Three batched ancestry levels and forty nodes keep discovery within its budget.
            var hierarchy = new Dictionary<string, WikidataTypeEvidence>();
            var frontier = entities.Where(x => x.Coordinate is not null &&
                x.Names.Any(n => CatalogCacheKey.NormalizeName(n.Value) == CatalogCacheKey.NormalizeName(name)) &&
                GeographicMatcher.Kind(x) is null && (context is null || GeographicMatcher.WithinCandidateArea(context, x))).SelectMany(x => x.Types).Distinct().ToArray();
            for (var depth = 0; depth < 3 && frontier.Length > 0 && budget > 0; depth++)
            {
                var idsToRead = frontier.Where(x => !hierarchy.ContainsKey(x) && !GeographicMatcher.IsRecognizedType(x))
                    .Take(Math.Max(0, 40 - hierarchy.Count)).ToArray();
                if (idsToRead.Length == 0)
                {
                    break;
                }
                foreach (var id in idsToRead)
                {
                    if (typeCache?.Find(id, clock.GetUtcNow()) is { } hit)
                    {
                        hierarchy[id] = hit;
                    }
                }
                var missing = idsToRead.Where(x => !hierarchy.ContainsKey(x)).ToArray();
                if (missing.Length > 0)
                {
                    using var types = await Request("action=wbgetentities&props=info|claims&ids=" + string.Join('|', missing), "types");
                    foreach (var node in Parse(types.RootElement, missing))
                    {
                        var evidence = new WikidataTypeEvidence(node.Qid, node.Revision,
                            node.Facts.GetValueOrDefault("P279") ?? [], node.RetrievedAt);
                        hierarchy[node.Qid] = evidence;
                        typeCache?.Store(evidence);
                    }
                }
                if (entities.All(entity => GeographicMatcher.Kind(entity with { TypeHierarchy = hierarchy.Values.ToArray() }) is { } kind &&
                    (context is null || kind == (context.Kind == "city" ? GeoEntityKind.City : GeoEntityKind.Place))))
                {
                    break;
                }
                frontier = idsToRead.SelectMany(id => hierarchy.GetValueOrDefault(id)?.Parents ?? []).Distinct().ToArray();
            }
            var all = entities.Concat(related).ToDictionary(x => x.Qid);
            foreach (var entity in entities.Where(x => x.Coordinate is not null))
            {
                logger.LogDebug("Wikidata candidate {Qid} types={Types} countryQids={Countries} typeKind={Kind}",
                    entity.Qid, string.Join(',', entity.Types), string.Join(',', entity.CountryQids), GeographicMatcher.Kind(entity with { TypeHierarchy = hierarchy.Values.ToArray() }));
            }
            foreach (var contextEntity in related.Where(x => entities.Any(e => e.CountryQids.Contains(x.Qid))))
            {
                logger.LogDebug("Wikidata country {Qid} iso={CountryCode}", contextEntity.Qid, contextEntity.CountryCode);
            }
            logger.LogDebug("Wikidata lookup candidates={Count} truncated={Truncated} typeNodes={TypeNodes}", entities.Length, truncated, hierarchy.Count);
            var lookup = new WikidataLookup(entities.Select(entity => entity with
            {
                CountryCode = CountryCode(entity.CountryQids.Select(id => all.GetValueOrDefault(id)?.CountryCode)),
                AdminNames = entity.AdminQids.SelectMany(id => all.GetValueOrDefault(id)?.Names.Select(x => x.Value) ?? []).Distinct().ToArray(),
                TypeHierarchy = hierarchy.Values.ToArray(),
                ContextEntities = related.Where(x => entity.AdminQids.Contains(x.Qid) || entity.CountryQids.Contains(x.Qid) ||
                    countryNodes.Where(n => entity.CountryQids.Contains(n.Qid)).SelectMany(n => n.CountryQids).Contains(x.Qid)).ToArray()
            }).ToArray(), truncated);
            if (discovered && context is not null && GeographicMatcher.Match(context, lookup.Entities).Status != "resolved")
            {
                if (budget >= 2)
                {
                    return await FindCoreAsync(name, language, null, context, ct, false, budget);
                }
                return lookup with { Truncated = true };
            }
            return lookup;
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
            foreach (var key in new[] { "P31", "P279", "P17", "P131", "P18", "P373", "P856", "P297" })
                if (claims.TryGetProperty(key, out var statements))
                {
                    var values = new List<string>();
                    var currentOnly = key is "P17" or "P131";
                    var preferred = currentOnly && statements.EnumerateArray().Any(x => String(x, "rank") == "preferred");
                    foreach (var statement in statements.EnumerateArray())
                    {
                        if (currentOnly && (preferred && String(statement, "rank") != "preferred" || HasEnded(statement)))
                        {
                            continue;
                        }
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
    private bool HasEnded(JsonElement statement)
    {
        if (!statement.TryGetProperty("qualifiers", out var qualifiers) || !qualifiers.TryGetProperty("P582", out var ends))
        {
            return false;
        }
        foreach (var end in ends.EnumerateArray())
        {
            if (end.TryGetProperty("datavalue", out var data) && data.TryGetProperty("value", out var value) &&
                String(value, "time") is { } time && DateTimeOffset.TryParse(time.TrimStart('+'), out var date) && date <= clock.GetUtcNow())
            {
                return true;
            }
        }
        return false;
    }

    private static string? CountryCode(IEnumerable<string?> values)
    {
        var codes = values.Where(x => x is not null).Distinct().ToArray();
        return codes.Length == 1 ? codes[0] : null;
    }
    private static string? String(JsonElement element, string name) => element.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
}
