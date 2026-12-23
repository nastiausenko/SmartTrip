#region

using System.Text.Json;
using System.Text.Json.Serialization;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

internal sealed class GeminiResponse
{
    public JsonElement UsageMetadata { get; init; }
    public GeminiPromptFeedback? PromptFeedback { get; init; }
    public GeminiCandidate?[]? Candidates { get; init; }
}

internal sealed class GeminiPromptFeedback
{
    public string? BlockReason { get; init; }
}

internal sealed class GeminiCandidate
{
    public string? FinishReason { get; init; }
    public GeminiContent? Content { get; init; }
}

internal sealed class GeminiContent
{
    public GeminiPart?[]? Parts { get; init; }
}

internal sealed class GeminiPart
{
    public string? Text { get; init; }
    public bool Thought { get; init; }
    public string? ThoughtSignature { get; init; }

    [JsonExtensionData]
    public Dictionary<string, JsonElement>? Extra { get; init; }
}
