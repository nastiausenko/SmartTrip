#region

using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using SmartTrip.Api;

#endregion

if (args.Contains("--llm-only", StringComparer.Ordinal))
{
    await LlmChecks.RunAsync();
    await OpenAIChecks.RunAsync();
    return;
}

if (args.Contains("--packing-only", StringComparer.Ordinal))
{
    await PackingListChecks.RunAsync();
    return;
}

if (args.Contains("--commons-only", StringComparer.Ordinal))
{
    await CommonsChecks.RunAsync();
    if (args.Contains("--postgres", StringComparer.Ordinal))
    {
        await PlaceCatalogChecks.RunAsync(true);
    }

    return;
}

if (args.Contains("--place-resolver-only", StringComparer.Ordinal))
{
    await GeographicSourceChecks.RunAsync();
    if (args.Contains("--postgres", StringComparer.Ordinal))
    {
        await PlaceCatalogChecks.RunAsync(true);
    }

    return;
}

if (args.Contains("--place-catalog-only", StringComparer.Ordinal))
{
    await PlaceCatalogChecks.RunAsync(args.Contains("--postgres", StringComparer.Ordinal));
    return;
}

if (args.Contains("--itinerary-only", StringComparer.Ordinal))
{
    await ItineraryChecks.RunAsync();
    return;
}

await CommonsChecks.RunAsync();
await GeographicSourceChecks.RunAsync();
await PlaceCatalogChecks.RunAsync(false);

await LlmChecks.RunAsync();
await OpenAIChecks.RunAsync();
await PackingListChecks.RunAsync();
await ItineraryChecks.RunAsync();
await FirebaseAuthChecks.RunAsync();
if (args.Contains("--llm-packing-only", StringComparer.Ordinal))
{
    return;
}

string token = Guid.NewGuid().ToString("N");
var entered = new SemaphoreSlim(0);
var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

await using (var app = CreateHost("Development"))
{
    app.MapGet("/probe", () => Results.Ok());
    app.MapGet("/hold", async (CancellationToken cancellationToken) =>
    {
        entered.Release();
        await release.Task.WaitAsync(cancellationToken);
        return Results.Ok();
    });
    app.MapPost("/body", async (HttpRequest request, CancellationToken cancellationToken) =>
    {
        await request.Body.CopyToAsync(Stream.Null, cancellationToken);
        return Results.Ok();
    });
    await app.StartAsync();
    using var client = new HttpClient
    {
        BaseAddress = new Uri(app.Urls.Single()),
    };
    using var health = await client.GetAsync("/healthz");
    Require(health.StatusCode == HttpStatusCode.OK, "Anonymous health check");
    using var missingToken = await client.GetAsync("/probe");
    await RequireProblem(missingToken, HttpStatusCode.Unauthorized, "unauthorized");
    Require(missingToken.Headers.WwwAuthenticate.Any(value => value.Scheme == "Bearer"), "Bearer challenge");
    client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "incorrect");
    using var wrongToken = await client.GetAsync("/probe");
    await RequireProblem(wrongToken, HttpStatusCode.Unauthorized, "unauthorized");

    client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
    using (var oversized = await client.PostAsync("/body", new ByteArrayContent(new byte[32769])))
    {
        await RequireProblem(oversized, HttpStatusCode.RequestEntityTooLarge, "payload_too_large");
    }

    Task<HttpResponseMessage> first = client.GetAsync("/hold");
    Task<HttpResponseMessage> second = client.GetAsync("/hold");
    try
    {
        Require(await entered.WaitAsync(TimeSpan.FromSeconds(5)), "First concurrent request entered");
        Require(await entered.WaitAsync(TimeSpan.FromSeconds(5)), "Second concurrent request entered");
        using var busy = await client.GetAsync("/probe");
        await RequireProblem(busy, HttpStatusCode.TooManyRequests, "rate_limit_exceeded");
    }
    finally
    {
        release.TrySetResult();
    }

    using var firstResult = await first;
    using var secondResult = await second;
    Require(firstResult.IsSuccessStatusCode && secondResult.IsSuccessStatusCode, "Accepted requests completed");

    for (int i = 0; i < 2; i++)
    {
        using var response = await client.GetAsync("/probe");
        Require(response.IsSuccessStatusCode, "Request within the minute allowance");
    }

    using var limited = await client.GetAsync("/probe");
    await RequireProblem(limited, HttpStatusCode.TooManyRequests, "rate_limit_exceeded");
    Require(limited.Headers.RetryAfter is not null, "Retry-After for the time limit");
}

await using (var app = CreateHost("Development", "--Server:RequestTimeoutSeconds=1"))
{
    app.MapGet("/slow", async (CancellationToken cancellationToken) =>
    {
        await Task.Delay(TimeSpan.FromSeconds(10), cancellationToken);
        return Results.Ok();
    });
    await app.StartAsync();
    using var client = new HttpClient
    {
        BaseAddress = new Uri(app.Urls.Single()),
    };
    client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
    using var response = await client.GetAsync("/slow");
    await RequireProblem(response, HttpStatusCode.GatewayTimeout, "request_timeout");
}

try
{
    await using var invalid = CreateHost("Production", "--urls=http://127.0.0.1:0");
    throw new Exception("Production accepted LocalDevelopment auth mode.");
}
catch (InvalidOperationException)
{
}

await using (var app = CreateHost("Development"))
{
    app.MapGet("/failure", (HttpContext _) => Task.FromException(
        new InvalidOperationException("Sensitive internal diagnostic")));
    await app.StartAsync();
    using var client = new HttpClient
    {
        BaseAddress = new Uri(app.Urls.Single()),
    };
    client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
    client.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("text/plain"));
    using var failure = await client.GetAsync("/failure");
    await RequireProblem(failure, HttpStatusCode.InternalServerError, "server_error");
    Require(!(await failure.Content.ReadAsStringAsync()).Contains("Sensitive"), "Exception details are private");
}

await using (var app = CreateHost("Development", "--Server:RequestsPerMinute=100"))
{
    await LlmChecks.CheckProblemDetailsAsync(app, token);
}

Console.WriteLine(
    "Infrastructure checks passed: health, authentication, body size, concurrency, rate, timeout, production rejection, safe errors.");

WebApplication CreateHost(string environment, params string[] args)
{
    return SmartTripHost.Build(new WebApplicationOptions
    {
        ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
        EnvironmentName = environment,
        Args =
        [
            "--Authentication:Mode=LocalDevelopment",
            "--Server:DevelopmentPort=0",
            $"--DevAccess:Token={token}",
            .. args,
        ],
    });
}

static async Task RequireProblem(HttpResponseMessage response, HttpStatusCode status, string code)
{
    Require(response.StatusCode == status, $"Expected HTTP {(int)status}, received {(int)response.StatusCode}");
    Require(response.Content.Headers.ContentType?.MediaType == "application/problem+json",
        "Problem Details media type");
    using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
    Require(json.RootElement.GetProperty("code").GetString() == code, $"Problem code {code}");
    Require(json.RootElement.TryGetProperty("traceId", out _), "Problem traceId");
}

static void Require(bool condition, string description)
{
    if (!condition)
    {
        throw new InvalidOperationException(description);
    }
}
