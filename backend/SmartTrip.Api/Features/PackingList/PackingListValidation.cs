#region

using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using SmartTrip.Api.Integrations.LLM;

#endregion

namespace SmartTrip.Api.Features.PackingList;

internal static class PackingListValidation
{
    internal static Dictionary<string, string[]> Validate(PackingListRequest request)
    {
        Dictionary<string, string[]> errors = new();

        void Add(string field, string message)
        {
            errors[field] = [message];
        }

        if (request.Language is not { Length: >= 2 and <= 35 } language ||
            !Regex.IsMatch(language, @"\A[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*\z"))
        {
            Add("language", "Use a language tag such as uk or en-US (maximum 35 characters).");
        }

        if (request.DurationDays is <= 0 or > PackingListContract.MaxDays)
        {
            Add("durationDays", "Duration must be between 1 and 366 days.");
        }

        PackingDestination?[] destinations = request.Destinations ?? [];
        if (destinations.Length == 0 && request.DurationDays is null)
        {
            Add("destinations", "Provide at least one destination or a known durationDays.");
        }

        if (destinations.Length > PackingListContract.MaxDestinations)
        {
            Add("destinations", "At most 20 destinations are allowed.");
        }

        if (request.Scope is not (null or "trip" or "destination"))
        {
            Add("scope", "Use trip or destination.");
        }
        if (request.Scope == "destination" && destinations.Length != 1)
        {
            Add("destinations", "Destination scope requires exactly one destination.");
        }

        HashSet<string> refs = new(StringComparer.Ordinal);
        DateOnly? firstKnown = null;
        DateOnly? lastKnown = null;
        for (int i = 0; i < destinations.Length; i++)
        {
            string field = $"destinations[{i}]";
            if (destinations[i] is not { } destination)
            {
                Add(field, "Destination must be an object.");
                continue;
            }

            if (destination.Ref is not { Length: >= 1 and <= 32 } reference ||
                !Regex.IsMatch(reference, @"\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z") || !refs.Add(reference))
            {
                Add(field + ".ref",
                    "Use a unique temporary ref of 1 to 32 ASCII letters, digits, underscores or hyphens.");
            }

            if (!ValidText(destination.City, 100))
            {
                Add(field + ".city", "City is required (maximum 100 characters).");
            }

            if (!ValidText(destination.Country, 100))
            {
                Add(field + ".country", "Country is required (maximum 100 characters).");
            }

            var planned = destination.PlannedActivities ?? [];
            if (planned.Length > 60 || planned.Any(value => !ValidText(value, 100)))
            {
                Add(field + ".plannedActivities", "Use at most 60 activity titles, each up to 100 characters.");
            }

            foreach ((string? value, string name) in new[]
                {
                    (destination.ArrivalDate, "arrivalDate"),
                    (destination.DepartureDate, "departureDate"),
                })
            {
                if (value is null)
                {
                    continue;
                }

                if (!DateOnly.TryParseExact(value, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None,
                    out var date))
                {
                    Add(field + "." + name, "Use a valid calendar date YYYY-MM-DD.");
                    continue;
                }

                if (lastKnown is { } previous && date < previous)
                {
                    Add(field + "." + name, "Known dates must follow the supplied route order.");
                }

                firstKnown ??= date;
                lastKnown = date;
            }
        }

        if (request.DurationDays is { } duration && firstKnown is { } first && lastKnown is { } last &&
            last.DayNumber - first.DayNumber + 1 > duration)
        {
            Add("durationDays", "Duration cannot be shorter than the known route date span.");
        }

        if (firstKnown is { } start && lastKnown is { } end &&
            end.DayNumber - start.DayNumber + 1 > PackingListContract.MaxDays)
        {
            Add("destinations", "The known route date span cannot exceed 366 days.");
        }

        var existingItems = request.ExistingItems ?? [];
        if (existingItems.Length > 300)
        {
            Add("existingItems", "At most 300 existing packing items are allowed.");
        }
        for (int i = 0; i < existingItems.Length; i++)
        {
            var item = existingItems[i];
            if (item is null || !ValidText(item.Name, 100) || !ValidText(item.Category, 100) || item.Quantity is <= 0 ||
                item.DestinationRefs is null || item.DestinationRefs.Length > refs.Count ||
                item.DestinationRefs.Any(reference => reference is null || !refs.Contains(reference)) ||
                item.DestinationRefs.Distinct(StringComparer.Ordinal).Count() != item.DestinationRefs.Length)
            {
                Add($"existingItems[{i}]", "Invalid existing packing item or destination refs.");
            }
        }

        string?[] activities = request.Activities ?? [];
        if (activities.Length > PackingListContract.Activities.Length ||
            activities.Any(activity =>
                activity is null || !PackingListContract.Activities.Contains(activity, StringComparer.Ordinal)) ||
            activities.Distinct(StringComparer.Ordinal).Count() != activities.Length)
        {
            Add("activities", "Use unique activities from the supported activity list.");
        }

        PackingWeather?[] weather = request.Weather ?? [];
        if (weather.Length > PackingListContract.MaxDestinations * 3)
        {
            Add("weather", "At most 60 weather summaries are allowed.");
        }

        HashSet<(string?, string?)> groups = new();
        for (int i = 0; i < weather.Length; i++)
        {
            string field = $"weather[{i}]";
            if (weather[i] is not { } summary)
            {
                Add(field, "Weather summary must be an object.");
                continue;
            }

            if (summary.DestinationRef is null || !refs.Contains(summary.DestinationRef))
            {
                Add(field + ".destinationRef", "Weather must reference a supplied destination.");
            }

            if (summary.Source is not ("forecast" or "historical" or "historicalEstimate"))
            {
                Add(field + ".source", "Use forecast, historical or historicalEstimate.");
            }

            if (!groups.Add((summary.DestinationRef, summary.Source)))
            {
                Add(field, "Aggregate weather into one summary per destination and source.");
            }

            if (summary.TotalDays is < 1 or > PackingListContract.MaxDays || summary.CoveredDays < 1 ||
                summary.CoveredDays > summary.TotalDays)
            {
                Add(field + ".coveredDays", "Coverage must satisfy 1 <= coveredDays <= totalDays <= 366.");
            }

            if (summary.Source != "forecast" && summary.PrecipitationProbabilityPercent is not null)
            {
                Add(field + ".precipitationProbabilityPercent",
                    "Precipitation probability is only valid for forecast data.");
            }

            if (summary.Source == "forecast" && summary.HistoricalRainFrequency is not null)
            {
                Add(field + ".historicalRainFrequency", "Historical rain frequency is not forecast probability.");
            }

            foreach ((double? value, string name, double min, double max) in new[]
                {
                    (summary.MinTemperatureCelsius, "minTemperatureCelsius", -100d, 70d),
                    (summary.MaxTemperatureCelsius, "maxTemperatureCelsius", -100d, 70d),
                    (summary.PrecipitationMillimeters, "precipitationMillimeters", 0d, 10000d),
                    (summary.PrecipitationProbabilityPercent, "precipitationProbabilityPercent", 0d, 100d),
                    (summary.HistoricalRainFrequency, "historicalRainFrequency", 0d, 1d),
                    (summary.MaxWindSpeedKmh, "maxWindSpeedKmh", 0d, 500d),
                    (summary.MaxUvIndex, "maxUvIndex", 0d, 30d),
                })
            {
                if (value is { } number && (!double.IsFinite(number) || number < min || number > max))
                {
                    Add(field + "." + name, "Weather metric is outside the supported range.");
                }
            }

            if (summary.MinTemperatureCelsius > summary.MaxTemperatureCelsius)
            {
                Add(field, "Minimum temperature cannot exceed maximum temperature.");
            }

            if (summary.MinTemperatureCelsius is null && summary.MaxTemperatureCelsius is null &&
                summary.PrecipitationMillimeters is null && summary.PrecipitationProbabilityPercent is null &&
                summary.HistoricalRainFrequency is null && summary.MaxWindSpeedKmh is null &&
                summary.MaxUvIndex is null)
            {
                Add(field, "Provide at least one known weather metric, or omit this summary.");
            }
        }

        return errors;
    }

