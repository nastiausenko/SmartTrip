#region

using System.Diagnostics;
using System.Text.Json;
using Microsoft.Extensions.Caching.Memory;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Integrations.Wikipedia;

public sealed partial class WikipediaGeographicClient
{
    private const int CandidateLimit = 5;
    private const int CityTypeLimit = 32;
    private const string CityClass = "Q515";

    private async Task<GeographicLookup> FindEntityAsync(
        ResolveRequest request,
        string? qid,
        CancellationToken ct,
        CancellationToken caller)
    {
        GeographicMatchDiagnostics.Input(logger, request, "wikidata.lookup");
        logger.LogInformation("Geo discovery source=wikidata knownQid={Qid}", qid);
        string[] ids;
        bool truncated = false;
        bool searchContinues = false;
        if (qid is not null)
        {
            ids = [qid];
        }
        else
        {
            string term = request.Name.Replace("\\", "\\\\").Replace("\"", "\\\"");
            string search = "inlabel:\"" + term + "\" haswbstatement:P625";
            if (request.CountryCode is not null)
            {
                // Fetch the country identity in the same search/batch, rather than
                // hardcoding ISO-to-QID mappings or adding a fourth cold request.
                search = "(" + search + ") OR haswbstatement:P297=" + request.CountryCode;
            }

            int limit = CandidateLimit + (request.CountryCode is null ? 0 : 1);
            using var results = await EntityRequest(
                "https://www.wikidata.org/w/api.php?action=query&format=json&formatversion=2&list=search&srnamespace=0&srprop=&srlimit=" +
                limit + "&srsearch=" + Uri.EscapeDataString(search), "identity.search", 64 * 1024, ct);
            truncated = results.RootElement.TryGetProperty("continue", out _);
            searchContinues = truncated;
            string[] rawIds = results.RootElement.GetProperty("query").GetProperty("search").EnumerateArray()
                .Select(x => x.GetProperty("title").GetString()!).ToArray();
            ids = rawIds.Where(x => ResolveContract.QidPattern().IsMatch(x)).Distinct().Take(limit).ToArray();
            logger.LogInformation(
                "Geo discovery source=wikidata.search rawQids={RawQids} selectedQids={Qids} rawCount={RawCount} selectedCount={SelectedCount} searchContinue={SearchContinue}",
                string.Join(',', rawIds), string.Join(',', ids), rawIds.Length, ids.Length, searchContinues);
        }

        if (ids.Length == 0)
        {
            return new GeographicLookup([], false);
        }

        string language = request.Language.Split('-')[0];
        using var details = await EntityRequest(
            "https://www.wikidata.org/w/api.php?action=wbgetentities&format=json&ids=" + string.Join('|', ids) +
            "&props=labels|aliases|claims|sitelinks&sitefilter=" + Uri.EscapeDataString(language + "wiki"),
            "identity.entities", 2 * 1024 * 1024, ct);
        var entities = details.RootElement.GetProperty("entities");
        Dictionary<string, string> countryCodes = new();

        void ReadCountry(string id, JsonElement countryClaims)
        {
            string[] codes = ClaimValues(countryClaims, "P297").Where(x => x.ValueKind == JsonValueKind.String)
                .Select(x => x.GetString()!).Where(x => x.Length == 2 && x.All(c => c is >= 'A' and <= 'Z')).Distinct()
                .ToArray();
            if (codes.Length == 1)
            {
                countryCodes[id] = codes[0];
            }
        }

        void ReadCountries(JsonElement source)
        {
            foreach (var entry in source.EnumerateObject())
            {
                if (entry.Value.TryGetProperty("claims", out var countryClaims))
                {
                    ReadCountry(entry.Name, countryClaims);
                }
            }
        }

        ReadCountries(entities);
        if (qid is not null && request.CountryCode is not null && entities.TryGetProperty(qid, out var knownItem) &&
            knownItem.TryGetProperty("claims", out var knownClaims))
        {
            string[] missing = ClaimValues(knownClaims, "P17").Select(x => x.GetProperty("id").GetString()!)
                .Where(x => ResolveContract.QidPattern().IsMatch(x) && !countryCodes.ContainsKey(x)).Distinct()
                .ToArray();
            if (missing.Length == 1)
            {
                using var country =
                    await EntityRequest(
                        "https://www.wikidata.org/w/api.php?action=wbgetclaims&format=json&entity=" + missing[0] +
                        "&property=P297", "identity.country", 64 * 1024, ct);
                ReadCountry(missing[0], country.RootElement.GetProperty("claims"));
            }
            else if (missing.Length > 1)
            {
                using var countries =
                    await EntityRequest(
                        "https://www.wikidata.org/w/api.php?action=wbgetentities&format=json&ids=" +
                        string.Join('|', missing.Take(CandidateLimit)) + "&props=claims", "identity.country",
                        2 * 1024 * 1024, ct);
                ReadCountries(countries.RootElement.GetProperty("entities"));
            }
        }

        HashSet<string> expectedCountries =
            countryCodes.Where(x => x.Value == request.CountryCode).Select(x => x.Key).ToHashSet();
        bool countryUnverified = request.CountryCode is not null && expectedCountries.Count == 0;
        logger.LogInformation(
            "Geo country evidence source=wikidata requestedCountry={Country} expectedCountryQids={Qids} evidenceMissing={EvidenceMissing}",
            request.CountryCode, string.Join(',', expectedCountries), countryUnverified);
        Dictionary<string, WikidataTypeEvidence> cityTypes = request.Kind == "city"
            ? await CityTypes(entities, request, ct)
            : new Dictionary<string, WikidataTypeEvidence>();
        // The Action API cannot project individual claims in a batched entity request.
        // Bound candidates/body size, request no descriptions/revisions, and retain only needed facts.
        List<GeographicEntitySnapshot> candidates = new();
        foreach (string id in ids)
        {
            if (!entities.TryGetProperty(id, out var item) || item.TryGetProperty("missing", out _))
            {
                logger.LogInformation("Geo candidate source=wikidata.entities qid={Qid} rejection=entity_missing", id);
                continue;
            }

            GeographicName[] names = ReadNames(item);
            var claims = item.GetProperty("claims");
            ResolveCoordinate[] points = EntityCoordinates(claims);
            if (points.Length != 1)
            {
                logger.LogInformation(
                    "Geo candidate source=wikidata.entities qid={Qid} nameMatch={NameMatch} earthCoordinateCount={CoordinateCount} rejection=missing_or_multiple_earth_coordinates",
                    id, names.Any(x => GeographicMatcher.NameMatchesForDiagnostics(x.Value, request.Name, true)),
                    points.Length);
                continue;
            }

            string[] countries = ClaimValues(claims, "P17").Select(x => x.GetProperty("id").GetString()!)
                .Where(x => ResolveContract.QidPattern().IsMatch(x)).Distinct().ToArray();
            if (request.CountryCode is not null && expectedCountries.Count > 0 && countries.Length > 0 &&
                !countries.Any(expectedCountries.Contains))
            {
                var rejected = new GeographicEntitySnapshot(id, "", names.ToArray(), [], countries,
                    countries.Length == 1 ? countryCodes.GetValueOrDefault(countries[0]) : null,
                    [], [], points[0], [], [], CatalogKind: GeoEntityKind.Place);
                GeographicMatchDiagnostics.Candidate(logger, request, rejected, "wikidata.entities",
                    "source_country_conflict");
                continue;
            }

            string[] p18 = ClaimValues(claims, "P18").Where(x => x.ValueKind == JsonValueKind.String)
                .Select(x => x.GetString()!)
                .Where(x => !string.IsNullOrWhiteSpace(x) && x.Length <= 512).Distinct().Take(1).ToArray();
            string[] types = ClaimValues(claims, "P31").Select(x => x.GetProperty("id").GetString()!)
                .Where(x => ResolveContract.QidPattern().IsMatch(x)).Distinct().ToArray();
            var kind = request.Kind == "city" && types.Any(type =>
                cityTypes.TryGetValue(type, out var proof) && (type == CityClass || proof.Parents.Contains(CityClass)))
                ? GeoEntityKind.City
                : GeoEntityKind.Place;
            Dictionary<string, string[]> facts = new()
            {
                ["P18"] = p18, ["P17"] = countries,
            };
            if (request.Kind == "city")
            {
                facts["P31"] = types;
            }

            GeographicSitelink[] links = ReadLinks(item, language);
            var entity = new GeographicEntitySnapshot(id,
                item.TryGetProperty("lastrevid", out var revision) ? revision.ToString() : "",
                names.Distinct().ToArray(), types, countries,
                countries.Length == 1 ? countryCodes.GetValueOrDefault(countries[0]) : null, [], [], points[0], facts,
                links,
                CatalogKind: kind, RetrievedAt: clock.GetUtcNow(), Provider: CatalogProvider.Wikidata,
                TypeHierarchy: request.Kind == "city"
                    ? types.Where(cityTypes.ContainsKey).Select(type => cityTypes[type]).ToArray()
                    : null);
            candidates.Add(entity);
        }

        (string Status, GeographicEntitySnapshot[] Candidates) match =
            GeographicMatcher.Match(request, candidates, truncated);
        List<string> incompleteReasons = new();
        if (searchContinues)
        {
            incompleteReasons.Add("wikidata_search_continue");
        }

        if (countryUnverified)
        {
            incompleteReasons.Add("country_evidence_missing");
        }

        GeographicMatchDiagnostics.Match(logger, request, candidates, match, truncated, "wikidata.entities",
            string.Join('|', incompleteReasons));
        if (match.Status == "resolved" && request.Kind == "place")
        {
            var confirmed = match.Candidates[0];
            var localized = await LocalizePlace(confirmed, request.Language, ct, caller);
            candidates[candidates.FindIndex(x => x.Qid == confirmed.Qid)] = localized;
        }

        return new GeographicLookup(candidates.ToArray(), truncated);
    }

