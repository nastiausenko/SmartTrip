using Microsoft.Extensions.Options;
using System.Threading.RateLimiting;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.WikimediaCommons;

public sealed class CommonsOptions
{
    public string? UserAgent { get; set; }
    public int TimeoutSeconds { get; set; } = 12;
    public int MaxConcurrentRequests { get; set; } = 2;
    public int RequestsPerMinute { get; set; } = 30;
    public int MaxRequestsPerFetch { get; set; } = 4;
    public int MaxCandidates { get; set; } = 12;
    public int MaxPhotos { get; set; } = 6;
    public int ThumbnailWidth { get; set; } = 960;

    public bool IsValid()
    {
        return TimeoutSeconds is >= 1 and <= 20 &&
            MaxConcurrentRequests is >= 1 and <= 8 &&
            RequestsPerMinute is >= 1 and <= 120 &&
            MaxRequestsPerFetch is >= 1 and <= 4 &&
            MaxCandidates is >= 2 and <= 12 &&
            MaxPhotos is >= 1 and <= 6 &&
            ThumbnailWidth is >= 320 and <= 1280 &&
            (UserAgent is null || UserAgent.Length is > 10 and <= 256 &&
                !UserAgent.Any(char.IsControl) && (UserAgent.Contains("https://", StringComparison.Ordinal) || UserAgent.Contains('@')));
    }
}

public sealed class CommonsRequestGate : IDisposable
{
    private readonly SemaphoreSlim concurrency;
    private readonly TokenBucketRateLimiter rate;
    private readonly TimeProvider clock;
    private readonly object sync = new();
    private DateTimeOffset blockedUntil;

    public CommonsRequestGate(IOptions<CommonsOptions> configuration, TimeProvider clock)
    {
        var options = configuration.Value;
        this.clock = clock;
        concurrency = new SemaphoreSlim(options.MaxConcurrentRequests);
        rate = new TokenBucketRateLimiter(new TokenBucketRateLimiterOptions
        {
            TokenLimit = Math.Min(options.RequestsPerMinute, options.MaxConcurrentRequests * options.MaxRequestsPerFetch),
            TokensPerPeriod = 1,
            ReplenishmentPeriod = TimeSpan.FromMinutes(1d / options.RequestsPerMinute),
            AutoReplenishment = true,
            QueueLimit = 0
        });
    }

    public async Task<IDisposable> EnterAsync(CancellationToken cancellationToken)
    {
        lock (sync)
        {
            if (blockedUntil > clock.GetUtcNow())
            {
                throw new CommonsUnavailableException("commons_rate_limited", (int)Math.Ceiling((blockedUntil - clock.GetUtcNow()).TotalSeconds));
            }
        }

        if (!await concurrency.WaitAsync(0, cancellationToken))
        {
            throw new CommonsUnavailableException("commons_busy", 1);
        }

        using var lease = rate.AttemptAcquire();
        if (!lease.IsAcquired)
        {
            concurrency.Release();
            var retry = lease.TryGetMetadata(MetadataName.RetryAfter, out var delay) ? (int)Math.Ceiling(delay.TotalSeconds) : 2;
            throw new CommonsUnavailableException("commons_rate_limited", Math.Max(1, retry));
        }

        return new Permit(concurrency);
    }

    public void Cooldown(int seconds)
    {
        lock (sync)
        {
            var until = clock.GetUtcNow().AddSeconds(seconds);
            if (until > blockedUntil)
            {
                blockedUntil = until;
            }
        }
    }

    public void Dispose()
    {
        concurrency.Dispose();
        rate.Dispose();
    }

    private sealed class Permit(SemaphoreSlim gate) : IDisposable
    {
        public void Dispose()
        {
            gate.Release();
        }
    }
}
