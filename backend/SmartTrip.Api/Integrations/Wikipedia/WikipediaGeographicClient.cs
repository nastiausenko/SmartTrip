#region

using System.Text.Json;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Integrations.Wikipedia;

// Shared Wikidata identification; Wikipedia supplies optional localized Place content.
public sealed partial class WikipediaGeographicClient(HttpClient http,
    IOptions<WikimediaOptions> configuration,
    WikimediaRequestGate gate,
    TimeProvider clock,
    ILogger<WikipediaGeographicClient> logger,
    IMemoryCache? taxonomyCache = null
) : IGeographicSource
{
    public Task<GeographicLookup> FindAsync(
        string name,
        string language,
        string? qid,
        CancellationToken ct)
    {
        return FindAsync(new ResolveRequest(null, name, "place", language), qid, ct);
    }

    public async Task<GeographicLookup> FindAsync(
        ResolveRequest request,
        string? qid,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(configuration.Value.UserAgent))
        {
            throw new GeographicProviderUnavailableException("wikidata_not_configured", 30);
        }

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(configuration.Value.TimeoutSeconds));
        try
        {
            return await FindEntityAsync(request, qid, deadline.Token, cancellationToken);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new GeographicProviderUnavailableException("wikidata_timeout", 5);
        }
        catch (Exception error) when (error is HttpRequestException or JsonException or KeyNotFoundException
            or InvalidOperationException or FormatException)
        {
            throw new GeographicProviderUnavailableException("wikidata_unavailable", 5);
        }
    }
}
