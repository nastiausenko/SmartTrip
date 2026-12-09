#region

using System.Text.Json;

#endregion

namespace SmartTrip.Api.Features.PackingList;

public static class PackingListEndpoint
{
    public static void MapPackingList(this WebApplication app)
    {
        app.MapPost("/api/v1/ai/packing-list", Generate).RequireAuthorization();
    }

    private static async Task<IResult> Generate(
        HttpRequest httpRequest,
        PackingListGenerator generator,
        CancellationToken cancellationToken)
    {
        if (!httpRequest.HasJsonContentType())
        {
            return Results.Problem(statusCode: 415, extensions: new Dictionary<string, object?>
            {
                ["code"] = "invalid_request",
            });
        }

        PackingListRequest? request;
        try
        {
            request = await JsonSerializer.DeserializeAsync<PackingListRequest>(httpRequest.Body,
                PackingListContract.JsonOptions, cancellationToken);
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

        Dictionary<string, string[]> errors = PackingListValidation.Validate(request);
        if (errors.Count > 0)
        {
            return Results.ValidationProblem(errors);
        }

        return Results.Ok(await generator.GenerateAsync(request, cancellationToken));
    }
}