    private async Task<Dictionary<string, WikidataTypeEvidence>> CityTypes(
        JsonElement entities,
        ResolveRequest request,
        CancellationToken ct)
    {
        // Semantic ontology root, not a list of particular cities/country-specific classes.
        Dictionary<string, WikidataTypeEvidence> result = new()
        {
            [CityClass] = new WikidataTypeEvidence(CityClass, "", [], clock.GetUtcNow()),
        };
        string[] types = entities.EnumerateObject().Where(x => x.Value.TryGetProperty("claims", out _))
            .Where(x => ReadNames(x.Value).Any(name => GeographicMatcher.NamesMatch(name.Value, request.Name, false)))
            .Where(x => EntityCoordinates(x.Value.GetProperty("claims")) is { Length: 1 } points &&
                GeographicMatcher.WithinCandidateArea(request, points[0]))
            .Select(x =>
                ClaimValues(x.Value.GetProperty("claims"), "P31").Select(value => value.GetProperty("id").GetString()!)
                    .ToArray())
            .Where(values => !values.Contains(CityClass)).SelectMany(values => values)
            .Where(x => ResolveContract.QidPattern().IsMatch(x)).Distinct().ToArray();
        List<string> missing = new();
        foreach (string type in types.Where(x => x != CityClass))
        {
            if (taxonomyCache is not null &&
                taxonomyCache.TryGetValue<WikidataTypeEvidence>("city-type:v1:" + type, out var proof) &&
                proof is not null)
            {
                result[type] = proof;
            }
            else
            {
                missing.Add(type);
            }
        }

        if (missing.Count == 0)
        {
            return result;
        }

        // One bounded batch for missing immediate superclass evidence. No hierarchy walk.
        using var data =
            await EntityRequest(
                "https://www.wikidata.org/w/api.php?action=wbgetentities&format=json&props=claims&ids=" +
                string.Join('|', missing.Take(CityTypeLimit)), "identity.city_types", 1024 * 1024, ct);
        var rows = data.RootElement.GetProperty("entities");
        foreach (string type in missing.Take(CityTypeLimit))
        {
            string[] parents = rows.TryGetProperty(type, out var item) && item.TryGetProperty("claims", out var claims)
                ? ClaimValues(claims, "P279").Select(x => x.GetProperty("id").GetString()!)
                    .Where(x => ResolveContract.QidPattern().IsMatch(x)).Distinct().ToArray()
                : [];
            var proof = new WikidataTypeEvidence(type,
                item.ValueKind == JsonValueKind.Object && item.TryGetProperty("lastrevid", out var revision)
                    ? revision.ToString()
                    : "", parents, clock.GetUtcNow());
            taxonomyCache?.Set("city-type:v1:" + type, proof, new MemoryCacheEntryOptions
            {
                AbsoluteExpirationRelativeToNow = TimeSpan.FromDays(1), Size = 1,
            });
            result[type] = proof;
            bool city = parents.Contains(CityClass);
            logger.LogInformation("Geo city type qid={TypeQid} cityClassVerified={Verified}", type, city);
        }

        return result;
    }

