#region

using System.Net;
using System.Text.Json;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection.Extensions;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikipedia;

#endregion

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed record PlaceResolveRatePolicy(int RequestsPerMinute = 30, int Concurrent = 2);

public static class ResolveEndpoint
{
    public static void MapPlaceResolve(this WebApplication app)
    {
        app.MapPost("/api/v1/place-enrichment/enrich", async (ResolveRequest input, ResolveCoordinator resolver,
            PhotoCoordinator photos, [FromServices] PlaceCatalogDbContext db, HttpResponse response,
            CancellationToken ct) =>
        {
            GeographicMatchDiagnostics.Input(app.Logger, input, "endpoint.received");
            ResolveRequest request;
            try
            {
                request = ResolveContract.Normalize(input);
            }
            catch (ArgumentException)
            {
                return Results.BadRequest();
            }

            try
            {
                var resolution = await resolver.ResolveAsync(request, ct);
                if (resolution.EntityId is not { } id)
                {
                    if (app.Environment.IsDevelopment())
                    {
                        app.Logger.LogInformation(
                            "Enrichment resolution={Resolution} kind={Kind} localizedName={HasName} photos={Photos}",
                            resolution.Status, request.Kind, false, 0);
                    }

                    return Results.Ok(new
                    {
                        resolution,
                    });
                }

                string? name = await EntityFrameworkQueryableExtensions.FirstOrDefaultAsync(
                    db.Names.Where(x => x.EntityId == id && x.Language == request.Language && x.IsPreferred)
                        .Select(x => x.Value), ct);
                var row = await db.Entities.FindAsync([id], ct);
                var metadata = row?.WikipediaMetadataJson is { } json
                    ? JsonSerializer.Deserialize<WikipediaMetadata>(json)
                    : null;
                if (row?.Kind == GeoEntityKind.Place && row.Provenance.Provider == CatalogProvider.Wikidata)
                {
                    var now = app.Services.GetRequiredService<TimeProvider>().GetUtcNow();
                    var text = await db.Descriptions.AsNoTracking()
                        .SingleOrDefaultAsync(
                            x => x.EntityId == id && x.Language == request.Language && x.ExpiresAt > now, ct);
                    metadata = text is null
                        ? null
                        : new WikipediaMetadata(null, text.Text, text.Language, text.Provenance.SourceUrl);
                }

                PhotoSection? section;
                try
                {
                    section = await photos.GetAsync(id, ct, true);
                }
                catch (CommonsUnavailableException error)
                {
                    section = new PhotoSection("temporarilyUnavailable", null, [], false, null, null, error.Code,
                        error.RetryAfterSeconds);
                }

                section ??= new PhotoSection("missing", null, [], true, null, null);
                if (section.RetryAfterSeconds is { } retry)
                {
                    response.Headers.RetryAfter = retry.ToString();
                }

                if (app.Environment.IsDevelopment())
                {
                    app.Logger.LogInformation(
                        "Enrichment resolution={Resolution} kind={Kind} entityId={EntityId} localizedName={HasName} photoStatus={PhotoStatus} photos={Photos}",
                        resolution.Status, request.Kind, id, name is not null, section.Status,
                        section.Additional.Length + (section.Primary is null ? 0 : 1));
                }

                return Results.Ok(new
                {
                    resolution,
                    localizedName = name,
                    enrichment = new EnrichmentResponse(1, id, request.Language, section),
                    description = request.Kind == "place" ? metadata : null,
                });
            }
            catch (GeographicProviderUnavailableException error)
            {
                response.Headers.RetryAfter = (error.RetryAfter ?? 5).ToString();
                return Problem(503, error.Code);
            }
        }).RequireAuthorization().WithMetadata(new PlaceResolveRatePolicy());
    }

    private static IResult Problem(int status, string code)
    {
        return Results.Problem(statusCode: status,
            extensions: new Dictionary<string, object?>
            {
                ["code"] = code,
            });
    }
}

public static class PlaceResolverRegistration
{
    public static IServiceCollection AddPlaceResolver(this IServiceCollection services)
    {
        services.TryAddSingleton(TimeProvider.System);
        services.AddMemoryCache();
        services.AddOptions<WikimediaOptions>().Configure<IConfiguration>((options, configuration) =>
            {
                configuration.GetSection("PlaceEnrichment:Wikipedia").Bind(options);
                // Keep existing operator contact configuration usable across branches.
                options.UserAgent ??= configuration["PlaceEnrichment:Wikidata:UserAgent"];
            })
            .Validate(options => options.IsValid(), "Invalid Wikipedia limits or User-Agent.").ValidateOnStart();
        services.AddSingleton<WikimediaRequestGate>();
        services.AddHttpClient<IGeographicSource, WikipediaGeographicClient>(http =>
                http.Timeout = Timeout.InfiniteTimeSpan)
            .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler
            {
                AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.All,
            })
            .RemoveAllLoggers();
        services.TryAddSingleton<IGeographicCatalog>(new UnconfiguredCatalog());
        services.AddScoped<GeographicResolver>();
        services.AddSingleton<ResolveCoordinator>();
        return services;
    }

    private sealed class UnconfiguredCatalog : IGeographicCatalog
    {
        public Task<GeographicEntitySnapshot[]> FindAsync(ResolveRequest request, CancellationToken ct)
        {
            throw new GeographicProviderUnavailableException("place_catalog_not_configured");
        }

        public Task<Guid> SaveConfirmedAsync(GeographicEntitySnapshot entity, GeoEntityKind kind, CancellationToken ct)
        {
            throw new GeographicProviderUnavailableException("place_catalog_not_configured");
        }
    }
}
