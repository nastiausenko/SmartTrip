#region

using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Data.PlaceEnrichment;

public static class PlaceCatalogConfiguration
{
    public static IServiceCollection AddPlaceCatalog(this IServiceCollection services, IConfiguration configuration)
    {
        string? connectionString = configuration.GetConnectionString("PlaceCatalog");
        services.AddOptions<CatalogCacheOptions>().Bind(configuration.GetSection("PlaceEnrichment:Cache"))
            .Validate(options => options.IsValid(), "Catalog TTLs must be positive and at most 365 days.")
            .ValidateOnStart();
        // Existing AI deployments remain independent of the optional catalog database.
        if (string.IsNullOrWhiteSpace(connectionString))
        {
            return services;
        }

        services.AddDbContext<PlaceCatalogDbContext>(options => options.UseNpgsql(connectionString));
        services.AddSingleton(TimeProvider.System);
        services.AddScoped<CatalogFetchRepository>();
        services.AddScoped<IGeographicCatalog, GeographicCatalogRepository>();
        services.AddScoped<IPhotoCatalog, PhotoCatalogRepository>();
        return services;
    }
}

public sealed class PlaceCatalogDesignFactory : IDesignTimeDbContextFactory<PlaceCatalogDbContext>
{
    public PlaceCatalogDbContext CreateDbContext(string[] args)
    {
        var configuration = new ConfigurationBuilder()
            .AddUserSecrets<PlaceCatalogDesignFactory>(true).AddEnvironmentVariables().AddCommandLine(args).Build();
        string connection = configuration.GetConnectionString("PlaceCatalog")
            ?? throw new InvalidOperationException(
                "Set ConnectionStrings__PlaceCatalog or ConnectionStrings:PlaceCatalog in User Secrets.");
        return new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection)
            .Options);
    }
}
