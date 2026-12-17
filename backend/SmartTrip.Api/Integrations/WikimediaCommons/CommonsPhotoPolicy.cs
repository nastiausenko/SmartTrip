#region

using System.Net;
using System.Text.RegularExpressions;

#endregion

namespace SmartTrip.Api.Integrations.WikimediaCommons;

public static partial class CommonsPhotoPolicy
{
    [GeneratedRegex(
        @"\b(logo|logos|coat of arms|coats of arms|flag|flags|map|maps|diagram|diagrams|illustration|illustrations|drawing|drawings|painting|paintings|engraving|engravings|icon|icons|seal|seals|montage|collage|screenshot|screenshots|locator)\b",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex ExcludedContent();

    [GeneratedRegex("<[^>]*>", RegexOptions.CultureInvariant)]
    private static partial Regex HtmlTags();

    [GeneratedRegex("href\\s*=\\s*[\"'](?<url>[^\"']+)[\"']", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex AnchorUrl();

    public static string? AuthorUrl(string html)
    {
        foreach (Match match in AnchorUrl().Matches(WebUtility.HtmlDecode(html)))
        {
            string value = match.Groups["url"].Value;
            if (value.StartsWith("//", StringComparison.Ordinal))
            {
                value = "https:" + value;
            }
            else if (value.StartsWith("/wiki/", StringComparison.Ordinal))
            {
                value = "https://commons.wikimedia.org" + value;
            }

            if (value.Length <= 4096 && Uri.TryCreate(value, UriKind.Absolute, out var uri) && uri.Scheme == "https" &&
                string.IsNullOrEmpty(uri.UserInfo))
            {
                return uri.AbsoluteUri;
            }
        }

        return null;
    }

    public static string PlainText(string value)
    {
        return HtmlTags().Replace(WebUtility.HtmlDecode(value), " ").Trim();
    }

    public static bool IsPhotograph(
        string mime,
        string title,
        string categories,
        string description,
        bool photographicEvidence,
        bool trustedPrimary = false)
    {
        return PhotographRejection(mime, title, categories, description, photographicEvidence, trustedPrimary) is null;
    }

    public static string? PhotographRejection(
        string mime,
        string title,
        string categories,
        string description,
        bool photographicEvidence,
        bool trustedPrimary = false)
    {
        if (mime is not ("image/jpeg" or "image/png" or "image/webp"))
        {
            return "unsupported_media";
        }

        // Converted P18 photographs can legitimately have no camera EXIF.
        // Explicit maps, flags, logos and illustrations remain excluded.
        bool excludedCategory = categories.Split('|').Any(category =>
            ExcludedContent().Match(category.Replace('_', ' ').Trim()) is { Success: true, Index: 0 });
        if (excludedCategory || ExcludedContent().IsMatch(title.Replace('_', ' ') + " " + description))
        {
            return "excluded_content";
        }

        return photographicEvidence || mime == "image/jpeg" || trustedPrimary ? null : "photographic_evidence_missing";
    }

    public static string? LicenseUrl(string shortName, string suppliedUrl, string restrictions)
    {
        if (!string.IsNullOrWhiteSpace(restrictions))
        {
            return null;
        }

        if (!Uri.TryCreate(
            suppliedUrl.StartsWith("//", StringComparison.Ordinal) ? "https:" + suppliedUrl : suppliedUrl,
            UriKind.Absolute, out var uri))
        {
            return null;
        }

        if (shortName == "Public domain" && uri.Host == "commons.wikimedia.org" &&
            uri.AbsolutePath == "/wiki/Help:Public_domain" && uri.Scheme == "https")
        {
            return "https://commons.wikimedia.org/wiki/Help:Public_domain";
        }

        if (uri.Host != "creativecommons.org" || uri.Scheme is not ("http" or "https") ||
            !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
        {
            return null;
        }

        string path = uri.AbsolutePath.TrimEnd('/') + "/";
        string? expected = shortName switch
        {
            "CC0" or "CC0 1.0" => "/publicdomain/zero/1.0/",
            "Public domain" => "/publicdomain/mark/1.0/",
            "CC BY 2.0" => "/licenses/by/2.0/",
            "CC BY 3.0" => "/licenses/by/3.0/",
            "CC BY 4.0" => "/licenses/by/4.0/",
            "CC BY-SA 2.0" => "/licenses/by-sa/2.0/",
            "CC BY-SA 3.0" => "/licenses/by-sa/3.0/",
            "CC BY-SA 4.0" => "/licenses/by-sa/4.0/",
            _ => null,
        };

        return path == expected ? "https://creativecommons.org" + expected : null;
    }
}