    public async Task<GeographicEntitySnapshot> LocalizeAsync(
        GeographicEntitySnapshot entity,
        string language,
        CancellationToken ct)
    {
        if (entity.CatalogKind != GeoEntityKind.Place || entity.Provider != CatalogProvider.Wikidata)
        {
            return entity;
        }

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(configuration.Value.TimeoutSeconds));
        return await LocalizePlace(entity, language, deadline.Token, ct);
    }

    private async Task<GeographicEntitySnapshot> LocalizePlace(
        GeographicEntitySnapshot entity,
        string language,
        CancellationToken ct,
        CancellationToken caller)
    {
        string wikiLanguage = language.Split('-')[0];
        // The display language chooses a sitelink, never the identity search language.
        if (wikiLanguage.Any(c => c is < 'a' or > 'z'))
        {
            return entity;
        }

        try
        {
            var link = entity.Sitelinks.FirstOrDefault(x => x.Wiki == wikiLanguage + "wiki");
            if (link is null && entity.CatalogId is not null)
            {
                using var item = await EntityRequest(
                    "https://www.wikidata.org/w/api.php?action=wbgetentities&format=json&ids=" + entity.Qid +
                    "&props=sitelinks&sitefilter=" + wikiLanguage + "wiki", "description.sitelink", 64 * 1024, ct);
                GeographicSitelink[] links = ReadLinks(item.RootElement.GetProperty("entities").GetProperty(entity.Qid),
                    wikiLanguage);
                entity = entity with
                {
                    Sitelinks = entity.Sitelinks.Concat(links).DistinctBy(x => x.Wiki).ToArray(),
                };
                link = links.FirstOrDefault();
            }

            if (link is null)
            {
                // Explicit absence can be negatively cached by language without inventing a Wikipedia URL.
                return entity with
                {
                    Metadata = new WikipediaMetadata(null, null, language,
                        "https://www.wikidata.org/wiki/" + entity.Qid),
                };
            }

            using var optional = CancellationTokenSource.CreateLinkedTokenSource(ct);
            optional.CancelAfter(TimeSpan.FromSeconds(3));
            using var page = await EntityRequest(
                "https://" + wikiLanguage +
                ".wikipedia.org/w/api.php?action=query&format=json&formatversion=2&redirects=1&prop=extracts|pageprops|pageimages&piprop=name&pilicense=free&ppprop=wikibase_item&exintro=1&explaintext=1&exchars=500&titles=" +
                Uri.EscapeDataString(link.Title), "description.page", 64 * 1024, optional.Token);
            var result = page.RootElement.GetProperty("query").GetProperty("pages")[0];
            if (result.TryGetProperty("pageprops", out var props) &&
                props.TryGetProperty("wikibase_item", out var id) && id.GetString() == entity.Qid)
            {
                return entity with
                {
                    Metadata = new WikipediaMetadata(
                        result.TryGetProperty("pageimage", out var image) ? image.GetString() : null,
                        result.TryGetProperty("extract", out var text) ? text.GetString() : null, language, link.Url),
                };
            }

            logger.LogDebug("Place description qid={Qid} reason=article_qid_mismatch", entity.Qid);
        }
        catch (OperationCanceledException) when (!caller.IsCancellationRequested)
        {
            // Optional text never invalidates identity or creates a negative cache entry.
        }
        catch (Exception error) when (error is GeographicProviderUnavailableException or HttpRequestException
            or JsonException or KeyNotFoundException or InvalidOperationException)
        {
            logger.LogDebug("Place description qid={Qid} reason=temporarily_unavailable", entity.Qid);
        }

        return entity with
        {
            Metadata = null,
        };
    }

    private static GeographicName[] ReadNames(JsonElement item)
    {
        List<GeographicName> names = new();
        foreach (string field in new[]
            {
                "labels",
                "aliases",
            })
        {
            if (!item.TryGetProperty(field, out var values))
            {
                continue;
            }

            foreach (var entry in values.EnumerateObject())
            {
                foreach (var name in field == "labels"
                    ? new[]
                    {
                        entry.Value,
                    }
                    : entry.Value.EnumerateArray().ToArray())
                {
                    string? text = name.GetProperty("value").GetString();
                    if (!string.IsNullOrWhiteSpace(text) && text.Length <= 512 && entry.Name.Length <= 35)
                    {
                        names.Add(new GeographicName(entry.Name, text, field == "labels"));
                    }
                }
            }
        }

        return names.ToArray();
    }

    private static ResolveCoordinate[] EntityCoordinates(JsonElement claims)
    {
        return ClaimValues(claims, "P625")
            .Where(x => x.TryGetProperty("globe", out var globe) &&
                globe.GetString() == "http://www.wikidata.org/entity/Q2")
            .Select(x =>
                new ResolveCoordinate(x.GetProperty("latitude").GetDouble(), x.GetProperty("longitude").GetDouble()))
            .Where(x => double.IsFinite(x.Latitude) && double.IsFinite(x.Longitude) && x.Latitude is >= -90 and <= 90 &&
                x.Longitude is >= -180 and <= 180).Distinct().ToArray();
    }

    private static GeographicSitelink[] ReadLinks(JsonElement item, string language)
    {
        if (!item.TryGetProperty("sitelinks", out var links) || !links.TryGetProperty(language + "wiki", out var link))
        {
            return [];
        }

        string? title = link.GetProperty("title").GetString();
        return !string.IsNullOrWhiteSpace(title) && title.Length <= 512
            ?
            [
                new GeographicSitelink(language + "wiki", title,
                    "https://" + language + ".wikipedia.org/wiki/" + Uri.EscapeDataString(title.Replace(' ', '_'))),
            ]
            : [];
    }

    private static JsonElement[] ClaimValues(JsonElement claims, string property)
    {
        if (!claims.TryGetProperty(property, out var list))
        {
            return [];
        }

        JsonElement[] statements = list.EnumerateArray().Where(x => x.GetProperty("rank").GetString() != "deprecated" &&
            x.GetProperty("mainsnak").GetProperty("snaktype").GetString() == "value").ToArray();
        JsonElement[] preferred = statements.Where(x => x.GetProperty("rank").GetString() == "preferred").ToArray();
        return (preferred.Length > 0 ? preferred : statements)
            .Select(x => x.GetProperty("mainsnak").GetProperty("datavalue").GetProperty("value")).ToArray();
    }

    private async Task<JsonDocument> EntityRequest(
        string url,
        string operation,
        int maxBytes,
        CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(configuration.Value.UserAgent))
        {
            throw new GeographicProviderUnavailableException("wikimedia_not_configured", 30);
        }

        var timer = Stopwatch.StartNew();
        using var permit = await gate.EnterAsync(ct);
        using var message = new HttpRequestMessage(HttpMethod.Get, url);
        message.Headers.TryAddWithoutValidation("User-Agent", configuration.Value.UserAgent);
        using var response = await http.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, ct);
        logger.LogDebug("Place HTTP operation={Operation} status={Status} elapsedMs={ElapsedMs}", operation,
            (int)response.StatusCode, timer.Elapsed.TotalMilliseconds);
        int seconds =
            (int)Math.Clamp(
                response.Headers.RetryAfter?.Delta?.TotalSeconds ??
                (response.Headers.RetryAfter?.Date - clock.GetUtcNow())?.TotalSeconds ?? 30, 1, int.MaxValue);
        if ((int)response.StatusCode is 429 or 503)
        {
            gate.Cooldown(seconds);
            throw new GeographicProviderUnavailableException("wikimedia_rate_limited", seconds);
        }

        response.EnsureSuccessStatusCode();
        await response.Content.LoadIntoBufferAsync(maxBytes, ct);
        byte[] bytes = await response.Content.ReadAsByteArrayAsync(ct);
        logger.LogDebug("Place HTTP operation={Operation} bytes={Bytes} elapsedMs={ElapsedMs}", operation, bytes.Length,
            timer.Elapsed.TotalMilliseconds);
        var doc = JsonDocument.Parse(bytes);
        if (doc.RootElement.TryGetProperty("error", out var error))
        {
            bool rateLimited = error.TryGetProperty("code", out var code) &&
                code.GetString() is "maxlag" or "ratelimited";
            doc.Dispose();
            if (rateLimited)
            {
                gate.Cooldown(seconds);
            }

            throw new GeographicProviderUnavailableException("wikidata_unavailable", rateLimited ? seconds : 5);
        }

        return doc;
    }
}
