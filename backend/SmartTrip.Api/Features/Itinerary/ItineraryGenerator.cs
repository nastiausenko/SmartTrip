#region

using System.Text.Json;
using SmartTrip.Api.Integrations.LLM;

#endregion

namespace SmartTrip.Api.Features.Itinerary;

public sealed class ItineraryGenerator(ILlmClient client)
{
    public async Task<ItineraryResponse> GenerateAsync(ItineraryRequest request, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (ItineraryValidation.Validate(request).Count != 0)
        {
            throw new ArgumentException("Invalid itinerary request.");
        }

        var context = Context(request);
        var output = await client.GenerateAsync(new LlmRequest
        {
            Context = context,
            SystemInstruction = ItineraryContract.Instruction,
            ResponseSchema = ItineraryContract.Schema,
        }, cancellationToken);
        cancellationToken.ThrowIfCancellationRequested();
        ItineraryResponse response;
        try
        {
            response = output.Deserialize<ItineraryResponse>(ItineraryContract.JsonOptions) ??
                throw new JsonException();
        }
        catch (JsonException)
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        ItineraryValidation.Validate(response, request);
        cancellationToken.ThrowIfCancellationRequested();
        return response;
    }

    internal static JsonElement Context(ItineraryRequest request)
    {
        var context = JsonSerializer.SerializeToNode(request, ItineraryContract.JsonOptions)!.AsObject();
        if (!request.Options!.WeatherConditions)
        {
            context["weather"] = null;
        }

        if (!request.Options.AccommodationLocation)
        {
            context["accommodation"] = null;
        }

        if (!request.Options.PlacePriorities)
        {
            foreach (var place in context["places"]!.AsArray())
            {
                place!["priority"] = null;
            }
        }

        return JsonSerializer.SerializeToElement(context);
    }
}
