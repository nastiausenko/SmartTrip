using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.WikimediaCommons;

public sealed class CommonsClient(HttpClient http, IOptions<CommonsOptions> configuration, CommonsRequestGate gate, TimeProvider clock, ILogger<CommonsClient>? logger = null) : ICommonsClient
{
    private const int MaxResponseBytes = 2 * 1024 * 1024;
    private readonly CommonsOptions options = configuration.Value;

    public async Task<CommonsLookup> FindPhotosAsync(PhotoEntityContext entity, CancellationToken cancellationToken)
    {
        if (!ResolveContract.QidPattern().IsMatch(entity.Qid))
        {
            throw new ArgumentException("A confirmed Wikidata QID is required.");
        }

        if (string.IsNullOrWhiteSpace(options.UserAgent))
        {
            throw new CommonsUnavailableException("commons_not_configured");
        }

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(options.TimeoutSeconds));
        var budget = options.MaxRequestsPerFetch;
        var candidates = new Dictionary<long, FileCandidate>();
        var primary = new List<CommonsPhoto>();

        async Task<JsonDocument> Request(string query)
        {
            budget--;
            if (budget < 0)
            {
                throw new CommonsUnavailableException("commons_request_budget");
            }

            return await RequestAsync(query, deadline.Token);
        }

        try
        {
            if (entity.PrimaryFiles.Length > 0)
            {
                var titles = entity.PrimaryFiles.Take(2).Select(x => "File:" + x.Replace('_', ' '));
                using var document = await Request("action=query&redirects=1&titles=" + Uri.EscapeDataString(string.Join('|', titles)) + ImageQuery());
                foreach (var file in ParseFiles(document.RootElement, true))
                {
                    candidates[file.PageId] = file;
                    if (ToPhoto(file, "https://www.wikidata.org/wiki/" + entity.Qid) is { } photo)
                    {
                        primary.Add(photo);
                    }
                }
            }

            if (entity.PrimaryOnly && primary.Count > 0)
            {
                return new CommonsLookup(primary.Take(1).ToArray(), true);
            }

            // Discovery is tied to a QID, never a free-text place-name search.
            using (var document = await Request("action=query&generator=search&gsrnamespace=6&gsrlimit=" + options.MaxCandidates +
                "&gsrsearch=" + Uri.EscapeDataString("haswbstatement:P180=" + entity.Qid + " filetype:bitmap") + ImageQuery()))
            {
                foreach (var file in ParseFiles(document.RootElement, false))
                {
                    candidates.TryAdd(file.PageId, file);
                }
            }

            var deferCategory = entity.PrimaryOnly && candidates.Values.Any(file => !file.Primary &&
                ToPhoto(file, "https://www.wikidata.org/wiki/" + entity.Qid) is not null);
            if (!deferCategory && entity.Categories.FirstOrDefault() is { } category)
            {
                using var document = await Request("action=query&generator=categorymembers&gcmnamespace=6&gcmtype=file&gcmlimit=" + options.MaxCandidates +
                    "&gcmtitle=" + Uri.EscapeDataString("Category:" + category) + ImageQuery());
                foreach (var file in ParseFiles(document.RootElement, false))
                {
                    candidates.TryAdd(file.PageId, file);
                }
            }

            var additional = candidates.Values.Where(x => !x.Primary).Take(options.MaxCandidates * 2).ToArray();
            var verified = new List<CommonsPhoto>();
            if (additional.Length > 0)
            {
                var ids = additional.Select(x => "M" + x.PageId);
                using var document = await Request("action=wbgetentities&props=claims&ids=" + string.Join('|', ids));
                if (!document.RootElement.TryGetProperty("entities", out var entities) || entities.ValueKind != JsonValueKind.Object)
                {
                    throw new JsonException();
                }

                foreach (var file in additional)
                {
                    var mediaId = "M" + file.PageId;
                    if (!entities.TryGetProperty(mediaId, out var media))
                    {
                        throw new JsonException();
                    }

                    if (media.TryGetProperty("missing", out _))
                    {
                        continue;
                    }

                    if (Depicts(media, entity.Qid) && ToPhoto(file, "https://commons.wikimedia.org/wiki/Special:EntityData/" + mediaId) is { } photo)
                    {
                        verified.Add(photo);
                    }
                }
            }

            var photos = primary.Concat(verified.OrderBy(x => x.ProviderId, StringComparer.Ordinal))
                .DistinctBy(x => x.ProviderId)
                .DistinctBy(x => x.Checksum is { } checksum ? "sha1:" + checksum : x.ProviderId).Take(entity.PrimaryOnly ? 1 : options.MaxPhotos).ToArray();
            if (deferCategory && photos.Length == 0)
            {
                return new CommonsLookup([], false, "commons_candidates_unverified", 60);
            }
            return new CommonsLookup(photos, true);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return PartialOrThrow("commons_timeout");
        }
        catch (CommonsUnavailableException error)
        {
            return PartialOrThrow(error.Code, error.RetryAfterSeconds);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or OverflowException or ArgumentException)
        {
            return PartialOrThrow("commons_invalid_response");
        }
        catch (Exception error) when (error is HttpRequestException or IOException)
        {
            return PartialOrThrow("commons_unavailable");
        }

