#region

using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Options;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

public sealed class OpenAILlmClient(HttpClient httpClient,
    IOptions<OpenAIOptions> options,
    ILogger<OpenAILlmClient>? logger = null,
    IHostEnvironment? environment = null
) : ILlmClient
{
    private const long MaxResponseBytes = 1024 * 1024;
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);

    public async Task<JsonElement> GenerateAsync(LlmRequest request, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        ArgumentNullException.ThrowIfNull(request);
        ArgumentException.ThrowIfNullOrWhiteSpace(request.SystemInstruction);
        if (request.Context.ValueKind == JsonValueKind.Undefined ||
            request.ResponseSchema.ValueKind != JsonValueKind.Object)
        {
            throw new ArgumentException("A JSON context and object response schema are required.", nameof(request));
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

        var schema = OpenAIJsonSchema.Adapt(request.ResponseSchema);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(settings.TimeoutSeconds));
        using var message = new HttpRequestMessage(HttpMethod.Post, "responses");
        message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", settings.ApiKey);
        message.Content = JsonContent.Create(new
        {
            model = settings.Model,
            instructions = request.SystemInstruction,
            input = new[]
            {
                new
                {
                    role = "user", content = request.Context.GetRawText(),
                },
            },
            text = new
            {
                format = new
                {
                    type = "json_schema", name = "structured_result", strict = true, schema,
                },
            },
            max_output_tokens = maxOutputTokens,
            store = false,
        });
        bool diagnosticsEnabled = environment?.IsDevelopment() == true;
        if (diagnosticsEnabled)
        {
            logger?.LogInformation("OpenAI request model {Model}", settings.Model);
        }

        try
        {
            using var response =
                await httpClient.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if (!response.IsSuccessStatusCode)
            {
                if (diagnosticsEnabled)
                {
                    var diagnostic = await LlmDiagnostics.ReadAsync(response.Content, deadline.Token, "OpenAI");
                    cancellationToken.ThrowIfCancellationRequested();
                    logger?.LogWarning(
                        "OpenAI model {Model} HTTP {ProviderStatus} code {ProviderCode}: {ProviderMessage}",
                        settings.Model, (int)response.StatusCode, diagnostic.Code, diagnostic.Message);
                }

                throw LlmHttpErrors.FromResponse(response);
            }

            if (diagnosticsEnabled)
            {
                logger?.LogInformation("OpenAI model {Model} HTTP {ProviderStatus}", settings.Model,
                    (int)response.StatusCode);
            }

            if (response.Content.Headers.ContentLength > MaxResponseBytes)
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            await response.Content.LoadIntoBufferAsync(MaxResponseBytes, deadline.Token);
            byte[] bytes = await response.Content.ReadAsByteArrayAsync(deadline.Token);
            if (bytes.Length == 0)
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            var envelope = JsonSerializer.Deserialize<OpenAIResponse>(bytes, JsonOptions)
                ?? throw new LlmException(LlmFailure.InvalidResponse);
            deadline.Token.ThrowIfCancellationRequested();
            if (diagnosticsEnabled)
            {
                LlmDiagnostics.LogTokenUsage(logger, "OpenAI", settings.Model, envelope.Usage);
            }

            if (diagnosticsEnabled && envelope.Status == "incomplete")
            {
                string reason = envelope.IncompleteDetails?.Reason switch
                {
                    "max_output_tokens" => "max_output_tokens",
                    "content_filter" => "content_filter",
                    _ => "unknown",
                };
                logger?.LogWarning("OpenAI output incomplete: {Reason}", reason);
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

    private static JsonElement ReadResult(OpenAIResponse response)
    {
        if (response.IncompleteDetails?.Reason == "content_filter")
        {
            throw new LlmException(LlmFailure.Refused);
        }

        if (response.Status == "failed")
        {
            throw new LlmException(LlmFailure.Unavailable);
        }

        if (response.Status is "incomplete" or "in_progress" or "queued" or "cancelled")
        {
            throw new LlmException(LlmFailure.IncompleteResponse);
        }

        if (response.Status != "completed" ||
            response.Error.ValueKind is not (JsonValueKind.Null or JsonValueKind.Undefined) ||
            response.Output is not { Length: > 0 })
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        var text = new StringBuilder();
        foreach (var item in response.Output)
        {
            if (item is null)
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            if (item.Type == "reasoning")
            {
                continue;
            }

            if (item.Type != "message" || item.Role != "assistant")
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            if (item.Status != "completed")
            {
                throw new LlmException(LlmFailure.IncompleteResponse);
            }

            if (item.Content is not { Length: > 0 })
            {
                throw new LlmException(LlmFailure.InvalidResponse);
            }

            foreach (var part in item.Content)
            {
                if (part?.Type == "refusal")
                {
                    throw new LlmException(LlmFailure.Refused);
                }

                if (part?.Type != "output_text" || part.Text is null)
                {
                    throw new LlmException(LlmFailure.InvalidResponse);
                }

                text.Append(part.Text);
            }
        }

        if (string.IsNullOrWhiteSpace(text.ToString()))
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        using var json = JsonDocument.Parse(text.ToString());
        if (json.RootElement.ValueKind != JsonValueKind.Object)
        {
            throw new LlmException(LlmFailure.InvalidResponse);
        }

        return json.RootElement.Clone();
    }
}
