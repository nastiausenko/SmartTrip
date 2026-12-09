#region

using FirebaseAdmin;
using FirebaseAdmin.Auth;
using Newtonsoft.Json.Linq;

#endregion

namespace SmartTrip.Api.Authentication;

public record VerifiedFirebaseUser(string Uid, string SignInProvider);

public interface IFirebaseTokenValidator
{
    Task<VerifiedFirebaseUser> VerifyAsync(string token, CancellationToken cancellationToken);
}

public sealed class InvalidFirebaseTokenException : Exception;

public sealed class FirebaseVerificationUnavailableException : Exception;

public sealed class FirebaseTokenValidator(FirebaseApp app) : IFirebaseTokenValidator, IDisposable
{
    public async Task<VerifiedFirebaseUser> VerifyAsync(string token, CancellationToken cancellationToken)
    {
        try
        {
            var auth = FirebaseAuth.GetAuth(app);
            var decoded = await auth.VerifyIdTokenAsync(token, true, cancellationToken);
            var user = await auth.GetUserAsync(decoded.Uid, cancellationToken);
            if (user.Disabled)
            {
                throw new InvalidFirebaseTokenException();
            }

            string? provider = decoded.Claims.TryGetValue("firebase", out object? firebase) &&
                firebase is JObject claims && claims["sign_in_provider"]?.Type == JTokenType.String
                    ? claims.Value<string>("sign_in_provider")
                    : null;
            if (string.IsNullOrWhiteSpace(decoded.Uid) || string.IsNullOrWhiteSpace(provider))
            {
                throw new InvalidFirebaseTokenException();
            }

            return new VerifiedFirebaseUser(decoded.Uid, provider);
        }
        catch (FirebaseAuthException error) when (error.AuthErrorCode is AuthErrorCode.InvalidIdToken
            or AuthErrorCode.ExpiredIdToken or AuthErrorCode.RevokedIdToken or AuthErrorCode.UserNotFound)
        {
            throw new InvalidFirebaseTokenException();
        }
        catch (ArgumentException)
        {
            throw new InvalidFirebaseTokenException();
        }
        catch (FirebaseException)
        {
            throw new FirebaseVerificationUnavailableException();
        }
        catch (HttpRequestException)
        {
            throw new FirebaseVerificationUnavailableException();
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new FirebaseVerificationUnavailableException();
        }
    }

    public void Dispose()
    {
        app.Delete();
    }
}
