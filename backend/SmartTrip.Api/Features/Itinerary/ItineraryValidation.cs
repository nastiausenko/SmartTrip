#region

using System.Globalization;
using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using SmartTrip.Api.Integrations.LLM;

#endregion

namespace SmartTrip.Api.Features.Itinerary;

internal static class ItineraryValidation
{
    internal static bool Date(string? value, out DateOnly date)
    {
        return DateOnly.TryParseExact(value, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out date);
    }

    private static bool Text(string? value, int max)
    {
        return !string.IsNullOrWhiteSpace(value) && value.Length <= max && !value.Any(char.IsControl);
    }

    private static bool Ref(string? value)
    {
        return value is { Length: >= 1 and <= 32 } && Regex.IsMatch(value, "\\A[a-zA-Z0-9][a-zA-Z0-9_-]*\\z");
    }

    private static bool Point(Coordinate? value)
    {
        return value is null || double.IsFinite(value.Latitude) && double.IsFinite(value.Longitude) &&
            value.Latitude is >= -90 and <= 90 && value.Longitude is >= -180 and <= 180;
    }

    private static bool Time(int? start, int? duration)
    {
        return !(start is < 0 or > 1439 || duration is < 1 or > 1440) &&
            (start is null || duration is null || start + duration <= 1440);
    }

    internal static Dictionary<string, string[]> Validate(ItineraryRequest r)
    {
        Dictionary<string, string[]> errors = new();

        void Error(string key)
        {
            errors[key] = ["Invalid or inconsistent itinerary context."];
        }

        if (r.PlaceSelection is not (null or "myPlaces" or "recommendedPlaces" or "combined"))
        {
            Error("placeSelection");
        }

        if (r.SchemaVersion != 1)
        {
            Error("schemaVersion");
        }

        if (r.Language is not { Length: >= 2 and <= 35 } ||
            !Regex.IsMatch(r.Language, "\\A[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*\\z"))
        {
            Error("language");
        }

        if (r.Scope is not ("selectedDay" or "entireStay"))
        {
            Error("scope");
        }

        if (r.Options is null)
        {
            Error("options");
        }

        var d = r.Destination;
        if (d is null)
        {
            Error("destination");
            return errors;
        }

        if (!Ref(d.Ref) || !Text(d.Name, 100) || (d.Country is not null && !Text(d.Country, 100)))
        {
            Error("destination");
        }

        if (!Date(d.ArrivalDate, out var start) || !Date(d.DepartureDate, out var end) || end < start ||
            end.DayNumber - start.DayNumber >= 31)
        {
            Error("destination.dates");
            return errors;
        }

        if (d.TimeZoneID is not { Length: >= 1 and <= 100 })
        {
            Error("destination.timeZoneID");
        }
        else
        {
            try
            {
                _ = TimeZoneInfo.FindSystemTimeZoneById(d.TimeZoneID);
            }
            catch (TimeZoneNotFoundException)
            {
                Error("destination.timeZoneID");
            }
            catch (InvalidTimeZoneException)
            {
                Error("destination.timeZoneID");
            }
        }

        bool InStay(string? date)
        {
            return Date(date, out var day) && day >= start && day <= end;
        }

        if (r.Scope == "selectedDay" ? !InStay(r.SelectedDate) : r.SelectedDate is not null)
        {
            Error("selectedDate");
        }

        if (r.Places is null || r.Places.Length > 100)
        {
            Error("places");
        }

        HashSet<string> refs = new(StringComparer.Ordinal);
        foreach (var place in r.Places ?? [])
        {
            if (place is null)
            {
                Error("places");
                continue;
            }

            if (!Ref(place.Ref) || !refs.Add(place.Ref!))
            {
                Error("places.ref");
            }

            if (r.PlaceSelection == "myPlaces" && place.IsRecommendation)
            {
                Error("places.source");
            }

            if (!Text(place.Name, 100) || !Point(place.Coordinate))
            {
                Error("places.details");
            }

            if (place.Category is not null && !new[]
                {
                    "landmark",
                    "museum",
                    "nature",
                    "food",
                    "cafe",
                    "shopping",
                    "entertainment",
                    "nightlife",
                    "viewpoint",
                    "other",
                }.Contains(place.Category))
            {
                Error("places.category");
            }

            if (place.Priority is not null && place.Priority is not ("mustVisit" or "wantToVisit" or "optional"))
            {
                Error("places.priority");
            }
        }

        if (r.ExistingDays is null || r.ExistingDays.Length > 181)
        {
            Error("existingDays");
        }

        HashSet<string> days = new();
        HashSet<string> activities = new();
        int count = 0;
        foreach (var day in r.ExistingDays ?? [])
        {
            if (day is null || !Date(day.Date, out _) || !days.Add(day.Date!) || day.Activities is null)
            {
                Error("existingDays");
                continue;
            }

            for (int i = 0; i < day.Activities.Length; i++)
            {
                count++;
                var activity = day.Activities[i];
                if (activity is null)
                {
                    Error("activities");
                    continue;
                }

                if (!Ref(activity.Ref) || !activities.Add(activity.Ref!) ||
                    (activity.PlaceRef is not null && !refs.Contains(activity.PlaceRef)))
                {
                    Error("activities.refs");
                }

                if (!Text(activity.Title, 100) || activity.Order != i ||
                    !Time(activity.StartMinute, activity.DurationMinutes))
                {
                    Error("activities.details");
                }
            }
        }

        if (count > 150)
        {
            Error("activities");
        }

        if (r.Accommodation is not null && (r.Accommodation.Coordinate is null || !Point(r.Accommodation.Coordinate)))
        {
            Error("accommodation");
        }

        if (r.Weather is { Length: > 31 })
        {
            Error("weather");
        }

        HashSet<string> weatherDays = new();
        foreach (var weather in r.Weather ?? [])
        {
            if (weather is null)
            {
                Error("weather");
                continue;
            }

            if (!InStay(weather.Date) || !weatherDays.Add(weather.Date!) ||
                weather.Source is not ("forecast" or "historical" or "historicalEstimate"))
            {
                Error("weather.dateOrSource");
            }

            if ((weather.Source != "forecast" && weather.PrecipitationProbabilityPercent is not null) ||
                (weather.Source == "forecast" && weather.HistoricalRainFrequency is not null))
            {
                Error("weather.sourceMetrics");
            }

            foreach ((double? value, double min, double max) in new[]
                {
                    (weather.MinTemperatureCelsius, -100d, 70d),
                    (weather.MaxTemperatureCelsius, -100d, 70d),
                    (weather.PrecipitationProbabilityPercent, 0d, 100d),
                    (weather.HistoricalRainFrequency, 0d, 1d),
                })
            {
                if (value is { } v && (!double.IsFinite(v) || v < min || v > max))
                {
                    Error("weather.metrics");
                }
            }

            if (weather.MinTemperatureCelsius > weather.MaxTemperatureCelsius || weather.ConditionCode is < 0 or > 99)
            {
                Error("weather.metrics");
            }
        }

        return errors;
    }

