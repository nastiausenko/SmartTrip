#region

using System.Text.RegularExpressions;
using Microsoft.Extensions.Options;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

public static class LlmServiceCollectionExtensions
{
    public static IServiceCollection AddLlmClient(this IServiceCollection services)
    {
        services.AddOptions<LlmOptions>().BindConfiguration("Ai")
            .Validate(options => string.Equals(options.Provider, "Gemini", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(options.Provider, "OpenAI", StringComparison.OrdinalIgnoreCase),
                "Ai:Provider must be Gemini or OpenAI.")
            .ValidateOnStart();
        services.AddOptions<GeminiOptions>().Configure<IConfiguration>((options, configuration) =>
            {
                // Legacy Ai:Model/ApiKey belong ONLY to Gemini. Provider-specific keys take precedence.
                configuration.GetSection("Ai").Bind(options);
                configuration.GetSection("Ai:Gemini").Bind(options);
            })
            .Validate(
                options => !string.IsNullOrWhiteSpace(options.Model) &&
                    Regex.IsMatch(options.Model, @"\Agemini-[a-zA-Z0-9._-]+\z"),
                "Ai:Gemini:Model must be a Gemini model ID.")
            .Validate(options => ValidTimeout(options.TimeoutSeconds),
                "Gemini timeout must be greater than zero and at most 300.")
            .Validate(options => ValidTokens(options.MaxOutputTokens),
                "Gemini output token limit must be between 1 and 65536.")
            .Validate(options => ValidKey(options.ApiKey), "Ai:Gemini:ApiKey contains invalid characters.")
            .ValidateOnStart();
        services.AddOptions<OpenAIOptions>().Configure<IConfiguration>((options, configuration) =>
            {
                options.TimeoutSeconds = configuration.GetValue("Ai:TimeoutSeconds", options.TimeoutSeconds);
                options.MaxOutputTokens = configuration.GetValue("Ai:MaxOutputTokens", options.MaxOutputTokens);
                configuration.GetSection("Ai:OpenAI").Bind(options);
            })
            .Validate(
                options => !string.IsNullOrWhiteSpace(options.Model) &&
                    Regex.IsMatch(options.Model, @"\A[a-zA-Z0-9][a-zA-Z0-9._:-]{0,99}\z"),
                "Ai:OpenAI:Model must be a model ID.")
            .Validate(options => ValidTimeout(options.TimeoutSeconds),
                "OpenAI timeout must be greater than zero and at most 300.")
            .Validate(options => ValidTokens(options.MaxOutputTokens),
                "OpenAI output token limit must be between 1 and 65536.")
            .Validate(options => ValidKey(options.ApiKey), "Ai:OpenAI:ApiKey contains invalid characters.")
            .ValidateOnStart();

        ConfigureTransport(services.AddHttpClient<GeminiLlmClient>(client =>
            client.BaseAddress = new Uri("https://generativelanguage.googleapis.com/v1beta/")));
        ConfigureTransport(services.AddHttpClient<OpenAILlmClient>(client =>
            client.BaseAddress = new Uri("https://api.openai.com/v1/")));
        services.AddTransient<ILlmClient>(provider =>
            provider.GetRequiredService<IOptions<LlmOptions>>().Value.Provider.ToUpperInvariant() switch
            {
                "GEMINI" => provider.GetRequiredService<GeminiLlmClient>(),
                "OPENAI" => provider.GetRequiredService<OpenAILlmClient>(),
                _ => throw new InvalidOperationException("Unsupported Ai:Provider."),
            });
        return services;
    }

    private static void ConfigureTransport(IHttpClientBuilder builder)
    {
        builder
            .ConfigureHttpClient(client => client.Timeout = Timeout.InfiniteTimeSpan)
            .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler
            {
                AllowAutoRedirect = false, UseCookies = false,
            })
            .RemoveAllLoggers();
    }

    private static bool ValidTimeout(double value)
    {
        return double.IsFinite(value) && value is > 0 and <= 300;
    }

    private static bool ValidTokens(int value)
    {
        return value is > 0 and <= 65536;
    }

    private static bool ValidKey(string? key)
    {
        return key is null || key.All(character => character is >= '!' and <= '~');
    }
}
