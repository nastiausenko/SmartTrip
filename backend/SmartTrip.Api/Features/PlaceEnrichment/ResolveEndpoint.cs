using System.Text.Json;
using System.Net;
using SmartTrip.Api.Integrations.Wikipedia;
using Microsoft.Extensions.DependencyInjection.Extensions;

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed record PlaceResolveRatePolicy(int RequestsPerMinute = 30, int Concurrent = 2);
public static class ResolveEndpoint
{
    public static void MapPlaceResolve(this WebApplication app)
    {
        app.MapPost("/api/v1/place-enrichment/resolve", Handle).RequireAuthorization().WithMetadata(new PlaceResolveRatePolicy());
        app.MapPost("/api/v1/place-enrichment/names", async (NameBatch batch, PlaceNameClient client, HttpResponse response, CancellationToken ct) =>
        {
            try
            {
                var result = await client.GetAsync(batch, ct);
                if (result.RetryAfterSeconds is { } retry)
                {
                    response.Headers.RetryAfter = retry.ToString();
                }
                return Results.Ok(result);
            }
            catch (ArgumentException)
            {
                return Results.BadRequest();
            }
            catch (GeographicProviderUnavailableException error)
            {
                response.Headers.RetryAfter = (error.RetryAfter ?? 30).ToString();
                return Results.Json(new { names = Array.Empty<LocalizedName>() }, statusCode: 503);
            }
        }).RequireAuthorization().WithMetadata(new PlaceResolveRatePolicy());
    }

    private static async Task<IResult> Handle(HttpRequest http, HttpResponse response, ResolveCoordinator resolver, CancellationToken ct)
    {
        if (!http.HasJsonContentType()) return Problem(415, "invalid_request");
        ResolveRequest request;
        try
        {
            var body = await JsonSerializer.DeserializeAsync<ResolveRequest>(http.Body, ResolveContract.Json, ct);
            if (body is null) return Problem(400, "invalid_request");
            request = ResolveContract.Normalize(body);
        }
        catch (Exception error) when (error is JsonException or ArgumentException)
        {
            return Problem(400, "invalid_request");
        }
        try
        {
            var result = await resolver.ResolveAsync(request, ct);
            if (http.HttpContext.RequestServices.GetRequiredService<IHostEnvironment>().IsDevelopment())
            {
                http.HttpContext.RequestServices.GetRequiredService<ILogger<ResolveCoordinator>>().LogInformation("Place resolution status {ResolutionStatus} entity {EntityId} candidates {Count}", result.Status, result.EntityId, result.Candidates.Length);
            }
            return Results.Ok(new ResolveResponse(request.ClientRef, result));
        }
        catch (ResolveIdentityConflictException)
        {
            return Problem(400, "identity_conflict");
        }
        catch (GeographicProviderUnavailableException error)
        {
            http.HttpContext.RequestServices.GetRequiredService<ILogger<ResolveCoordinator>>()
                .LogWarning("Place resolution unavailable code={Code} RetryAfterSeconds={RetryAfterSeconds}", error.Code, error.RetryAfter);
            if (error.RetryAfter is { } seconds) response.Headers.RetryAfter = seconds.ToString(System.Globalization.CultureInfo.InvariantCulture);
            return Problem(503, error.Code);
        }
        catch (Microsoft.EntityFrameworkCore.DbUpdateException)
        {
            return Problem(503, "place_catalog_unavailable");
        }
        catch (Npgsql.NpgsqlException)
        {
            return Problem(503, "place_catalog_unavailable");
        }
    }
    private static IResult Problem(int status, string code) => Results.Problem(statusCode: status,
        extensions: new Dictionary<string, object?> { ["code"] = code });
}

public static class PlaceResolverRegistration
{
    public static IServiceCollection AddPlaceResolver(this IServiceCollection services)
    {
        services.TryAddSingleton(TimeProvider.System);
        services.AddOptions<WikimediaOptions>().Configure<IConfiguration>((options, configuration) =>
        {
            configuration.GetSection("PlaceEnrichment:Wikipedia").Bind(options);
            // Keep existing operator contact configuration usable across branches.
            options.UserAgent ??= configuration["PlaceEnrichment:Wikidata:UserAgent"];
        })
            .Validate(options => options.IsValid(), "Invalid Wikipedia limits or User-Agent.").ValidateOnStart();
        services.AddSingleton<WikimediaRequestGate>();
        services.AddHttpClient<PlaceNameClient>(http => http.Timeout = TimeSpan.FromSeconds(5))
            .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.All }).RemoveAllLoggers();
        services.AddHttpClient<IGeographicSource, WikipediaGeographicClient>(http => http.Timeout = Timeout.InfiniteTimeSpan)
            .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.All })
            .RemoveAllLoggers();
        services.TryAddSingleton<IGeographicCatalog>(new UnconfiguredCatalog());
        services.AddScoped<GeographicResolver>();
        services.AddSingleton<ResolveCoordinator>();
        return services;
    }
    private sealed class UnconfiguredCatalog : IGeographicCatalog
    {
        public Task<GeographicEntitySnapshot[]> FindAsync(ResolveRequest request, CancellationToken ct) => throw new GeographicProviderUnavailableException("place_catalog_not_configured");
        public Task<Guid> SaveConfirmedAsync(GeographicEntitySnapshot entity, GeoEntityKind kind, CancellationToken ct) => throw new GeographicProviderUnavailableException("place_catalog_not_configured");
    }
}
