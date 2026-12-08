using Microsoft.EntityFrameworkCore;
using SmartTrip.Api.Data.PlaceEnrichment;
using System.Diagnostics;
using System.Text.Json;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikipedia;

namespace SmartTrip.Api.Integrations.Wikipedia;

public sealed record NameBatch(string Language, ResolveRequest[] Places);
public sealed record LocalizedName(int Index, string Name);
public sealed record NameBatchResult(LocalizedName[] Names, int? RetryAfterSeconds = null);

public sealed class PlaceNameClient(HttpClient http, IOptions<WikimediaOptions> options, WikimediaRequestGate gate, ILogger<PlaceNameClient> logger, IServiceScopeFactory scopes, IOptions<CatalogCacheOptions> cacheOptions)
{
    public async Task<NameBatchResult> GetAsync(NameBatch batch, CancellationToken ct)
    {
        var language = CatalogCacheKey.Language(batch.Language).Split('-')[0];
        if (batch.Places.Length > 20 || language.Any(c => c is < 'a' or > 'z'))
        {
            throw new ArgumentException("Invalid name batch.");
        }
        var result = new List<LocalizedName>();
        await using var scope = scopes.CreateAsyncScope();
        var catalog = scope.ServiceProvider.GetService<PlaceCatalogDbContext>();
        if (catalog is not null)
        {
            var originals = batch.Places.Select(x => CatalogCacheKey.NormalizeName(x.Name)).ToArray();
            var now = DateTimeOffset.UtcNow;
            var cached = await (from original in catalog.Names.AsNoTracking()
                join entity in catalog.Entities.AsNoTracking() on original.EntityId equals entity.Id
                join translated in catalog.Names.AsNoTracking() on entity.Id equals translated.EntityId
                where originals.Contains(original.NormalizedValue) && original.ExpiresAt > now && translated.ExpiresAt > now && translated.Language == language && translated.IsPreferred && entity.ExpiresAt > now
                orderby original.NormalizedValue, translated.Value
                select new { original.NormalizedValue, translated.Value, entity.Latitude, entity.Longitude }).Take(100).ToArrayAsync(ct);
            for (var index = 0; index < batch.Places.Length; index++)
            {
                var place = ResolveContract.Normalize(batch.Places[index]);
                var matches = cached.Where(x => x.NormalizedValue == CatalogCacheKey.NormalizeName(place.Name) && x.Latitude is not null && x.Longitude is not null &&
                    GeographicMatcher.WithinCandidateArea(place, new ResolveCoordinate(x.Latitude.Value, x.Longitude.Value))).Select(x => x.Value).Distinct().ToArray();
                if (matches.Length == 1)
                {
                    result.Add(new(index, matches[0]));
                }
            }
        }
        foreach (var chunk in batch.Places.Select((place, index) => (Place: ResolveContract.Normalize(place), Index: index)).Where(x => !result.Any(hit => hit.Index == x.Index)).Chunk(10))
        {
            if (string.IsNullOrWhiteSpace(options.Value.UserAgent))
            {
                return new NameBatchResult(result.ToArray(), 30);
            }
            IDisposable permit;
            try
            {
                permit = await gate.EnterAsync(ct);
            }
            catch (GeographicProviderUnavailableException error)
            {
                return new NameBatchResult(result.ToArray(), error.RetryAfter ?? 30);
            }
            using var grant = permit;
            var timer = Stopwatch.StartNew();
            using var request = new HttpRequestMessage(HttpMethod.Get, "https://en.wikipedia.org/w/api.php?action=query&format=json&formatversion=2&redirects=1&prop=coordinates|langlinks&coprimary=primary&coprop=globe&lllimit=20&lllang=" + language + "&titles=" + Uri.EscapeDataString(string.Join('|', chunk.Select(x => x.Place.Name))));
            request.Headers.TryAddWithoutValidation("User-Agent", options.Value.UserAgent);
            using var response = await http.SendAsync(request, ct);
            if ((int)response.StatusCode is 429 or 503)
            {
                var seconds = (int)Math.Clamp(response.Headers.RetryAfter?.Delta?.TotalSeconds ?? (response.Headers.RetryAfter?.Date - DateTimeOffset.UtcNow)?.TotalSeconds ?? 30, 1, int.MaxValue);
                gate.Cooldown(seconds);
                return new NameBatchResult(result.ToArray(), seconds);
            }
            if (!response.IsSuccessStatusCode)
            {
                return new NameBatchResult(result.ToArray(), 5);
            }
            await response.Content.LoadIntoBufferAsync(128 * 1024, ct);
            var bytes = await response.Content.ReadAsByteArrayAsync(ct);
            logger.LogDebug("Geographic HTTP operation=names count={Count} bytes={Bytes} elapsedMs={ElapsedMs}", chunk.Length, bytes.Length, timer.Elapsed.TotalMilliseconds);
            using var doc = JsonDocument.Parse(bytes);
            if (doc.RootElement.TryGetProperty("error", out _))
            {
                return new NameBatchResult(result.ToArray(), 5);
            }
            if (!doc.RootElement.TryGetProperty("query", out var query) || !query.TryGetProperty("pages", out var pages))
            {
                continue;
            }
            string Canonical(string name)
            {
                foreach (var field in new[] { "normalized", "redirects" })
                {
                    if (query.TryGetProperty(field, out var mappings))
                    {
                        foreach (var mapping in mappings.EnumerateArray())
                        {
                            if (CatalogCacheKey.NormalizeName(mapping.GetProperty("from").GetString()!) == CatalogCacheKey.NormalizeName(name))
                            {
                                name = mapping.GetProperty("to").GetString()!;
                            }
                        }
                    }
                }
                return CatalogCacheKey.NormalizeName(name);
            }
            foreach (var place in chunk)
            {
                foreach (var page in pages.EnumerateArray())
                {
                    if (!page.TryGetProperty("coordinates", out var coordinates) || coordinates.GetArrayLength() != 1 ||
                        CatalogCacheKey.NormalizeName(page.GetProperty("title").GetString()!) != Canonical(place.Place.Name))
                    {
                        continue;
                    }
                    if (page.GetProperty("ns").GetInt32() != 0 || coordinates[0].GetProperty("globe").GetString() != "earth")
                    {
                        continue;
                    }
                    var point = new ResolveCoordinate(coordinates[0].GetProperty("lat").GetDouble(), coordinates[0].GetProperty("lon").GetDouble());
                    if (GeographicMatcher.WithinCandidateArea(place.Place, point))
                    {
                        if (language == "en")
                        {
                            result.Add(new(place.Index, page.GetProperty("title").GetString()!));
                        }
                        else if (page.TryGetProperty("langlinks", out var links) && links.GetArrayLength() == 1)
                        {
                            result.Add(new(place.Index, links[0].GetProperty("title").GetString()!));
                        }
                    }
                }
            }
        }
        if (catalog is not null && result.Count > 0)
        {
            var originals = batch.Places.Select(x => CatalogCacheKey.NormalizeName(x.Name)).ToArray();
            var roots = await (from name in catalog.Names.AsNoTracking()
                join entity in catalog.Entities.AsNoTracking() on name.EntityId equals entity.Id
                where originals.Contains(name.NormalizedValue)
                select new { name.NormalizedValue, entity.Id, entity.Latitude, entity.Longitude, entity.Provenance.SourceId }).ToArrayAsync(ct);
            var ids = roots.Select(x => x.Id).Distinct().ToArray();
            var existing = await catalog.Names.Where(x => ids.Contains(x.EntityId) && x.Language == language).ToListAsync(ct);
            foreach (var translated in result)
            {
                var place = batch.Places[translated.Index];
                var matches = roots.Where(x => x.NormalizedValue == CatalogCacheKey.NormalizeName(place.Name) && x.Latitude is not null && x.Longitude is not null &&
                    GeographicMatcher.WithinCandidateArea(place, new ResolveCoordinate(x.Latitude.Value, x.Longitude.Value))).DistinctBy(x => x.Id).ToArray();
                if (matches.Length != 1)
                {
                    continue;
                }
                var root = matches[0];
                var normalized = CatalogCacheKey.NormalizeName(translated.Name);
                var row = existing.FirstOrDefault(x => x.EntityId == root.Id && x.NormalizedValue == normalized);
                if (row is null)
                {
                    row = new EntityName { EntityId = root.Id, Language = language, Value = translated.Name, NormalizedValue = normalized };
                    catalog.Names.Add(row);
                    existing.Add(row);
                }
                foreach (var other in existing.Where(x => x.EntityId == root.Id))
                {
                    other.IsPreferred = other == row;
                }
                row.IsPreferred = true;
                row.ExpiresAt = DateTimeOffset.UtcNow + cacheOptions.Value.FactsTtl;
                row.Provenance = new Provenance { Provider = CatalogProvider.Wikipedia, SourceId = root.SourceId,
                    SourceUrl = "https://en.wikipedia.org/wiki/" + Uri.EscapeDataString(place.Name.Replace(' ', '_')),
                    License = "CC BY-SA 4.0", LicenseUrl = "https://creativecommons.org/licenses/by-sa/4.0/", RetrievedAt = DateTimeOffset.UtcNow };
            }
            try
            {
                await catalog.SaveChangesAsync(ct);
            }
            catch (DbUpdateException)
            {
                catalog.ChangeTracker.Clear();
            }
        }
        return new NameBatchResult(result.ToArray());
    }
}
