#region

using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Security.Claims;
using System.Text.Json;
using System.Threading.RateLimiting;
using FirebaseAdmin;
using Google.Apis.Auth.OAuth2;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.AspNetCore.Http.Timeouts;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Authentication;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Features.Itinerary;
using SmartTrip.Api.Features.PackingList;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.LLM;

#endregion

namespace SmartTrip.Api;

public static class SmartTripHost
{
    public static WebApplication Build(
        WebApplicationOptions options,
        Action<IServiceCollection>? configureServices = null)
    {
        var builder = WebApplication.CreateBuilder(options);
        var server = builder.Configuration.GetSection("Server");
        int maxBody = ReadLimit(server, "MaxRequestBodyBytes", 32 * 1024, int.MaxValue);
        int timeout = ReadLimit(server, "RequestTimeoutSeconds", 25, 3600);
        int requests = ReadLimit(server, "RequestsPerMinute", 5, int.MaxValue);
        int concurrent = ReadLimit(server, "MaxConcurrentRequests", 2, int.MaxValue);

        // Emit only the app's request summary, without URLs, headers, bodies or exception text.
        builder.Logging.AddFilter("Microsoft.AspNetCore", LogLevel.None);
        builder.Services.AddProblemDetails(options => options.CustomizeProblemDetails = context =>
        {
            context.ProblemDetails.Extensions["traceId"] = context.HttpContext.TraceIdentifier;
            context.ProblemDetails.Extensions.TryAdd("code", CodeFor(context.ProblemDetails.Status ?? 500));
        });
        builder.Services.AddHealthChecks();
        builder.Services.AddPlaceCatalog(builder.Configuration);
        builder.Services.AddPlaceResolver();
        builder.Services.AddCommonsPhotos();
        builder.Services.AddLlmClient();
        builder.Services.AddTransient<PackingListGenerator>();
        builder.Services.AddTransient<ItineraryGenerator>();
        builder.Services.AddTransient<ItineraryRecommendationsGenerator>();
        string authMode = builder.Configuration["Authentication:Mode"] ?? "Firebase";
        bool localAuth = authMode == "LocalDevelopment";
        if ((authMode != "Firebase" && !localAuth) || (localAuth && !builder.Environment.IsDevelopment()))
        {
            throw new InvalidOperationException("Invalid Authentication:Mode for this environment.");
        }

        string scheme = localAuth ? DevelopmentBearerHandler.SchemeName : FirebaseBearerHandler.SchemeName;
        if (localAuth)
        {
            if (string.IsNullOrWhiteSpace(builder.Configuration["DevAccess:Token"]))
            {
                throw new InvalidOperationException("LocalDevelopment requires DevAccess:Token.");
            }

            builder.Services.AddAuthentication(scheme)
                .AddScheme<AuthenticationSchemeOptions, DevelopmentBearerHandler>(scheme, _ =>
                {
                });
        }
        else
        {
            string? projectId = builder.Configuration["Firebase:ProjectId"];
            if (string.IsNullOrWhiteSpace(projectId))
            {
                throw new InvalidOperationException("Firebase:ProjectId is required.");
            }

            if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("FIREBASE_AUTH_EMULATOR_HOST")))
            {
                throw new InvalidOperationException("Auth emulator is not supported by this host.");
            }

