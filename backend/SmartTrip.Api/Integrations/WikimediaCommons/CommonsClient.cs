#region

using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Integrations.WikimediaCommons;

public sealed class CommonsClient(HttpClient http,
    IOptions<CommonsOptions> configuration,
    CommonsRequestGate gate,
    TimeProvider clock,
    ILogger<CommonsClient>? logger = null
) : ICommonsClient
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
        List<CommonsPhoto> primary = new();
        string[]? p18 = null;

        try
        {
            if (!entity.P18Checked)
            {
                using var claims = await RequestAsync("action=wbgetclaims&entity=" + entity.Qid + "&property=P18",
                    deadline.Token, true);
                if (!claims.RootElement.TryGetProperty("claims", out var values))
                {
                    throw new JsonException();
                }

                p18 = values.TryGetProperty("P18", out var statements)
                    ? statements.EnumerateArray()
                        .Where(x => Text(x, "rank") != "deprecated" &&
                            Text(x.GetProperty("mainsnak"), "snaktype") == "value" &&
                            Text(x.GetProperty("mainsnak"), "datatype") == "commonsMedia" &&
                            x.GetProperty("mainsnak").TryGetProperty("datavalue", out _))
                        .OrderByDescending(x => Text(x, "rank") == "preferred")
                        .Select(x =>
                            x.GetProperty("mainsnak").GetProperty("datavalue").GetProperty("value").GetString())
                        .Where(x => !string.IsNullOrWhiteSpace(x) && x.Length <= 512).Cast<string>().Distinct().Take(1)
                        .ToArray()
                    : [];
                if (p18.Length > 0)
                {
                    entity = entity with
                    {
                        PrimaryFiles = p18, EvidenceUrl = "https://www.wikidata.org/wiki/" + entity.Qid,
                    };
                }
            }

            if (entity.PrimaryFiles.Length > 0)
            {
                bool trustedP18 = entity.EvidenceUrl == "https://www.wikidata.org/wiki/" + entity.Qid;
                IEnumerable<string> titles = entity.PrimaryFiles.Take(1).Select(x => "File:" + x.Replace('_', ' '));
                using var document = await RequestAsync(
                    "action=query&redirects=1&titles=" + Uri.EscapeDataString(string.Join('|', titles)) + ImageQuery(
                        !trustedP18 && !entity.PrimaryFiles[0].EndsWith(".jpg", StringComparison.OrdinalIgnoreCase) &&
                        !entity.PrimaryFiles[0].EndsWith(".jpeg", StringComparison.OrdinalIgnoreCase)), deadline.Token);
                foreach (var file in ParseFiles(document.RootElement, true))
                {
                    if (ToPhoto(file, entity.EvidenceUrl ?? "https://www.wikidata.org/wiki/" + entity.Qid,
                            trustedP18) is { } photo)
                    {
                        primary.Add(photo);
                    }
                }
            }

            if (primary.Count > 0)
            {
                return new CommonsLookup(primary.Take(1).ToArray(), true, P18: p18);
            }

            return new CommonsLookup([], true, P18: p18);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return PartialOrThrow("commons_timeout");
        }
        catch (CommonsUnavailableException error)
        {
            return PartialOrThrow(error.Code, error.RetryAfterSeconds);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException
            or FormatException or OverflowException or ArgumentException)
        {
            return PartialOrThrow("commons_invalid_response");
        }
        catch (Exception error) when (error is HttpRequestException or IOException)
        {
            return PartialOrThrow("commons_unavailable");
        }

        CommonsLookup PartialOrThrow(string code, int? retryAfter = null)
        {
            if (primary.Count > 0 || p18 is not null)
            {
                return new CommonsLookup(primary.Take(1).ToArray(), false, code, retryAfter, p18);
            }

            throw new CommonsUnavailableException(code, retryAfter);
        }
    }

    private string ImageQuery(bool exif)
    {
        return "&prop=imageinfo|info&iiprop=url|size|mime|mediatype|sha1|timestamp|extmetadata" +
            (exif ? "|metadata" : "") + "&iiurlwidth=" + options.ThumbnailWidth +
            "&iiextmetadatalanguage=en&iiextmetadatafilter=Artist|Credit|Attribution|LicenseShortName|LicenseUrl|Restrictions|ImageDescription|Categories|ObjectName";
    }

    private async Task<JsonDocument> RequestAsync(
        string query,
        CancellationToken cancellationToken,
        bool wikidata = false)
    {
        int maxBytes = wikidata ? 64 * 1024 : MaxResponseBytes;
        var timing = Stopwatch.StartNew();
        using var permit = await gate.EnterAsync(cancellationToken);
        double queueMs = timing.Elapsed.TotalMilliseconds;
        timing.Restart();
        using var request = new HttpRequestMessage(HttpMethod.Get,
            (wikidata ? "https://www.wikidata.org" : "https://commons.wikimedia.org") +
            "/w/api.php?format=json&formatversion=2&maxlag=5&" + query);
        request.Headers.TryAddWithoutValidation("User-Agent", options.UserAgent);
        using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        double headersMs = timing.Elapsed.TotalMilliseconds;
        double retry = response.Headers.RetryAfter?.Delta?.TotalSeconds ??
            (response.Headers.RetryAfter?.Date is { } date ? (date - clock.GetUtcNow()).TotalSeconds : 30);
        int seconds = (int)Math.Clamp(Math.Ceiling(retry), 1, int.MaxValue);
        if ((int)response.StatusCode is 429 or 503)
        {
            logger?.LogWarning(
                "Commons upstream HTTP {Status} RetryAfterSeconds={RetryAfterSeconds} elapsedMs={ElapsedMs}",
                (int)response.StatusCode, seconds, timing.Elapsed.TotalMilliseconds);
            gate.Cooldown(seconds);
            throw new CommonsUnavailableException("commons_rate_limited", seconds);
        }

        if (!response.IsSuccessStatusCode)
        {
            throw new CommonsUnavailableException("commons_unavailable");
        }

        if (response.Content.Headers.ContentLength > maxBytes)
        {
            throw new CommonsUnavailableException("commons_invalid_response");
        }

        await using var stream = await response.Content.ReadAsStreamAsync(cancellationToken);
        using var buffer = new MemoryStream();
        byte[] block = new byte[8192];
        int read;
        while ((read = await stream.ReadAsync(block, cancellationToken)) > 0)
        {
            if (buffer.Length + read > maxBytes)
            {
                throw new CommonsUnavailableException("commons_invalid_response");
            }

            buffer.Write(block, 0, read);
        }

        double bodyMs = timing.Elapsed.TotalMilliseconds;
        var document = JsonDocument.Parse(buffer.ToArray(), new JsonDocumentOptions
        {
            MaxDepth = 64,
        });
        logger?.LogDebug(
            "Enrichment HTTP provider={Provider} operation={Operation} status={Status} queueMs={QueueMs} headersMs={HeadersMs} bodyMs={BodyMs} parseMs={ParseMs} bytes={Bytes}",
            wikidata ? "wikidata" : "commons", wikidata ? "p18" : "primary", (int)response.StatusCode, queueMs,
            headersMs, bodyMs - headersMs, timing.Elapsed.TotalMilliseconds - bodyMs, buffer.Length);
        if (document.RootElement.TryGetProperty("error", out var error))
        {
            string? code = Text(error, "code");
            document.Dispose();
            if (code is "maxlag" or "ratelimited")
            {
                logger?.LogWarning("Commons upstream API code={Code} RetryAfterSeconds={RetryAfterSeconds}", code,
                    seconds);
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

        if (!query.TryGetProperty("pages", out var pages) || pages.ValueKind != JsonValueKind.Array ||
            pages.GetArrayLength() > 2)
        {
            throw new JsonException();
        }

        foreach (var page in pages.EnumerateArray())
        {
            if (page.TryGetProperty("missing", out _))
            {
                continue;
            }

            long pageId = page.GetProperty("pageid").GetInt64();
            if (pageId <= 0 || page.GetProperty("ns").GetInt32() != 6)
            {
                throw new JsonException();
            }

            if (!page.TryGetProperty("imageinfo", out var images) || images.GetArrayLength() == 0)
            {
                continue;
            }

            yield return new FileCandidate(pageId, page.GetProperty("title").GetString() ?? "", images[0].Clone(),
                primary,
                page.TryGetProperty("lastrevid", out var revision)
                    ? revision.GetInt64().ToString(CultureInfo.InvariantCulture)
                    : Text(images[0], "timestamp") ?? "");
        }
    }

    private CommonsPhoto? ToPhoto(FileCandidate file, string evidenceUrl, bool trustedP18)
    {
        CommonsPhoto? Reject(string reason)
        {
            logger?.LogInformation(
                "Commons image rejected fileId={FileId} title={Title} trustedP18={TrustedP18} reason={Reason}",
                file.PageId, file.Title, trustedP18, reason);
            return null;
        }

        var info = file.Info;
        if (!info.TryGetProperty("extmetadata", out var metadata))
        {
            return Reject("missing_license_metadata");
        }

        string Meta(string key)
        {
            return metadata.TryGetProperty(key, out var field)
                ? CommonsPhotoPolicy.PlainText(Text(field, "value") ?? "")
                : "";
        }

        string mime = Text(info, "mime") ?? "";
        string description = Meta("ImageDescription");
        bool photographicEvidence = info.TryGetProperty("metadata", out var exif) &&
            exif.ValueKind == JsonValueKind.Array &&
            exif.EnumerateArray().Any(x => Text(x, "name") is "Model" or "DateTimeOriginal" or "Make");
        if (CommonsPhotoPolicy.PhotographRejection(mime, file.Title, Meta("Categories"), description,
                photographicEvidence, trustedP18) is { } rejection)
        {
            return Reject(rejection);
        }

        string license = Meta("LicenseShortName");
        string? licenseUrl = CommonsPhotoPolicy.LicenseUrl(license, Meta("LicenseUrl"), Meta("Restrictions"));
        string author = Meta("Artist");
        string? authorUrl = metadata.TryGetProperty("Artist", out var artist)
            ? CommonsPhotoPolicy.AuthorUrl(Text(artist, "value") ?? "")
            : null;
        int width = info.GetProperty("width").GetInt32();
        int height = info.GetProperty("height").GetInt32();
        if (licenseUrl is null)
        {
            return Reject("license_missing_invalid_or_restricted");
        }

        if (author.Length is 0 or > 1024)
        {
            return Reject("author_missing_or_excessive");
        }

        if (width < 320 || height < 200)
        {
            return Reject("image_too_small");
        }

        string? original = SafeUrl(Text(info, "url"), true);
        string? thumbnail = SafeUrl(Text(info, "thumburl"), true) ??
            (width <= options.ThumbnailWidth ? original : null);
        string? source = SafeUrl(Text(info, "descriptionurl"), false);
        if (original is null || thumbnail is null || source is null)
        {
            throw new JsonException();
        }

        string attribution = string.Join(" · ", new[]
        {
            file.Title,
            author,
            authorUrl ?? "",
            Meta("Credit"),
            Meta("Attribution"),
            license,
            licenseUrl,
            source,
        }.Where(x => !string.IsNullOrWhiteSpace(x)).Distinct());
        if (attribution.Length > 4096)
        {
            return Reject("attribution_too_long");
        }

        string? checksum = Text(info, "sha1");
        if (checksum is not null && (checksum.Length is 0 or > 64 || checksum.Any(c => !char.IsAsciiLetterOrDigit(c))))
        {
            throw new JsonException();
        }

        return new CommonsPhoto("M" + file.PageId.ToString(CultureInfo.InvariantCulture), original, thumbnail, width,
            height, author, authorUrl,
            license, licenseUrl, attribution, source, file.Revision, checksum?.ToLowerInvariant(),
            description.Length > 2048 ? description[..2048] : description, evidenceUrl, file.Primary,
            clock.GetUtcNow());
    }

    private static string? SafeUrl(string? value, bool image)
    {
        if (value is null || value.Length > 4096 || !Uri.TryCreate(value, UriKind.Absolute, out var uri) ||
            uri.Scheme != "https" || !string.IsNullOrEmpty(uri.UserInfo))
        {
            return null;
        }

        return (image
            ? uri.Host is "upload.wikimedia.org" or "thumb.wikimedia.org"
            : uri.Host == "commons.wikimedia.org")
            ? value
            : null;
    }

    private static string? Text(JsonElement element, string property)
    {
        return element.TryGetProperty(property, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : null;
    }

    private sealed record FileCandidate(long PageId,
        string Title,
        JsonElement Info,
        bool Primary,
        string Revision
    );
}
