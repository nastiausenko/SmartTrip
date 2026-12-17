#region

using System.Net.Http.Headers;
using System.Security.Claims;
using System.Text.Encodings.Web;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authorization;
using Microsoft.Extensions.Options;

#endregion

namespace SmartTrip.Api.Authentication;

internal sealed class FirebaseBearerHandler(IOptionsMonitor<AuthenticationSchemeOptions> options,
    ILoggerFactory logger,
    UrlEncoder encoder,
    IFirebaseTokenValidator validator
)
    : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    internal const string SchemeName = "Firebase";

    protected override async Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        // Health remains available even when the auth verification service is unavailable.
        if (Context.GetEndpoint()?.Metadata.GetMetadata<IAllowAnonymous>() is not null)
        {
            return AuthenticateResult.NoResult();
        }

        if (!AuthenticationHeaderValue.TryParse(Request.Headers.Authorization, out var header) ||
            !header.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrWhiteSpace(header.Parameter))
        {
            return AuthenticateResult.NoResult();
        }

        try
        {
            var user = await validator.VerifyAsync(header.Parameter, Context.RequestAborted);
            if (string.IsNullOrWhiteSpace(user.Uid))
            {
                return AuthenticateResult.Fail("Invalid credentials.");
            }

            var identity =
                new ClaimsIdentity(
                [
                    new Claim(ClaimTypes.NameIdentifier, user.Uid), new Claim("sign_in_provider", user.SignInProvider),
                ], SchemeName);
            return AuthenticateResult.Success(new AuthenticationTicket(new ClaimsPrincipal(identity), SchemeName));
        }
        catch (InvalidFirebaseTokenException)
        {
            return AuthenticateResult.Fail("Invalid credentials.");
        }
        catch (FirebaseVerificationUnavailableException)
        {
            Context.Items["auth_unavailable"] = true;
            return AuthenticateResult.Fail("Verification unavailable.");
        }
    }

    protected override Task HandleChallengeAsync(AuthenticationProperties properties)
    {
        Response.StatusCode = Context.Items.ContainsKey("auth_unavailable") ? 503 : 401;
        if (Response.StatusCode == 401)
        {
            Response.Headers.WWWAuthenticate = "Bearer";
        }

        return Task.CompletedTask;
    }
}
