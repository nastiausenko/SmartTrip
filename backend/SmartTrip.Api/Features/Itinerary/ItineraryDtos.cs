#region

using System.Text.Json.Serialization;

#endregion

namespace SmartTrip.Api.Features.Itinerary;

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryRequest(int SchemaVersion,
    string? Language,
    string? Scope,
    string? SelectedDate,
    ItineraryDestination? Destination,
    ItineraryOptions? Options,
    ItineraryPlace?[]? Places,
    ExistingDay?[]? ExistingDays,
    AccommodationContext? Accommodation,
    ItineraryWeather?[]? Weather,
    string? PlaceSelection = null
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryDestination(string? Ref,
    string? Name,
    string? Country,
    string? ArrivalDate,
    string? DepartureDate,
    string? TimeZoneID
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryOptions([property: JsonRequired] bool WeatherConditions,
    [property: JsonRequired] bool AccommodationLocation,
    [property: JsonRequired] bool PlacePriorities,
    [property: JsonRequired] bool MinimizeTravelTime,
    [property: JsonRequired] bool KeepExistingActivities
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record Coordinate([property: JsonRequired] double Latitude, [property: JsonRequired] double Longitude);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryPlace(string? Ref,
    string? Name,
    Coordinate? Coordinate,
    string? Category,
    string? Priority,
    bool IsRecommendation = false
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ExistingDay(string? Date, ExistingActivity?[]? Activities);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ExistingActivity(string? Ref,
    string? PlaceRef,
    string? Title,
    [property: JsonRequired] int Order,
    int? StartMinute,
    int? DurationMinutes
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record AccommodationContext(Coordinate? Coordinate);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryWeather(string? Date,
    string? Source,
    [property: JsonRequired] bool IsComplete,
    double? MinTemperatureCelsius,
    double? MaxTemperatureCelsius,
    int? ConditionCode,
    double? PrecipitationProbabilityPercent,
    double? HistoricalRainFrequency
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class ItineraryResponse
{
    public required ProposedDay?[] Days { get; init; }
    public required string?[] OmittedActivityRefs { get; init; }
    public required ItineraryWarning?[] Warnings { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class ProposedDay
{
    public required string Date { get; init; }
    public required ProposedActivity?[] Activities { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class ProposedActivity
{
    public required string? ActivityRef { get; init; }
    public required string? PlaceRef { get; init; }
    public required int Order { get; init; }
    public required int? RecommendedStartMinute { get; init; }
    public required int? RecommendedDurationMinutes { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryWarning([property: JsonRequired] string? Code,
    [property: JsonRequired] string? Date,
    [property: JsonRequired] string? ActivityRef
);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class ItineraryRecommendationsResponse
{
    public required ItineraryRecommendation?[] Places { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ItineraryRecommendation([property: JsonRequired] string Name,
    [property: JsonRequired] string Category,
    string? InternationalName = null,
    string? LocalName = null,
    string[]? Aliases = null
);
