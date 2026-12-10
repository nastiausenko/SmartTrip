#region

using System.Text.Json;
using SmartTrip.Api.Integrations.LLM;

#endregion

namespace SmartTrip.Api.Features.PackingList;

public sealed class PackingListGenerator(ILlmClient llmClient,
    ILogger<PackingListGenerator>? logger = null,
    IHostEnvironment? environment = null
)
{
    public async Task<PackingListResponse> GenerateAsync(
        PackingListRequest request,
        CancellationToken cancellationToken)
    {
        ILogger<PackingListGenerator>? diagnostics = environment?.IsDevelopment() == true ? logger : null;
        JsonElement result;
        try
        {
            result = await llmClient.GenerateAsync(new LlmRequest
            {
                SystemInstruction = PackingListContract.Instruction,
                ResponseSchema = PackingListContract.Schema,
                Context = JsonSerializer.SerializeToElement(request, PackingListContract.JsonOptions),
            }, cancellationToken);
        }
        catch (LlmException error)
        {
            diagnostics?.LogWarning("Packing list rejected at provider_output: {Failure}", error.Failure);
            throw;
        }

        cancellationToken.ThrowIfCancellationRequested();
        if (result.ValueKind != JsonValueKind.Object)
        {
            diagnostics?.LogWarning("Packing list rejected at server_decode: object_required");
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        PackingListResponse response;
        try
        {
            response = result.Deserialize<PackingListResponse>(PackingListContract.JsonOptions)
                ?? throw new LlmException(LlmFailure.InvalidResponse);
        }
        catch (JsonException)
        {
            diagnostics?.LogWarning("Packing list rejected at server_decode: invalid_contract");
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        PackingListValidation.Validate(response, request, diagnostics);
        cancellationToken.ThrowIfCancellationRequested();
        if (request.ExistingItems is not null)
        {
            var names = request.ExistingItems.Select(item => PackingListValidation.NormalizeName(item!.Name))
                .ToHashSet(StringComparer.Ordinal);
            response = new PackingListResponse
            {
                Items = response.Items.Where(item => !names.Contains(PackingListValidation.NormalizeName(item!.Name)))
                    .ToArray(),
            };
        }
        return response;
    }
}
