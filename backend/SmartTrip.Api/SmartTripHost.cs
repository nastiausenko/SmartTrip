using System.Diagnostics;
using SmartTrip.Api.Features.PackingList;
using SmartTrip.Api.Integrations.LLM;
using System.Net;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.AspNetCore.Http.Timeouts;
using Microsoft.AspNetCore.Mvc;

namespace SmartTrip.Api;

public static class SmartTripHost
{
    public static WebApplication Build(WebApplicationOptions options, Action<IServiceCollection>? configureServices = null)
    {
        var builder = WebApplication.CreateBuilder(options);
        var server = builder.Configuration.GetSection("Server");
        var maxBody = ReadLimit(server, "MaxRequestBodyBytes", 32 * 1024, int.MaxValue);
        var timeout = ReadLimit(server, "RequestTimeoutSeconds", 25, 3600);
        var requests = ReadLimit(server, "RequestsPerMinute", 5, int.MaxValue);
        var concurrent = ReadLimit(server, "MaxConcurrentRequests", 2, int.MaxValue);

        // Emit only the app's request summary, without URLs, headers, bodies or exception text.
        builder.Logging.AddFilter("Microsoft.AspNetCore", LogLevel.None);
        builder.Services.AddProblemDetails(options => options.CustomizeProblemDetails = context =>
        {
            context.ProblemDetails.Extensions["traceId"] = context.HttpContext.TraceIdentifier;
            context.ProblemDetails.Extensions.TryAdd("code", CodeFor(context.ProblemDetails.Status ?? 500));
        });
        builder.Services.AddHealthChecks();
        builder.Services.AddLlmClient();
        builder.Services.AddTransient<PackingListGenerator>();
        builder.Services.AddAuthentication(DevelopmentBearerHandler.SchemeName)
            .AddScheme<AuthenticationSchemeOptions, DevelopmentBearerHandler>(DevelopmentBearerHandler.SchemeName, _ => { });
        builder.Services.AddAuthorizationBuilder().SetFallbackPolicy(
            new AuthorizationPolicyBuilder(DevelopmentBearerHandler.SchemeName)
                .RequireAuthenticatedUser().Build());

        builder.WebHost.ConfigureKestrel(kestrel =>
        {
            kestrel.AddServerHeader = false;
            kestrel.Limits.MaxRequestBodySize = maxBody;
            kestrel.Limits.RequestHeadersTimeout = TimeSpan.FromSeconds(timeout);
            if (builder.Environment.IsDevelopment())
            {
                var port = server.GetValue("DevelopmentPort", 5080);
                if (port is < 0 or > 65535)
                    throw new InvalidOperationException("Server:DevelopmentPort is out of range.");
                kestrel.Listen(IPAddress.Loopback, port);
            }
        });

        builder.Services.AddRequestTimeouts(options => options.DefaultPolicy = new RequestTimeoutPolicy
        {
            Timeout = TimeSpan.FromSeconds(timeout),
            WriteTimeoutResponse = context => WriteProblem(context, StatusCodes.Status504GatewayTimeout)
        });

        // One configured development credential means one local quota partition.
        builder.Services.AddRateLimiter(options =>
        {
            options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
            options.GlobalLimiter = PartitionedRateLimiter.CreateChained(
                PartitionedRateLimiter.Create<HttpContext, string>(context => IsProtected(context)
                    ? RateLimitPartition.GetConcurrencyLimiter("dev", _ => new ConcurrencyLimiterOptions
                    {
                        PermitLimit = concurrent, QueueLimit = 0
                    })
                    : RateLimitPartition.GetNoLimiter("unlimited")),
                PartitionedRateLimiter.Create<HttpContext, string>(context => IsProtected(context)
                    ? RateLimitPartition.GetFixedWindowLimiter("dev", _ => new FixedWindowRateLimiterOptions
                    {
                        PermitLimit = requests, Window = TimeSpan.FromMinutes(1), QueueLimit = 0
                    })
                    : RateLimitPartition.GetNoLimiter("unlimited")));
            options.OnRejected = async (context, _) =>
            {
                if (context.Lease.TryGetMetadata(MetadataName.RetryAfter, out var retry))
                    context.HttpContext.Response.Headers.RetryAfter = Math.Ceiling(retry.TotalSeconds).ToString(System.Globalization.CultureInfo.InvariantCulture);
                await WriteProblem(context.HttpContext, StatusCodes.Status429TooManyRequests);
            };
        });

        configureServices?.Invoke(builder.Services);
        var app = builder.Build();
        if (app.Environment.IsDevelopment())
        {
            var provider = app.Services.GetRequiredService<Microsoft.Extensions.Options.IOptions<LlmOptions>>().Value.Provider;
            var model = provider.Equals("OpenAI", StringComparison.OrdinalIgnoreCase)
                ? app.Services.GetRequiredService<Microsoft.Extensions.Options.IOptions<OpenAIOptions>>().Value.Model
                : app.Services.GetRequiredService<Microsoft.Extensions.Options.IOptions<GeminiOptions>>().Value.Model;
            app.Logger.LogInformation("LLM configured provider {Provider} model {Model}", provider, model);
        }
        app.Use(async (context, next) =>
        {
            var started = Stopwatch.GetTimestamp();
            try { await next(context); }
            finally
            {
                app.Logger.LogInformation("HTTP {StatusCode} completed in {ElapsedMs:F1} ms",
                    context.Response.StatusCode, Stopwatch.GetElapsedTime(started).TotalMilliseconds);
            }
        });
        app.UseExceptionHandler(handler => handler.Run(context =>
        {
            var error = context.Features.Get<IExceptionHandlerFeature>()?.Error;
            if (error is LlmException llmError)
            {
                var (status, code) = llmError.Failure switch
                {
                    LlmFailure.NotConfigured => (503, "llm_not_configured"),
                    LlmFailure.Unavailable => (503, "llm_unavailable"),
                    LlmFailure.QuotaExceeded => (503, "llm_quota_exceeded"),
                    LlmFailure.ProviderRejected => (502, "llm_provider_rejected"),
                    LlmFailure.Refused => (422, "llm_refused"),
                    LlmFailure.InvalidResponse => (502, "llm_invalid_response"),
                    LlmFailure.IncompleteResponse => (502, "llm_incomplete_response"),
                    LlmFailure.Timeout => (504, "llm_timeout"),
                    _ => (500, "server_error")
                };
                if (llmError.RetryAfter is { } retryAfter)
                    context.Response.Headers.RetryAfter = Math.Ceiling(retryAfter.TotalSeconds)
                        .ToString(System.Globalization.CultureInfo.InvariantCulture);
                return WriteProblem(context, status, code);
            }
            return WriteProblem(context, error is BadHttpRequestException badRequest ? badRequest.StatusCode : 500);
        }));
        app.UseStatusCodePages(context => WriteProblem(context.HttpContext, context.HttpContext.Response.StatusCode));
        app.UseRouting();
        app.UseRequestTimeouts();
        app.UseAuthentication();
        app.UseAuthorization();
        app.UseRateLimiter();

        app.MapHealthChecks("/healthz").AllowAnonymous();
        app.MapPackingList();
        return app;
    }

