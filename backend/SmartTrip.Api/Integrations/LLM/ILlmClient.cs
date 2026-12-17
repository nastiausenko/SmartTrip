#region

using System.Text.Json;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

public interface ILlmClient
{
    Task<JsonElement> GenerateAsync(LlmRequest request, CancellationToken cancellationToken);
}

public sealed class LlmRequest
{
    public required string SystemInstruction { get; init; }
    public required JsonElement Context { get; init; }
    public required JsonElement ResponseSchema { get; init; }
    public int? MaxOutputTokens { get; init; }
}