    internal static HashSet<string> TargetDates(ItineraryRequest r)
    {
        if (r.Scope == "selectedDay")
        {
            return [r.SelectedDate!];
        }

        Date(r.Destination!.ArrivalDate, out var start);
        Date(r.Destination.DepartureDate, out var end);
        return Enumerable.Range(0, end.DayNumber - start.DayNumber + 1)
            .Select(i => start.AddDays(i).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)).ToHashSet();
    }

    internal static void Validate(ItineraryResponse response, ItineraryRequest r)
    {
        static void Check(bool condition, [CallerArgumentExpression(nameof(condition))] string? rule = null)
        {
            if (!condition)
            {
                var exception = new LlmException(LlmFailure.InvalidResponse);
                exception.Data["ValidationRule"] = rule;
                throw exception;
            }
        }

        HashSet<string> dates = TargetDates(r);
        HashSet<string> places = r.Places!.Select(p => p!.Ref!).ToHashSet(StringComparer.Ordinal);
        Dictionary<string, ExistingActivity> all = r.ExistingDays!.SelectMany(d => d!.Activities!).Select(a => a!)
            .ToDictionary(a => a.Ref!, StringComparer.Ordinal);
        Dictionary<string, ExistingActivity> active = r.ExistingDays!.Where(d => dates.Contains(d!.Date!))
            .SelectMany(d => d!.Activities!).Select(a => a!).ToDictionary(a => a.Ref!, StringComparer.Ordinal);
        HashSet<string> seenActivities = new();
        HashSet<string> newPlaces = new();
        HashSet<string> seenDates = new();
        HashSet<string> reserved = all.Values.Where(a => a.PlaceRef != null).Select(a => a.PlaceRef!).ToHashSet();
        Check(response.Days is not null && response.Days.Length == dates.Count);
        int count = 0;
        foreach (var day in response.Days!)
        {
            Check(day is not null && dates.Contains(day.Date) && seenDates.Add(day.Date) && day.Activities is not null);
            int? previousStart = null;
            int latestKnownEnd = 0;
            for (int i = 0; i < day!.Activities!.Length; i++)
            {
                Check(++count <= 250);
                var a = day.Activities[i];
                Check(a is not null && a.Order == i && Time(a.RecommendedStartMinute, a.RecommendedDurationMinutes));
                if (a!.ActivityRef is { } reference)
                {
                    Check(active.TryGetValue(reference, out var original) && seenActivities.Add(reference));
                    Check(a.PlaceRef == original!.PlaceRef);
                    if (r.Options!.KeepExistingActivities)
                    {
                        Check(original.StartMinute is null || original.StartMinute == a.RecommendedStartMinute);
                        Check(original.DurationMinutes is null ||
                            original.DurationMinutes == a.RecommendedDurationMinutes);
                    }
                }
                else
                {
                    Check(a.PlaceRef is not null && places.Contains(a.PlaceRef) && !reserved.Contains(a.PlaceRef) &&
                        newPlaces.Add(a.PlaceRef));
                }

                if (a.ActivityRef == null && r.PlaceSelection == "recommendedPlaces")
                {
                    Check(r.Places!.Any(p => p!.Ref == a.PlaceRef && p.IsRecommendation));
                }

                if (a.RecommendedStartMinute is { } start)
                {
                    Check((previousStart is null || start >= previousStart) && start >= latestKnownEnd);
                    previousStart = start;
                    if (a.RecommendedDurationMinutes is { } duration)
                    {
                        latestKnownEnd = start + duration;
                    }

                    var zone = TimeZoneInfo.FindSystemTimeZoneById(r.Destination!.TimeZoneID!);
                    Date(day.Date, out var localDay);
                    Check(!zone.IsInvalidTime(localDay.ToDateTime(TimeOnly.MinValue).AddMinutes(start)) &&
                        !zone.IsAmbiguousTime(localDay.ToDateTime(TimeOnly.MinValue).AddMinutes(start)));
                }
            }
        }

        if (r.PlaceSelection != null)
        {
            foreach (var day in response.Days!)
            {
                ExistingActivity?[] original =
                    r.ExistingDays!.FirstOrDefault(d => d!.Date == day!.Date)?.Activities ?? [];

                int Cost(IEnumerable<int?> durations)
                {
                    int?[] values = durations.ToArray();
                    return 120 + values.Sum(d => d ?? 90) + Math.Max(0, values.Length - 1) * 30;
                }

                // Planning reserves, not asserted real travel times: meals/rest plus transfer buffers.
                int baseline = Cost(original.Select(a => a!.DurationMinutes));
                int proposed = Cost(day!.Activities!.Select(a => a!.RecommendedDurationMinutes));
                Check(proposed <= Math.Max(600, r.Options!.KeepExistingActivities ? baseline : 0));
            }
        }

        Check(response.OmittedActivityRefs is not null && response.OmittedActivityRefs.Length <= active.Count);
        HashSet<string> omitted = new();
        foreach (string? reference in response.OmittedActivityRefs!)
        {
            Check(reference != null && active.ContainsKey(reference) && omitted.Add(reference) &&
                !seenActivities.Contains(reference));
        }

        Check(seenActivities.Count + omitted.Count == active.Count);
        Check(!r.Options!.KeepExistingActivities || omitted.Count == 0);
        Check(response.Warnings is not null && response.Warnings.Length <= 50);
        foreach (var warning in response.Warnings!)
        {
            Check(warning is not null && new[]
                {
                    "partialWeather",
                    "unknownOpeningHours",
                    "travelTimeUnverified",
                    "outsideStayActivities",
                    "limitedCapacity",
                }.Contains(warning.Code) && (warning.Date is null || dates.Contains(warning.Date)) &&
                (warning.ActivityRef is null || active.ContainsKey(warning.ActivityRef)));
        }
    }
}