    private static bool IsProtected(HttpContext context) =>
        context.GetEndpoint() is { } endpoint &&
        endpoint.Metadata.GetMetadata<IAllowAnonymous>() is null &&
        context.User.Identity?.IsAuthenticated == true;

    private static async Task WriteProblem(HttpContext context, int status, string? code = null)
    {
        context.Response.StatusCode = status;
        var problem = new ProblemDetails { Status = status };
        problem.Extensions["traceId"] = context.TraceIdentifier;
        problem.Extensions["code"] = code ?? CodeFor(status);
        var written = await context.RequestServices.GetRequiredService<IProblemDetailsService>()
            .TryWriteAsync(new ProblemDetailsContext
            {
                HttpContext = context,
                ProblemDetails = problem
            });
        if (!written)
        {
            await context.Response.WriteAsJsonAsync(problem, options: (System.Text.Json.JsonSerializerOptions?)null, contentType: "application/problem+json", cancellationToken: default);
        }
    }

    private static string CodeFor(int status) => status switch
    {
        400 => "invalid_request",
        401 => "unauthorized",
        403 => "forbidden",
        404 => "not_found",
        413 => "payload_too_large",
        429 => "rate_limit_exceeded",
        504 => "request_timeout",
        _ => status >= 500 ? "server_error" : "request_error"
    };

    private static int ReadLimit(IConfiguration config, string key, int fallback, int maximum)
    {
        var value = config.GetValue(key, fallback);
        return value > 0 && value <= maximum ? value
            : throw new InvalidOperationException($"Server:{key} is out of range.");
    }
}
