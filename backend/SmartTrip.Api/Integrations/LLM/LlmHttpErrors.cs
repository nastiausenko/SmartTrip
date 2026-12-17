#region

using System.Net;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

internal static class LlmHttpErrors
{
    internal static LlmException FromResponse(HttpResponseMessage response)
    {
        var failure = response.StatusCode switch
        {
            HttpStatusCode.TooManyRequests => LlmFailure.QuotaExceeded,
            HttpStatusCode.RequestTimeout or HttpStatusCode.GatewayTimeout => LlmFailure.Timeout,
            >= HttpStatusCode.InternalServerError => LlmFailure.Unavailable,
            _ => LlmFailure.ProviderRejected,
        };
        var retry = response.Headers.RetryAfter;
        TimeSpan? delay = retry?.Delta ?? retry?.Date - DateTimeOffset.UtcNow;
        return new LlmException(failure, delay > TimeSpan.Zero ? delay : null);
    }
}
