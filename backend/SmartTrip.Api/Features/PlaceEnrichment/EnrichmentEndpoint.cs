using Microsoft.EntityFrameworkCore;
using SmartTrip.Api.Data.PlaceEnrichment;
using System.Net;
using Microsoft.Extensions.DependencyInjection.Extensions;
using SmartTrip.Api.Integrations.WikimediaCommons;

namespace SmartTrip.Api.Features.PlaceEnrichment;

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
