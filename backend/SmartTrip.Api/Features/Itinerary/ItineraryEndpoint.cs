using System.Text.Json;

namespace SmartTrip.Api.Features.Itinerary;

public static class ItineraryEndpoint
{
    public static void MapItinerary(this WebApplication app) =>
        app.MapPost("/api/v1/ai/itinerary", Generate).RequireAuthorization();

    private static async Task<IResult> Generate(HttpRequest httpRequest, ItineraryGenerator generator, CancellationToken cancellationToken)
    {
        if (!httpRequest.HasJsonContentType())
            return Results.Problem(statusCode: 415, extensions: new Dictionary<string, object?> { ["code"] = "invalid_request" });
        ItineraryRequest? request;
        try
        {
            request = await JsonSerializer.DeserializeAsync<ItineraryRequest>(httpRequest.Body, ItineraryContract.JsonOptions, cancellationToken);
        }
        catch (JsonException)
        {
            return Results.ValidationProblem(new Dictionary<string, string[]> { ["request"] = ["Invalid JSON or unsupported fields."] });
        }
        if (request is null)
            return Results.ValidationProblem(new Dictionary<string, string[]> { ["request"] = ["A JSON object is required."] });
        var errors = ItineraryValidation.Validate(request);
        if (errors.Count > 0) return Results.ValidationProblem(errors);
        return Results.Ok(await generator.GenerateAsync(request, cancellationToken));
    }
}
