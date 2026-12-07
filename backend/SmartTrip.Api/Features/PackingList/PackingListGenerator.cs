using System.Text.Json;
using SmartTrip.Api.Integrations.LLM;

namespace SmartTrip.Api.Features.PackingList;

public sealed class PackingListGenerator(ILlmClient llmClient)
{
    public async Task<PackingListResponse> GenerateAsync(PackingListRequest request, CancellationToken cancellationToken)
    {
        var result = await llmClient.GenerateAsync(new LlmRequest
        {
            SystemInstruction = PackingListContract.Instruction,
            ResponseSchema = PackingListContract.Schema,
            Context = JsonSerializer.SerializeToElement(request, PackingListContract.JsonOptions)
        }, cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        if (result.ValueKind != JsonValueKind.Object) throw new LlmException(LlmFailure.InvalidResponse);
        PackingListResponse response;
        try
        {
            response = result.Deserialize<PackingListResponse>(PackingListContract.JsonOptions)
                ?? throw new LlmException(LlmFailure.InvalidResponse);
        }
        catch (JsonException) { throw new LlmException(LlmFailure.InvalidResponse); }
        PackingListValidation.Validate(response, request);
        cancellationToken.ThrowIfCancellationRequested();
        return response;
    }
}
