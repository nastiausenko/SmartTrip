#region

using System.Text.Json;
using System.Text.Json.Nodes;

#endregion

namespace SmartTrip.Api.Integrations.LLM;

internal static class OpenAIJsonSchema
{
    internal static JsonElement Adapt(JsonElement schema)
    {
        var root = JsonNode.Parse(schema.GetRawText()) as JsonObject;
        if (root?["type"]?.ToString() != "object" || root.ContainsKey("anyOf"))
        {
            throw new ArgumentException("OpenAI Structured Outputs requires an object root schema.", nameof(schema));
        }

        Visit(root);
        return JsonSerializer.SerializeToElement(root);
    }

    private static void Visit(JsonObject schema)
    {
        if (schema["type"]?.ToString() == "object" || schema["properties"] is JsonObject)
        {
            if (schema["additionalProperties"] is { } additional && additional.ToJsonString() != "false")
            {
                throw new ArgumentException("OpenAI Structured Outputs requires closed object schemas.");
            }

            schema["additionalProperties"] = false;
            var properties = schema["properties"] as JsonObject ?? new JsonObject();
            HashSet<string?> required = (schema["required"] as JsonArray)?.Select(value => value?.GetValue<string>())
                .ToHashSet(StringComparer.Ordinal) ?? [];
            foreach (KeyValuePair<string, JsonNode?> property in properties.ToArray())
            {
                if (property.Value is not JsonObject field)
                {
                    throw new ArgumentException("Invalid property schema.");
                }

                Visit(field);
                if (!required.Contains(property.Key))
                {
                    MakeNullable(field);
                }
            }

            schema["properties"] = properties.DeepClone();
            schema["required"] =
                new JsonArray(properties.Select(property => (JsonNode?)JsonValue.Create(property.Key)).ToArray());
        }

        if (schema["items"] is JsonObject item)
        {
            Visit(item);
        }

        if (schema["$defs"] is JsonObject definitions)
        {
            foreach (KeyValuePair<string, JsonNode?> definition in definitions)
            {
                if (definition.Value is JsonObject value)
                {
                    Visit(value);
                }
            }
        }

        if (schema["anyOf"] is JsonArray variants)
        {
            foreach (var variant in variants)
            {
                if (variant is JsonObject value)
                {
                    Visit(value);
                }
            }
        }
    }

    private static void MakeNullable(JsonObject schema)
    {
        if (schema["type"] is JsonArray types)
        {
            if (!types.Any(type => type?.ToString() == "null"))
            {
                types.Add("null");
            }
        }
        else if (schema["type"] is JsonValue type)
        {
            if (type.ToString() != "null")
            {
                schema["type"] = new JsonArray(type.GetValue<string>(), "null");
            }
        }
        else
        {
            var original = schema.DeepClone();
            schema.Clear();
            schema["anyOf"] = new JsonArray(original, new JsonObject
            {
                ["type"] = "null",
            });
        }
    }
}
