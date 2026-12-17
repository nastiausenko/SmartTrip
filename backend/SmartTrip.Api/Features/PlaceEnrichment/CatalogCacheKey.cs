#region

using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

#endregion

namespace SmartTrip.Api.Features.PlaceEnrichment;

public static class CatalogCacheKey
{
    public static string Resolve(ResolveRequest request)
    {
        var normalized = ResolveContract.Normalize(request);
        // Bounded, process-memory fingerprint only; hashing is not anonymization.
        return (normalized.Kind == "city" ? "resolve-city:v2:" : "resolve:v1:") + Convert.ToHexString(SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(normalized with
            {
                ClientRef = null,
                IdentificationLanguage = null,
                Name = NormalizeName(normalized.Name),
                AdminName = normalized.AdminName is { } admin ? NormalizeName(admin) : null,
            })));
    }

    public static string Facts(Guid entityId)
    {
        return $"facts:v1:{Id(entityId)}";
    }

    // The P18 raster policy must not inherit negative results caused by missing EXIF.
    // Existing image links remain reusable; only fetch-state namespaces change.
    public static string PrimaryPhoto(Guid entityId)
    {
        return $"primary-photo:v3:{Id(entityId)}";
    }

    public static string Description(Guid entityId, string language)
    {
        return $"description:v1:{Id(entityId)}:{Language(language)}";
    }

    public static string Photos(Guid entityId)
    {
        return $"images:v3:{Id(entityId)}:commons:depicts";
    }

    public static string Covers(Guid entityId)
    {
        return $"covers:v1:{Id(entityId)}:unsplash:landscape:v1";
    }

    public static string Language(string language)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(language);
        // Explicit language tags only; do not silently map unknown languages to a fallback.
        if (language.Length > 35 || language.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-'))
        {
            throw new ArgumentException("Invalid language tag.", nameof(language));
        }

        var culture = CultureInfo.GetCultureInfo(language);
        if (string.IsNullOrEmpty(culture.Name))
        {
            throw new ArgumentException("A language is required.", nameof(language));
        }

        return culture.Name.ToLowerInvariant();
    }

    public static string NormalizeName(string name)
    {
        return string.Join(' ', name.Normalize(NormalizationForm.FormKC)
            .Trim().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)).ToLowerInvariant();
    }

    private static string Id(Guid id)
    {
        return id != Guid.Empty
            ? id.ToString("N")
            : throw new ArgumentException("An entity ID is required.", nameof(id));
    }
}

public sealed class CatalogCacheOptions
{
    public TimeSpan FactsTtl { get; set; } = TimeSpan.FromDays(30);
    public TimeSpan DescriptionTtl { get; set; } = TimeSpan.FromDays(7);
    public TimeSpan PhotosTtl { get; set; } = TimeSpan.FromDays(7);
    public TimeSpan CoversTtl { get; set; } = TimeSpan.FromDays(1);
    public TimeSpan NegativeTtl { get; set; } = TimeSpan.FromHours(6);

    public bool IsValid()
    {
        return new[]
            {
                FactsTtl,
                DescriptionTtl,
                PhotosTtl,
                CoversTtl,
                NegativeTtl,
            }
            .All(ttl => ttl > TimeSpan.Zero && ttl <= TimeSpan.FromDays(365));
    }
}
