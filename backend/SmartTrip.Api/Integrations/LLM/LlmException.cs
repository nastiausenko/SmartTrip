namespace SmartTrip.Api.Integrations.LLM;

public enum LlmFailure
{
    NotConfigured,
    Unavailable,
    QuotaExceeded,
    ProviderRejected,
    Refused,
    InvalidResponse,
    IncompleteResponse,
    Timeout,
}

// Keep provider bodies and original exceptions out of logs and HTTP responses.
public sealed class LlmException(LlmFailure failure, TimeSpan? retryAfter = null)
    : Exception("LLM generation failed.")
{
    public LlmFailure Failure { get; } = failure;
    public TimeSpan? RetryAfter { get; } = retryAfter;
}
