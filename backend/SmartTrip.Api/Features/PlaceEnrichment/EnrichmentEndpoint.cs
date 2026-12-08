using Microsoft.EntityFrameworkCore;
using SmartTrip.Api.Data.PlaceEnrichment;
using System.Net;
using Microsoft.Extensions.DependencyInjection.Extensions;
using SmartTrip.Api.Integrations.WikimediaCommons;

namespace SmartTrip.Api.Features.PlaceEnrichment;

public static class EnrichmentEndpoint
{
    public static void MapPhotoEnrichment(this WebApplication app)
    {
        app.MapGet("/api/v1/geo-entities/{id:guid}/enrichment", HandleAsync)
            .RequireAuthorization()
            .WithMetadata(new PlaceResolveRatePolicy());
    }

    private static async Task<IResult> HandleAsync(Guid id, HttpRequest request, HttpResponse response, PhotoCoordinator photos, CancellationToken cancellationToken)
    {
        string language;
        bool primaryOnly;
        try
        {
            language = CatalogCacheKey.Language(request.Query["language"].FirstOrDefault() ?? "en");
            var include = request.Query["include"].ToString();
            var photoLimit = request.Query["photoLimit"].ToString();
            primaryOnly = photoLimit == "1";
            if (photoLimit is not ("" or "1") || request.Query["photoLimit"].Count > 1)
            {
                return Problem(400, "invalid_request");
            }
            if (id == Guid.Empty || include is not ("" or "photos" or "description") || request.Query["language"].Count > 1 || request.Query["include"].Count > 1)
            {
                return Problem(400, "invalid_request");
            }
        }
        catch (ArgumentException)
        {
            return Problem(400, "invalid_request");
        }

        try
        {
            if (request.Query["include"] == "description")
            {
                var catalog = request.HttpContext.RequestServices.GetService<PlaceCatalogDbContext>();
                var row = catalog is null ? null : await catalog.Entities.AsNoTracking().SingleOrDefaultAsync(x => x.Id == id, cancellationToken);
                var metadata = row?.WikipediaMetadataJson is { } json ? System.Text.Json.JsonSerializer.Deserialize<WikipediaMetadata>(json) : null;
                if (row is not null && catalog is not null)
                {
                    var clock = request.HttpContext.RequestServices.GetRequiredService<TimeProvider>();
                    var fetch = request.HttpContext.RequestServices.GetRequiredService<CatalogFetchRepository>();
                    var cached = await catalog.Descriptions.AsNoTracking().Where(x => x.EntityId == id && x.Language == language && x.ExpiresAt > clock.GetUtcNow()).SingleOrDefaultAsync(cancellationToken);
                    if (cached is null && row.Kind == GeoEntityKind.Place && await fetch.FindFreshAsync(id, CatalogSection.Description, language, cancellationToken) is null)
                    {
                        try
                        {
                            var title = await catalog.Names.Where(x => x.EntityId == id && x.IsPreferred).OrderByDescending(x => x.Language == language).Select(x => x.Value).FirstOrDefaultAsync(cancellationToken);
                            if (title is not null && row.Latitude is { } latitude && row.Longitude is { } longitude)
                            {
                                var source = request.HttpContext.RequestServices.GetRequiredService<IGeographicSource>();
                                var lookup = await source.FindAsync(new ResolveRequest(null, title, "place", language, new(latitude, longitude), KnownIdentity: new("wikidata", row.Provenance.SourceId)), row.Provenance.SourceId, cancellationToken);
                                if (lookup.Entities.SingleOrDefault() is { } entity)
                                {
                                    await request.HttpContext.RequestServices.GetRequiredService<IGeographicCatalog>().SaveConfirmedAsync(entity, GeoEntityKind.Place, cancellationToken);
                                    metadata = entity.Metadata;
                                }
                            }
                            cached = await catalog.Descriptions.AsNoTracking().Where(x => x.EntityId == id && x.Language == language && x.ExpiresAt > clock.GetUtcNow()).SingleOrDefaultAsync(cancellationToken);
                            if (cached is null)
                            {
                                await fetch.RecordAsync(id, CatalogSection.Description, FetchOutcome.NotFound, language, cancellationToken);
                            }
                        }
                        catch (Exception error) when (error is GeographicProviderUnavailableException or HttpRequestException or System.Text.Json.JsonException)
                        {
                            // Optional text never blocks the already available place or photograph.
                        }
                    }
                    cached ??= await catalog.Descriptions.AsNoTracking().Where(x => x.EntityId == id && x.ExpiresAt > clock.GetUtcNow()).OrderByDescending(x => x.Language == "en").FirstOrDefaultAsync(cancellationToken);
                    metadata = cached is null ? metadata is null ? null : metadata with { Description = null } : new WikipediaMetadata(metadata?.Image, cached.Text, cached.Language, cached.Provenance.SourceUrl);
                }
                return Results.Ok(new { description = metadata });
            }
            var section = await photos.GetAsync(id, cancellationToken, primaryOnly);
            if (section is null)
            {
                return Problem(404, "geo_entity_not_found");
            }

            if (section.RetryAfterSeconds is { } seconds)
            {
                response.Headers.RetryAfter = seconds.ToString(System.Globalization.CultureInfo.InvariantCulture);
            }

            if (request.HttpContext.RequestServices.GetRequiredService<IHostEnvironment>().IsDevelopment())
            {
                request.HttpContext.RequestServices.GetRequiredService<ILogger<PhotoCoordinator>>().LogInformation("Photos entity {EntityId} status {PhotoStatus} complete {Complete} count {Count} code={Code} RetryAfterSeconds={RetryAfterSeconds}", id, section.Status, section.IsComplete, section.Additional.Length + (section.Primary is null ? 0 : 1), section.ErrorCode, section.RetryAfterSeconds);
            }
            section = section with { Additional = [] };
            return Results.Ok(new EnrichmentResponse(1, id, language, section));
        }
        catch (CommonsUnavailableException error)
        {
            return Problem(503, error.Code);
        }
        catch (Npgsql.NpgsqlException)
        {
            return Problem(503, "place_catalog_unavailable");
        }
        catch (Microsoft.EntityFrameworkCore.DbUpdateException)
        {
            return Problem(503, "place_catalog_unavailable");
        }
    }

