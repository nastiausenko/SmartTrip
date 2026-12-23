#region

using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Options;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

public sealed class GeminiLlmClient(HttpClient httpClient,
    IOptions<GeminiOptions> options,
    ILogger<GeminiLlmClient>? logger = null,
    IHostEnvironment? environment = null
) : ILlmClient
{
    internal const long MaxResponseBytes = 1024 * 1024;
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);

    public async Task<JsonElement> GenerateAsync(LlmRequest request, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        ArgumentNullException.ThrowIfNull(request);
        ArgumentException.ThrowIfNullOrWhiteSpace(request.SystemInstruction);
        if (request.Context.ValueKind is JsonValueKind.Undefined ||
            request.ResponseSchema.ValueKind is not JsonValueKind.Object)
        {
            throw new ArgumentException("A JSON context and an object response schema are required.", nameof(request));
        }

        var settings = options.Value;
        if (string.IsNullOrWhiteSpace(settings.ApiKey))
        {
            throw new LlmException(LlmFailure.NotConfigured);
        }

        int maxOutputTokens = request.MaxOutputTokens ?? settings.MaxOutputTokens;
        if (maxOutputTokens <= 0 || maxOutputTokens > settings.MaxOutputTokens)
        {
            throw new ArgumentOutOfRangeException(nameof(request), "Output token limit exceeds the configured budget.");
        }

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(settings.TimeoutSeconds));
        using var message = new HttpRequestMessage(HttpMethod.Post, $"models/{settings.Model}:generateContent");
        message.Headers.Add("x-goog-api-key", settings.ApiKey);
        message.Content = JsonContent.Create(new
        {
            systemInstruction = new
            {
                parts = new[]
                {
                    new
                    {
                        text = request.SystemInstruction,
                    },
                },
            },
            contents = new[]
            {
                new
                {
                    role = "user",
                    parts = new[]
                    {
                        new
                        {
                            text = request.Context.GetRawText(),
                        },
                    },
                },
            },
            generationConfig = new
            {
                candidateCount = 1,
                responseMimeType = "application/json",
                responseJsonSchema = request.ResponseSchema,
                maxOutputTokens,
            },
        });

        bool diagnosticsEnabled = environment?.IsDevelopment() == true;
        if (diagnosticsEnabled)
        {
            logger?.LogInformation("Gemini request model {Model}", settings.Model);
        }

        try
        {
            // The same deadline covers headers and the bounded response body.
            using var response =
                await httpClient.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if (!response.IsSuccessStatusCode)
            {
                if (diagnosticsEnabled)
                {
                    var diagnostic = await LlmDiagnostics.ReadAsync(response.Content, deadline.Token);
                    cancellationToken.ThrowIfCancellationRequested();
                    logger?.LogWarning(
                        "Gemini model {Model} HTTP {ProviderStatus} code {ProviderCode}: {ProviderMessage}",
                        settings.Model, (int)response.StatusCode, diagnostic.Code, diagnostic.Message);
                }

                throw LlmHttpErrors.FromResponse(response);
            }

            if (diagnosticsEnabled)
            {
                logger?.LogInformation("Gemini model {Model} HTTP {ProviderStatus}", settings.Model,
                    (int)response.StatusCode);
            }

            if (response.Content.Headers.ContentLength > MaxResponseBytes)
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            await response.Content.LoadIntoBufferAsync(MaxResponseBytes, deadline.Token);
            byte[] bytes = await response.Content.ReadAsByteArrayAsync(deadline.Token);
            if (bytes.Length == 0 || bytes.Length > MaxResponseBytes)
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            var envelope = JsonSerializer.Deserialize<GeminiResponse>(bytes, JsonOptions)
                ?? throw new LlmException(LlmFailure.InvalidResponse);
            deadline.Token.ThrowIfCancellationRequested();
            if (diagnosticsEnabled)
            {
                LlmDiagnostics.LogTokenUsage(logger, "Gemini", settings.Model, envelope.UsageMetadata);
            }

            if (diagnosticsEnabled && envelope.Candidates is { Length: 1 } &&
                envelope.Candidates[0]?.FinishReason == "MAX_TOKENS")
            {
                logger?.LogWarning("Gemini output incomplete: max_output_tokens");
            }

            var result = ReadResult(envelope);
            deadline.Token.ThrowIfCancellationRequested();
            return result;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw new OperationCanceledException(cancellationToken);
        }
        catch (OperationCanceledException)
        {
            throw new LlmException(LlmFailure.Timeout);
        }
        catch (HttpRequestException error) when (error.HttpRequestError == HttpRequestError.ConfigurationLimitExceeded)
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }
        catch (IOException)
        {
            throw new LlmException(LlmFailure.Unavailable);
        }
        catch (HttpRequestException)
        {
            throw new LlmException(LlmFailure.Unavailable);
        }
        catch (JsonException)
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }
    }

    private static JsonElement ReadResult(GeminiResponse response)
    {
        if (response.PromptFeedback?.BlockReason is { } blockReason && blockReason != "BLOCK_REASON_UNSPECIFIED")
        {
            throw new LlmException(LlmFailure.Refused);
        }

        if (response.Candidates is not { Length: 1 } || response.Candidates[0] is not { } candidate)
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        if (candidate.FinishReason is "SAFETY" or "RECITATION" or "BLOCKLIST" or "PROHIBITED_CONTENT" or "SPII"
            or "LANGUAGE" or "IMAGE_SAFETY" or "ESCALATION" or "PUP_LIMITED_DISABLED")
        {
            throw new LlmException(LlmFailure.Refused);
        }

        if (candidate.FinishReason != "STOP")
        {
            throw new LlmException(LlmFailure.IncompleteResponse);
        }

        if (candidate.Content?.Parts is not { Length: > 0 } parts)
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        var text = new StringBuilder();
        foreach (var part in parts)
        {
            if (part is null)
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            if (part.Thought)
            {
                continue;
            }

            if (part.Text is null || part.Extra is { Count: > 0 })
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            text.Append(part.Text);
        }

        if (string.IsNullOrWhiteSpace(text.ToString()))
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        using var json = JsonDocument.Parse(text.ToString());
        return json.RootElement.Clone();
    }
}