        CommonsLookup PartialOrThrow(string code, int? retryAfter = null)
        {
            if (primary.Count > 0)
            {
                return new CommonsLookup(primary.Take(entity.PrimaryOnly ? 1 : options.MaxPhotos).ToArray(), false, code, retryAfter);
            }

            throw new CommonsUnavailableException(code, retryAfter);
        }
    }

    private string ImageQuery()
    {
        return "&prop=imageinfo|info&iiprop=url|size|mime|mediatype|sha1|timestamp|extmetadata|metadata&iiurlwidth=" + options.ThumbnailWidth +
            "&iiextmetadatalanguage=en&iiextmetadatafilter=Artist|Credit|Attribution|LicenseShortName|LicenseUrl|Restrictions|ImageDescription|Categories|ObjectName";
    }

    private async Task<JsonDocument> RequestAsync(string query, CancellationToken cancellationToken)
    {
        var timing = Stopwatch.StartNew();
        using var permit = await gate.EnterAsync(cancellationToken);
        var queueMs = timing.Elapsed.TotalMilliseconds;
        timing.Restart();
        using var request = new HttpRequestMessage(HttpMethod.Get, "https://commons.wikimedia.org/w/api.php?format=json&formatversion=2&maxlag=5&" + query);
        request.Headers.TryAddWithoutValidation("User-Agent", options.UserAgent);
        using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        var headersMs = timing.Elapsed.TotalMilliseconds;
        var retry = response.Headers.RetryAfter?.Delta?.TotalSeconds ??
            (response.Headers.RetryAfter?.Date is { } date ? (date - clock.GetUtcNow()).TotalSeconds : 30);
        var seconds = (int)Math.Clamp(Math.Ceiling(retry), 1, int.MaxValue);
        if ((int)response.StatusCode is 429 or 503)
        {
            logger?.LogWarning("Commons upstream HTTP {Status} RetryAfterSeconds={RetryAfterSeconds} elapsedMs={ElapsedMs}", (int)response.StatusCode, seconds, timing.Elapsed.TotalMilliseconds);
            gate.Cooldown(seconds);
            throw new CommonsUnavailableException("commons_rate_limited", seconds);
        }

        if (!response.IsSuccessStatusCode)
        {
            throw new CommonsUnavailableException("commons_unavailable");
        }

        if (response.Content.Headers.ContentLength > MaxResponseBytes)
        {
            throw new CommonsUnavailableException("commons_invalid_response");
        }

        await using var stream = await response.Content.ReadAsStreamAsync(cancellationToken);
        using var buffer = new MemoryStream();
        var block = new byte[8192];
        int read;
        while ((read = await stream.ReadAsync(block, cancellationToken)) > 0)
        {
            if (buffer.Length + read > MaxResponseBytes)
            {
                throw new CommonsUnavailableException("commons_invalid_response");
            }

            buffer.Write(block, 0, read);
        }

        var bodyMs = timing.Elapsed.TotalMilliseconds;
        var document = JsonDocument.Parse(buffer.ToArray(), new JsonDocumentOptions { MaxDepth = 64 });
        var operation = query.Contains("generator=search", StringComparison.Ordinal) ? "depicts" :
            query.Contains("generator=categorymembers", StringComparison.Ordinal) ? "category" :
            query.Contains("action=wbgetentities", StringComparison.Ordinal) ? "mediaInfo" : "primary";
        logger?.LogDebug("Enrichment HTTP provider={Provider} operation={Operation} status={Status} queueMs={QueueMs} headersMs={HeadersMs} bodyMs={BodyMs} parseMs={ParseMs} bytes={Bytes}",
            "commons", operation, (int)response.StatusCode, queueMs, headersMs, bodyMs - headersMs, timing.Elapsed.TotalMilliseconds - bodyMs, buffer.Length);
        if (document.RootElement.TryGetProperty("error", out var error))
        {
            var code = Text(error, "code");
            document.Dispose();
            if (code is "maxlag" or "ratelimited")
            {
                logger?.LogWarning("Commons upstream API code={Code} RetryAfterSeconds={RetryAfterSeconds}", code, seconds);
                gate.Cooldown(seconds);
                throw new CommonsUnavailableException("commons_rate_limited", seconds);
            }

            throw new CommonsUnavailableException("commons_unavailable");
        }

        return document;
    }

    private IEnumerable<FileCandidate> ParseFiles(JsonElement root, bool primary)
    {
        if (!root.TryGetProperty("query", out var query))
        {
            // A successful generator with no matches omits query entirely.
            if (root.TryGetProperty("batchcomplete", out _))
            {
                yield break;
            }

            throw new JsonException();
        }

        if (!query.TryGetProperty("pages", out var pages) || pages.ValueKind != JsonValueKind.Array || pages.GetArrayLength() > options.MaxCandidates + 2)
        {
            throw new JsonException();
        }

        foreach (var page in pages.EnumerateArray())
        {
            if (page.TryGetProperty("missing", out _))
            {
                continue;
            }

            var pageId = page.GetProperty("pageid").GetInt64();
            if (pageId <= 0 || page.GetProperty("ns").GetInt32() != 6)
            {
                throw new JsonException();
            }

            if (!page.TryGetProperty("imageinfo", out var images) || images.GetArrayLength() == 0)
            {
                continue;
            }

            yield return new FileCandidate(pageId, page.GetProperty("title").GetString() ?? "", images[0].Clone(), primary,
                page.TryGetProperty("lastrevid", out var revision) ? revision.GetInt64().ToString(CultureInfo.InvariantCulture) : Text(images[0], "timestamp") ?? "");
        }
    }

    private CommonsPhoto? ToPhoto(FileCandidate file, string evidenceUrl)
    {
        var info = file.Info;
        if (!info.TryGetProperty("extmetadata", out var metadata))
        {
            return null;
        }

        string Meta(string key)
        {
            return metadata.TryGetProperty(key, out var field) ? CommonsPhotoPolicy.PlainText(Text(field, "value") ?? "") : "";
        }

        var mime = Text(info, "mime") ?? "";
        var description = Meta("ImageDescription");
        var photographicEvidence = info.TryGetProperty("metadata", out var exif) && exif.ValueKind == JsonValueKind.Array &&
            exif.EnumerateArray().Any(x => Text(x, "name") is "Model" or "DateTimeOriginal" or "Make");
        if (!CommonsPhotoPolicy.IsPhotograph(mime, file.Title, Meta("Categories"), description, photographicEvidence))
        {
            return null;
        }

        var license = Meta("LicenseShortName");
        var licenseUrl = CommonsPhotoPolicy.LicenseUrl(license, Meta("LicenseUrl"), Meta("Restrictions"));
        var author = Meta("Artist");
        var authorUrl = metadata.TryGetProperty("Artist", out var artist) ? CommonsPhotoPolicy.AuthorUrl(Text(artist, "value") ?? "") : null;
        var width = info.GetProperty("width").GetInt32();
        var height = info.GetProperty("height").GetInt32();
        if (licenseUrl is null || author.Length is 0 or > 1024 || width < 320 || height < 200)
        {
            return null;
        }

        var original = SafeUrl(Text(info, "url"), true);
        var thumbnail = SafeUrl(Text(info, "thumburl"), true) ?? (width <= options.ThumbnailWidth ? original : null);
        var source = SafeUrl(Text(info, "descriptionurl"), false);
        if (original is null || thumbnail is null || source is null)
        {
            throw new JsonException();
        }

        var attribution = string.Join(" · ", new[] { file.Title, author, authorUrl ?? "", Meta("Credit"), Meta("Attribution"), license, licenseUrl, source }.Where(x => !string.IsNullOrWhiteSpace(x)).Distinct());
        if (attribution.Length > 4096)
        {
            return null;
        }

        var checksum = Text(info, "sha1");
        if (checksum is not null && (checksum.Length is 0 or > 64 || checksum.Any(c => !char.IsAsciiLetterOrDigit(c))))
        {
            throw new JsonException();
        }

        return new CommonsPhoto("M" + file.PageId.ToString(CultureInfo.InvariantCulture), original, thumbnail, width, height, author, authorUrl,
            license, licenseUrl, attribution, source, file.Revision, checksum?.ToLowerInvariant(),
            description.Length > 2048 ? description[..2048] : description, evidenceUrl, file.Primary, clock.GetUtcNow());
    }

    private static bool Depicts(JsonElement media, string qid)
    {
        if (!media.TryGetProperty("statements", out var statements) && !media.TryGetProperty("claims", out statements))
        {
            throw new JsonException();
        }

        if (!statements.TryGetProperty("P180", out var claims))
        {
            return false;
        }

        return claims.EnumerateArray().Any(claim => Text(claim, "rank") != "deprecated" &&
            claim.TryGetProperty("mainsnak", out var snak) && Text(snak, "snaktype") == "value" &&
            snak.TryGetProperty("datavalue", out var data) && Text(data.GetProperty("value"), "id") == qid);
    }

    private static string? SafeUrl(string? value, bool image)
    {
        if (value is null || value.Length > 4096 || !Uri.TryCreate(value, UriKind.Absolute, out var uri) || uri.Scheme != "https" || !string.IsNullOrEmpty(uri.UserInfo))
        {
            return null;
        }

        return (image ? uri.Host is "upload.wikimedia.org" or "thumb.wikimedia.org" : uri.Host == "commons.wikimedia.org") ? value : null;
    }

    private static string? Text(JsonElement element, string property)
    {
        return element.TryGetProperty(property, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
    }

    private sealed record FileCandidate(long PageId, string Title, JsonElement Info, bool Primary, string Revision);
}