    private static IResult Problem(int status, string code)
    {
        return Results.Problem(statusCode: status, extensions: new Dictionary<string, object?> { ["code"] = code });
    }
}

public static class CommonsRegistration
{
    public static IServiceCollection AddCommonsPhotos(this IServiceCollection services)
    {
        services.TryAddSingleton(TimeProvider.System);
        services.AddOptions<CommonsOptions>().Configure<IConfiguration>((options, configuration) =>
        {
            configuration.GetSection("PlaceEnrichment:Commons").Bind(options);
            options.UserAgent ??= configuration["PlaceEnrichment:Wikipedia:UserAgent"] ?? configuration["PlaceEnrichment:Wikidata:UserAgent"];
        }).Validate(options => options.IsValid(), "Invalid Commons limits or User-Agent.").ValidateOnStart();
        services.AddSingleton<CommonsRequestGate>();
        services.AddHttpClient<ICommonsClient, CommonsClient>(client => client.Timeout = Timeout.InfiniteTimeSpan)
            .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.All })
            .RemoveAllLoggers();
        services.TryAddSingleton<IPhotoCatalog>(new UnconfiguredPhotoCatalog());
        services.AddScoped<PhotoEnrichmentService>();
        services.AddSingleton<PhotoCoordinator>();
        return services;
    }

    private sealed class UnconfiguredPhotoCatalog : IPhotoCatalog
    {
        public Task<PhotoCache?> ReadAsync(Guid entityId, CancellationToken cancellationToken)
        {
            throw new CommonsUnavailableException("place_catalog_not_configured");
        }

        public Task SaveAsync(Guid entityId, CommonsLookup lookup, CancellationToken cancellationToken)
        {
            throw new CommonsUnavailableException("place_catalog_not_configured");
        }
    }
}