    internal static void Validate(PackingListResponse response, PackingListRequest request, ILogger? diagnostics = null)
    {
        if (response.Items is null || response.Items.Length > PackingListContract.MaxItems ||
            (response.Items.Length == 0 && request.ExistingItems is null))
        {
            Invalid("item_count", diagnostics);
        }

        HashSet<string> refs = (request.Destinations ?? []).Select(destination => destination!.Ref!)
            .ToHashSet(StringComparer.Ordinal);
        HashSet<string> names = new(StringComparer.Ordinal);
        foreach (var item in response.Items!)
        {
            if (item is null)
            {
                Invalid("null_item", diagnostics);
            }

            if (!ValidText(item.Name, PackingListContract.MaxNameLength))
            {
                Invalid("name", diagnostics);
            }

            if (!PackingListContract.Categories.Contains(item.Category, StringComparer.Ordinal))
            {
                Invalid("category", diagnostics);
            }

            if (item.Quantity is <= 0 or > PackingListContract.MaxQuantity)
            {
                Invalid("quantity", diagnostics);
            }

            if (item.Note is not null &&
                (item.Note.Length > PackingListContract.MaxNoteLength || item.Note.Any(char.IsControl)))
            {
                Invalid("note", diagnostics);
            }

            if (item.DestinationRefs is null || item.DestinationRefs.Length > refs.Count)
            {
                Invalid("destination_refs", diagnostics);
            }

            if (!names.Add(NormalizeName(item.Name)))
            {
                Invalid("duplicate_name", diagnostics);
            }

            HashSet<string> itemRefs = new(StringComparer.Ordinal);
            foreach (string? reference in item.DestinationRefs!)
            {
                if (reference is null || !refs.Contains(reference) || !itemRefs.Add(reference))
                {
                    Invalid("destination_refs", diagnostics);
                }
            }
        }
    }

    internal static string NormalizeName(string name) =>
        string.Concat(name.Normalize(NormalizationForm.FormKC).Where(char.IsLetterOrDigit)).ToUpperInvariant();

    private static bool ValidText(string? value, int maxLength)
    {
        return !string.IsNullOrWhiteSpace(value) && value.Length <= maxLength &&
            !value.Any(char.IsControl) && value.Any(char.IsLetterOrDigit);
    }

    [DoesNotReturn]
    private static void Invalid(string reason, ILogger? diagnostics)
    {
        diagnostics?.LogWarning("Packing list rejected at domain_validation: {Reason}", reason);
        throw new LlmException(LlmFailure.InvalidResponse);
    }
}
