#region

using System.Text.Json;

#endregion

namespace SmartTrip.Api.Features.Itinerary;

public static class ItineraryEndpoint
{
    public static void MapItinerary(this WebApplication app)
    {
        Map(app);
    }

    private static void Map(WebApplication app)
    {
        app.MapPost("/api/v1/ai/itinerary",
            (HttpRequest http, ItineraryGenerator generator, CancellationToken ct) =>
                Generate(http, generator.GenerateAsync, ct)).RequireAuthorization();
        app.MapPost("/api/v1/ai/itinerary/recommendations",
            (HttpRequest http, ItineraryRecommendationsGenerator generator, CancellationToken ct) =>
                Generate(http, generator.GenerateAsync, ct)).RequireAuthorization();
    }

    private static async Task<IResult> Generate<T>(
        HttpRequest httpRequest,
        Func<ItineraryRequest, CancellationToken, Task<T>> generate,
        CancellationToken cancellationToken)
    {
        if (!httpRequest.HasJsonContentType())
        {
            return Results.Problem(statusCode: 415, extensions: new Dictionary<string, object?>
            {
                ["code"] = "invalid_request",
            });
        }

        ItineraryRequest? request;
        try
        {
            request = await JsonSerializer.DeserializeAsync<ItineraryRequest>(httpRequest.Body,
                ItineraryContract.JsonOptions, cancellationToken);
        }
        catch (JsonException)
        {
            return Results.ValidationProblem(new Dictionary<string, string[]>
            {
                ["request"] = ["Invalid JSON or unsupported fields."],
            });
        }

        if (request is null)
        {
            return Results.ValidationProblem(new Dictionary<string, string[]>
            {
                ["request"] = ["A JSON object is required."],
            });
        }

        Dictionary<string, string[]> errors = ItineraryValidation.Validate(request);
        if (errors.Count > 0)
        {
            httpRequest.HttpContext.RequestServices.GetRequiredService<ILoggerFactory>()
                .CreateLogger("ItineraryValidation")
                .LogWarning("Itinerary request rejected: fields={Fields}", string.Join(",", errors.Keys.Order()));
            return Results.ValidationProblem(errors);
        }

        return Results.Ok(await generate(request, cancellationToken));
    }
}
