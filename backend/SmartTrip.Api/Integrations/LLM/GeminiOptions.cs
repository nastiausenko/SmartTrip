namespace SmartTrip.Api.Integrations.LLM;

public sealed class GeminiOptions
{
    public string Model { get; set; } = "gemini-4-hydrogen";
    public string? ApiKey { get; set; }
    public double TimeoutSeconds { get; set; } = 20;
    public int MaxOutputTokens { get; set; } = 4096;
}
