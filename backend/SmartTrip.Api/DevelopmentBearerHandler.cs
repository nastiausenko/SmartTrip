#region

using System.Net;
using System.Net.Http.Headers;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using Microsoft.AspNetCore.Authentication;
using Microsoft.Extensions.Options;

#endregion

namespace SmartTrip.Api;

internal sealed class DevelopmentBearerHandler(IOptionsMonitor<AuthenticationSchemeOptions> options,
    ILoggerFactory logger,
    UrlEncoder encoder,
    IHostEnvironment environment,
    IConfiguration configuration
)
    : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    internal const string SchemeName = "DevelopmentBearer";

    protected override Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        if (!environment.IsDevelopment() || configuration["Authentication:Mode"] != "LocalDevelopment" ||
            Context.Connection.RemoteIpAddress is not { } remote || !IPAddress.IsLoopback(remote) ||
            Context.Connection.LocalIpAddress is not { } local || !IPAddress.IsLoopback(local))
        {
            return Task.FromResult(AuthenticateResult.NoResult());
        }

        string? token = configuration["DevAccess:Token"];
        if (string.IsNullOrWhiteSpace(token) ||
            !AuthenticationHeaderValue.TryParse(Request.Headers.Authorization, out var header) ||
            !header.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrEmpty(header.Parameter) ||
            !CryptographicOperations.FixedTimeEquals(Hash(token), Hash(header.Parameter)))
        {
            return Task.FromResult(AuthenticateResult.Fail("Invalid development credentials."));
        }

        var identity = new ClaimsIdentity([new Claim(ClaimTypes.NameIdentifier, "local-development")], SchemeName);
        return Task.FromResult(
            AuthenticateResult.Success(new AuthenticationTicket(new ClaimsPrincipal(identity), SchemeName)));
    }

    protected override Task HandleChallengeAsync(AuthenticationProperties properties)
    {
        Response.StatusCode = StatusCodes.Status401Unauthorized;
        Response.Headers.WWWAuthenticate = "Bearer";
        return Task.CompletedTask;
    }

    private static byte[] Hash(string value)
    {
        return SHA256.HashData(Encoding.UTF8.GetBytes(value));
    }
}
