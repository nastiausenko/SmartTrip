#region

using System.Text.Json;
using System.Text.Json.Serialization;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

internal sealed class OpenAIResponse
{
    public JsonElement Usage { get; init; }
    public string? Status { get; init; }
    public JsonElement Error { get; init; }

    [JsonPropertyName("incomplete_details")]
    public OpenAIIncompleteDetails? IncompleteDetails { get; init; }

    public OpenAIOutput?[]? Output { get; init; }
}

internal sealed class OpenAIIncompleteDetails
{
    public string? Reason { get; init; }
}

internal sealed class OpenAIOutput
{
    public string? Type { get; init; }
    public string? Role { get; init; }
    public string? Status { get; init; }
    public OpenAIContent?[]? Content { get; init; }
}

internal sealed class OpenAIContent
{
    public string? Type { get; init; }
    public string? Text { get; init; }
}
