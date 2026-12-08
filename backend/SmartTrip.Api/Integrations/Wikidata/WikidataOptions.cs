using System.Threading.RateLimiting;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.Wikidata;

public sealed class WikidataOptions
{
    // Configure a real operator contact before enabling outbound requests.
    public string? UserAgent { get; set; }
    public int TimeoutSeconds { get; set; } = 20;
    public int MaxConcurrentRequests { get; set; } = 2;
    public int RequestsPerMinute { get; set; } = 30;
    public int SearchLimit { get; set; } = 8;
    public int MaxRequestsPerResolve { get; set; } = 7;
    public bool IsValid() => TimeoutSeconds is >= 1 and <= 20 && MaxConcurrentRequests is >= 1 and <= 8 &&
        RequestsPerMinute is >= 1 and <= 120 && SearchLimit is >= 2 and <= 8 && MaxRequestsPerResolve is >= 2 and <= 7 &&
        (UserAgent is null || UserAgent.Length is > 10 and <= 256 && !UserAgent.Any(char.IsControl) &&
        (UserAgent.Contains("https://", StringComparison.Ordinal) || UserAgent.Contains('@')));
}

public sealed class WikidataRequestGate : IDisposable
{
    private readonly SemaphoreSlim concurrent;
    private readonly TokenBucketRateLimiter rate;
    private readonly TimeProvider clock;
    private readonly object sync = new();
    private DateTimeOffset blockedUntil;
    public WikidataRequestGate(IOptions<WikidataOptions> options, TimeProvider clock)
    {
        this.clock = clock;
        concurrent = new(options.Value.MaxConcurrentRequests);
        rate = new(new TokenBucketRateLimiterOptions { TokenLimit = Math.Min(options.Value.RequestsPerMinute, 8),
            TokensPerPeriod = 1, ReplenishmentPeriod = TimeSpan.FromMinutes(1d / options.Value.RequestsPerMinute),
            AutoReplenishment = true, QueueLimit = 16, QueueProcessingOrder = QueueProcessingOrder.OldestFirst });
    }
    public async Task<IDisposable> EnterAsync(CancellationToken ct)
    {
        lock (sync)
        {
            if (blockedUntil > clock.GetUtcNow())
            {
                throw new WikidataUnavailableException("wikidata_rate_limited", (int)Math.Ceiling((blockedUntil - clock.GetUtcNow()).TotalSeconds));
            }
        }
        await concurrent.WaitAsync(ct);
        try
        {
            using var lease = await rate.AcquireAsync(1, ct);
            if (!lease.IsAcquired)
            {
                throw new WikidataUnavailableException("wikidata_rate_limited", 2);
            }
            lock (sync)
            {
                if (blockedUntil > clock.GetUtcNow())
                {
                    throw new WikidataUnavailableException("wikidata_rate_limited", (int)Math.Ceiling((blockedUntil - clock.GetUtcNow()).TotalSeconds));
                }
            }
        }
        catch
        {
            concurrent.Release();
            throw;
        }
        return new Permit(concurrent);
    }
    public void Cooldown(int seconds) { lock (sync) { var until = clock.GetUtcNow().AddSeconds(seconds); if (until > blockedUntil) blockedUntil = until; } }
    public void Dispose() { concurrent.Dispose(); rate.Dispose(); }
    private sealed class Permit(SemaphoreSlim gate) : IDisposable { public void Dispose() => gate.Release(); }
}
