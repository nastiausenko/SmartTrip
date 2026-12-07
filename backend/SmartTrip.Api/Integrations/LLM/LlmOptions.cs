namespace SmartTrip.Api.Integrations.LLM;

public sealed class LlmOptions
{
    public string Provider { get; set; } = "Gemini";
}

public sealed class OpenAIOptions
{
    public string Model { get; set; } = "gpt-5.4-mini";
    public string? ApiKey { get; set; }
    public double TimeoutSeconds { get; set; } = 20;
    public int MaxOutputTokens { get; set; } = 4096;
}