            builder.Services.AddSingleton<IFirebaseTokenValidator>(_ => new FirebaseTokenValidator(
                FirebaseApp.Create(new AppOptions
                    {
                        ProjectId = projectId, Credential = GoogleCredential.GetApplicationDefault(),
                    },
                    "smarttrip-" + Guid.NewGuid().ToString("N"))));
            builder.Services.AddAuthentication(scheme)
                .AddScheme<AuthenticationSchemeOptions, FirebaseBearerHandler>(scheme, _ =>
                {
                });
        }

        var authorizationPolicy = new AuthorizationPolicyBuilder(scheme).RequireAuthenticatedUser()
            .RequireClaim(ClaimTypes.NameIdentifier)
            .RequireAssertion(context => context.User.FindFirst("sign_in_provider")?.Value != "anonymous").Build();
        builder.Services.AddAuthorizationBuilder()
            .SetDefaultPolicy(authorizationPolicy).SetFallbackPolicy(authorizationPolicy);

        builder.WebHost.ConfigureKestrel(kestrel =>
        {
            kestrel.AddServerHeader = false;
            kestrel.Limits.MaxRequestBodySize = maxBody;
            kestrel.Limits.RequestHeadersTimeout = TimeSpan.FromSeconds(timeout);
            if (builder.Environment.IsDevelopment())
            {
                int port = server.GetValue("DevelopmentPort", 5080);
                if (port is < 0 or > 65535)
                {
                    throw new InvalidOperationException("Server:DevelopmentPort is out of range.");
                }

                kestrel.Listen(IPAddress.Loopback, port);
            }
        });

        builder.Services.AddRequestTimeouts(options => options.DefaultPolicy = new RequestTimeoutPolicy
        {
            Timeout = TimeSpan.FromSeconds(timeout),
            WriteTimeoutResponse = context => WriteProblem(context, StatusCodes.Status504GatewayTimeout),
        });

        // Only verified identities reach these per-process UID partitions.
        builder.Services.AddRateLimiter(options =>
        {
            options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
            options.GlobalLimiter = PartitionedRateLimiter.CreateChained(
                PartitionedRateLimiter.Create<HttpContext, string>(context => IsProtected(context)
                    ? RateLimitPartition.GetConcurrencyLimiter(PartitionKey(context), _ => new ConcurrencyLimiterOptions
                    {
                        PermitLimit =
                            context.GetEndpoint()?.Metadata.GetMetadata<PlaceResolveRatePolicy>()?.Concurrent ??
                            concurrent,
                        QueueLimit = 0,
                    })
                    : RateLimitPartition.GetNoLimiter("unlimited")),
                PartitionedRateLimiter.Create<HttpContext, string>(context => IsProtected(context)
                    ? RateLimitPartition.GetFixedWindowLimiter(PartitionKey(context), _ =>
                        new FixedWindowRateLimiterOptions
                        {
                            PermitLimit =
                                context.GetEndpoint()?.Metadata.GetMetadata<PlaceResolveRatePolicy>()
                                    ?.RequestsPerMinute ?? requests,
                            Window = TimeSpan.FromMinutes(1),
                            QueueLimit = 0,
                        })
                    : RateLimitPartition.GetNoLimiter("unlimited")));
            options.OnRejected = async (context, _) =>
            {
                if (context.Lease.TryGetMetadata(MetadataName.RetryAfter, out var retry))
                {
                    context.HttpContext.Response.Headers.RetryAfter =
                        Math.Ceiling(retry.TotalSeconds).ToString(CultureInfo.InvariantCulture);
                }

                await WriteProblem(context.HttpContext, StatusCodes.Status429TooManyRequests);
            };
        });

        configureServices?.Invoke(builder.Services);
        var app = builder.Build();
        if (!localAuth)
        {
            _ = app.Services.GetRequiredService<IFirebaseTokenValidator>();
        }

        if (app.Environment.IsDevelopment())
        {
            string provider = app.Services.GetRequiredService<IOptions<LlmOptions>>().Value.Provider;
            string model = provider.Equals("OpenAI", StringComparison.OrdinalIgnoreCase)
                ? app.Services.GetRequiredService<IOptions<OpenAIOptions>>().Value.Model
                : app.Services.GetRequiredService<IOptions<GeminiOptions>>().Value.Model;
            app.Logger.LogInformation("LLM configured provider {Provider} model {Model}", provider, model);
        }

        app.Use(async (context, next) =>
        {
            long started = Stopwatch.GetTimestamp();
            try
            {
                await next(context);
            }
            finally
            {
                if (app.Environment.IsDevelopment())
                {
                    string route = (context.GetEndpoint() as RouteEndpoint)?.RoutePattern.RawText ?? "unmatched";
                    app.Logger.LogInformation("HTTP method {Method} path {Path} status {StatusCode} trace {TraceId}",
                        context.Request.Method, route, context.Response.StatusCode, context.TraceIdentifier);
                }

                app.Logger.LogInformation("HTTP {StatusCode} completed in {ElapsedMs:F1} ms",
                    context.Response.StatusCode, Stopwatch.GetElapsedTime(started).TotalMilliseconds);
            }
        });
        app.UseExceptionHandler(handler => handler.Run(context =>
        {
            var error = context.Features.Get<IExceptionHandlerFeature>()?.Error;
            if (error is LlmException llmError)
            {
                (int status, string code) = llmError.Failure switch
                {
                    LlmFailure.NotConfigured => (503, "llm_not_configured"),
                    LlmFailure.Unavailable => (503, "llm_unavailable"),
                    LlmFailure.QuotaExceeded => (503, "llm_quota_exceeded"),
                    LlmFailure.ProviderRejected => (502, "llm_provider_rejected"),
                    LlmFailure.Refused => (422, "llm_refused"),
                    LlmFailure.InvalidResponse => (502, "llm_invalid_response"),
                    LlmFailure.IncompleteResponse => (502, "llm_incomplete_response"),
                    LlmFailure.Timeout => (504, "llm_timeout"),
                    _ => (500, "server_error"),
                };
                if (llmError.RetryAfter is { } retryAfter)
                {
                    context.Response.Headers.RetryAfter = Math.Ceiling(retryAfter.TotalSeconds)
                        .ToString(CultureInfo.InvariantCulture);
                }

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
        app.MapItinerary();
        app.MapPlaceResolve();
        return app;
    }

    private static string PartitionKey(HttpContext context)
    {
        return (context.GetEndpoint()?.Metadata.GetMetadata<PlaceResolveRatePolicy>() is null ? "" : "place-resolve:") +
            context.User.Identity?.AuthenticationType + ":" + context.User.FindFirstValue(ClaimTypes.NameIdentifier);
    }

    private static bool IsProtected(HttpContext context)
    {
        return context.GetEndpoint() is { } endpoint &&
            endpoint.Metadata.GetMetadata<IAllowAnonymous>() is null &&
            context.User.Identity?.IsAuthenticated == true;
    }

    private static async Task WriteProblem(HttpContext context, int status, string? code = null)
    {
        context.Response.StatusCode = status;
        var problem = new ProblemDetails
        {
            Status = status,
        };
        problem.Extensions["traceId"] = context.TraceIdentifier;
        problem.Extensions["code"] =
            code ?? (context.Items.ContainsKey("auth_unavailable") ? "auth_unavailable" : CodeFor(status));
        bool written = await context.RequestServices.GetRequiredService<IProblemDetailsService>()
            .TryWriteAsync(new ProblemDetailsContext
            {
                HttpContext = context, ProblemDetails = problem,
            });
        if (!written)
        {
            await context.Response.WriteAsJsonAsync(problem, (JsonSerializerOptions?)null, "application/problem+json",
                default(CancellationToken));
        }
    }

    private static string CodeFor(int status)
    {
        return status switch
        {
            400 => "invalid_request",
            401 => "unauthorized",
            403 => "forbidden",
            404 => "not_found",
            413 => "payload_too_large",
            429 => "rate_limit_exceeded",
            504 => "request_timeout",
            _ => status >= 500 ? "server_error" : "request_error",
        };
    }

    private static int ReadLimit(
        IConfiguration config,
        string key,
        int fallback,
        int maximum)
    {
        int value = config.GetValue(key, fallback);
        return value > 0 && value <= maximum
            ? value
            : throw new InvalidOperationException($"Server:{key} is out of range.");
    }
}
