namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class EnrichmentQueueFullException : Exception;

// Shared work owns its scope. The last departing waiter cancels queued/provider work.
public sealed class SharedEnrichmentWork<T>
{
    private sealed class Entry
    {
        public CancellationTokenSource Cancellation { get; } = new();
        public Task<T> Task { get; set; } = null!;
        public int Waiters { get; set; }
        public bool Finished { get; set; }
    }

    private readonly object sync = new();
    private readonly Dictionary<string, Entry> entries = [];
    private readonly SemaphoreSlim slots = new(2);
    private const int Capacity = 18;

    public async Task<T> RunAsync(string key, Func<CancellationToken, Task<T>> operation, CancellationToken caller)
    {
        caller.ThrowIfCancellationRequested();
        Entry entry;
        lock (sync)
        {
            if (!entries.TryGetValue(key, out entry!) || entry.Cancellation.IsCancellationRequested)
            {
                if (entries.Count >= Capacity)
                {
                    throw new EnrichmentQueueFullException();
                }

                entry = new Entry();
                entries[key] = entry;
                entry.Task = ExecuteAsync(key, entry, operation);
            }

            entry.Waiters++;
        }

        try
        {
            return await entry.Task.WaitAsync(caller);
        }
        finally
        {
            lock (sync)
            {
                entry.Waiters--;
                if (entry.Waiters == 0 && !entry.Finished)
                {
                    entry.Cancellation.Cancel();
                }
            }
        }
    }

    private async Task<T> ExecuteAsync(string key, Entry entry, Func<CancellationToken, Task<T>> operation)
    {
        await Task.Yield();
        bool acquired = false;
        try
        {
            await slots.WaitAsync(entry.Cancellation.Token);
            acquired = true;
            return await operation(entry.Cancellation.Token);
        }
        finally
        {
            if (acquired)
            {
                slots.Release();
            }

            lock (sync)
            {
                entry.Finished = true;
                if (entries.TryGetValue(key, out var current) && ReferenceEquals(current, entry))
                {
                    entries.Remove(key);
                }
            }

            entry.Cancellation.Dispose();
        }
    }
}
