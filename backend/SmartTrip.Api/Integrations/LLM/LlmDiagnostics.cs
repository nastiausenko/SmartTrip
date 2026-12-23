#region

using System.Text.Json;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

internal static class LlmDiagnostics
{
    internal static void LogTokenUsage(ILogger? logger, string provider, string model, JsonElement usage)
    {
        static long? Count(JsonElement parent, string name)
        {
            return parent.ValueKind == JsonValueKind.Object && parent.TryGetProperty(name, out var value) &&
                   value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out long count) && count >= 0
                ? count
                : null;
        }

        static JsonElement Details(JsonElement parent, string name)
        {
            return parent.ValueKind == JsonValueKind.Object && parent.TryGetProperty(name, out var value)
                ? value
                : default;
        }

        bool gemini = provider == "Gemini";
        long? input = Count(usage, gemini ? "promptTokenCount" : "input_tokens");
        long? output = Count(usage, gemini ? "candidatesTokenCount" : "output_tokens");
        long? total = Count(usage, gemini ? "totalTokenCount" : "total_tokens");
        long? reasoning = gemini
            ? Count(usage, "thoughtsTokenCount")
            : Count(Details(usage, "output_tokens_details"), "reasoning_tokens");
        long? cached = gemini
            ? Count(usage, "cachedContentTokenCount")
            : Count(Details(usage, "input_tokens_details"), "cached_tokens");

        // Preserve provider counters: OpenAI output already includes reasoning; Gemini reports it separately.
        // Missing or malformed telemetry is unknown, never an estimate or a generation failure.
        logger?.LogInformation(
            "LLM tokens provider={Provider} model={Model} input={InputTokens} output={OutputTokens} total={TotalTokens} reasoning={ReasoningTokens} cachedInput={CachedInputTokens}",
            provider, model, input, output, total, reasoning, cached);
    }

    private static readonly HashSet<string> StatusCodes = new(StringComparer.Ordinal)
    {
        "INVALID_ARGUMENT",
        "UNAUTHENTICATED",
        "PERMISSION_DENIED",
        "NOT_FOUND",
        "RESOURCE_EXHAUSTED",
        "UNAVAILABLE",
        "INTERNAL",
        "DEADLINE_EXCEEDED",
        "FAILED_PRECONDITION",
        "OUT_OF_RANGE",
        "UNKNOWN",
    };

    private static readonly string[] SchemaFields =
    [
        "responseJsonSchema",
        "responseSchema",
        "candidateCount",
        "additionalProperties",
        "uniqueItems",
        "minLength",
        "maxLength",
        "minItems",
        "maxItems",
        "minimum",
        "maximum",
        "type",
    ];

    internal static async Task<(string Code, string Message)> ReadAsync(
        HttpContent content,
        CancellationToken cancellationToken,
        string provider = "Gemini")
    {
        // Read only a bounded error envelope. Never log arbitrary message text: providers can echo input.
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromMilliseconds(250));
        try
        {
            const int maxBytes = 16 * 1024;
            if (content.Headers.ContentLength > maxBytes)
            {
                return Unrecognized();
            }

            using var stream = await content.ReadAsStreamAsync(deadline.Token);
            using var buffer = new MemoryStream();
            byte[] chunk = new byte[2048];
            while (buffer.Length < maxBytes)
            {
                int remaining = Math.Min(chunk.Length, maxBytes - (int)buffer.Length);
                int count = await stream.ReadAsync(chunk.AsMemory(0, remaining), deadline.Token);
                if (count == 0)
                {
                    break;
                }

                buffer.Write(chunk, 0, count);
            }

            if (buffer.Length == maxBytes)
            {
                return Unrecognized();
            }

            using var body = JsonDocument.Parse(buffer.ToArray(), new JsonDocumentOptions
            {
                MaxDepth = 16,
            });
            if (body.RootElement.ValueKind != JsonValueKind.Object ||
                !body.RootElement.TryGetProperty("error", out var error) || error.ValueKind != JsonValueKind.Object)
            {
                return Unrecognized();
            }

            if (provider == "OpenAI")
            {
                string? rawCode = StringProperty(error, "code") ?? StringProperty(error, "type");
                string openAICode = rawCode is not null && OpenAICodes.Contains(rawCode) ? rawCode : "UNRECOGNIZED";
                return (openAICode, OpenAIMessage(openAICode));
            }

            string? status = StringProperty(error, "status");
            string code = status is not null && StatusCodes.Contains(status) ? status : "UNRECOGNIZED";
            return (code, SanitizeMessage(StringProperty(error, "message"), code));
        }
        catch (Exception error) when (error is JsonException or IOException or HttpRequestException
            or OperationCanceledException)
        {
            // Diagnostic failure must not change the HTTP failure already received from Gemini.
            return Unrecognized();
        }
    }

    private static readonly HashSet<string> OpenAICodes = new(StringComparer.Ordinal)
    {
        "invalid_api_key",
        "invalid_json_schema",
        "invalid_request_error",
        "unsupported_parameter",
        "model_not_found",
        "insufficient_quota",
        "rate_limit_exceeded",
        "server_error",
        "context_length_exceeded",
    };

    private static string OpenAIMessage(string code)
    {
        return code switch
        {
            "invalid_api_key" => "Provider rejected API credentials.",
            "invalid_json_schema" => "Provider rejected the response schema.",
            "model_not_found" => "Configured model is unavailable.",
            "insufficient_quota" or "rate_limit_exceeded" => "Provider quota or resource capacity is exhausted.",
            "server_error" => "Provider is temporarily unavailable.",
            "context_length_exceeded" => "Request exceeds provider context limits.",
            "unsupported_parameter" or "invalid_request_error" => "Provider rejected request parameters.",
            _ => "Provider rejected the request.",
        };
    }

    private static string? StringProperty(JsonElement element, string name)
    {
        return element.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : null;
    }

    private static (string, string) Unrecognized()
    {
        return ("UNRECOGNIZED", "Provider error details are unavailable.");
    }

    private static string SanitizeMessage(string? message, string code)
    {
        bool Contains(string text)
        {
            return message?.Contains(text, StringComparison.OrdinalIgnoreCase) == true;
        }

        if (Contains("schema") && (Contains("complex") || Contains("too many states") || Contains("state limit")))
        {
            return "Response schema exceeds provider complexity limits.";
        }

        if (Contains("Unknown name") || Contains("Unknown field") || Contains("not supported"))
        {
            foreach (string field in SchemaFields)
            {
                if (Contains('"' + field + '"') || Contains('\'' + field + '\''))
                {
                    return "Unsupported request field: " + field + ".";
                }
            }
        }

        if (Contains("API key") || code == "UNAUTHENTICATED")
        {
            return "Provider rejected API credentials.";
        }

        if (Contains("schema"))
        {
            return "Provider rejected the response schema.";
        }

        if (Contains("high demand") || Contains("overloaded"))
        {
            return "Provider is temporarily overloaded.";
        }

        if (Contains("model") && (Contains("not found") || Contains("not supported")))
        {
            return "Configured model or API method is unavailable.";
        }

        return code switch
        {
            "INVALID_ARGUMENT" => "Provider rejected request parameters.",
            "PERMISSION_DENIED" => "Provider denied access to this operation.",
            "RESOURCE_EXHAUSTED" => "Provider quota or resource capacity is exhausted.",
            "UNAVAILABLE" => "Provider is temporarily unavailable.",
            "DEADLINE_EXCEEDED" => "Provider deadline was exceeded.",
            "NOT_FOUND" => "Configured provider resource was not found.",
            _ => "Provider rejected the request.",
        };
    }
}
