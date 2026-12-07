using System.Text.RegularExpressions;

namespace SmartTrip.Api.Integrations.LLM;

public static class LlmServiceCollectionExtensions
{
    public static IServiceCollection AddLlmClient(this IServiceCollection services)
    {
        services.AddOptions<GeminiOptions>().BindConfiguration("Ai")
            .Validate(options => !string.IsNullOrWhiteSpace(options.Model) && Regex.IsMatch(options.Model, @"\Agemini-[a-zA-Z0-9._-]+\z"),
                "Ai:Model must be a Gemini model ID.")
            .Validate(options => double.IsFinite(options.TimeoutSeconds) && options.TimeoutSeconds is > 0 and <= 300,
                "Ai:TimeoutSeconds must be greater than zero and at most 300.")
            .Validate(options => options.MaxOutputTokens is > 0 and <= 65536,
                "Ai:MaxOutputTokens must be between 1 and 65536.")
            .Validate(options => options.ApiKey is null || options.ApiKey.All(character => character is >= '!' and <= '~'),
                "Ai:ApiKey contains invalid characters.")
            .ValidateOnStart();

        services.AddHttpClient<ILlmClient, GeminiLlmClient>(client =>
        {
            client.BaseAddress = new Uri("https://generativelanguage.googleapis.com/v1beta/");
            client.Timeout = Timeout.InfiniteTimeSpan;
        })
        .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler
        {
            AllowAutoRedirect = false,
            UseCookies = false
        })
        // No request URLs, headers, payloads, or provider exceptions in HttpClient logs.
        .RemoveAllLoggers();
        return services;
    }
}
