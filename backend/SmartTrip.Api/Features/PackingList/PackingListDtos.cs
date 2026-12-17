#region

using System.Text.Json.Serialization;

#endregion

namespace SmartTrip.Api.Features.PackingList;

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class PackingListRequest
{
    public string? Language { get; init; }
    public string? Scope { get; init; }
    public PackingExistingItem?[]? ExistingItems { get; init; }
    public int? DurationDays { get; init; }
    public PackingDestination?[]? Destinations { get; init; }
    public PackingWeather?[]? Weather { get; init; }
    public string?[]? Activities { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class PackingDestination
{
    public string? Ref { get; init; }
    public string? City { get; init; }
    public string? Country { get; init; }
    public string? ArrivalDate { get; init; }
    public string? DepartureDate { get; init; }
    public string?[]? PlannedActivities { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class PackingExistingItem
{
    public required string Name { get; init; }
    public required string Category { get; init; }
    public int? Quantity { get; init; }
    public required bool IsCompleted { get; init; }
    public required string?[] DestinationRefs { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class PackingWeather
{
    public string? DestinationRef { get; init; }
    public string? Source { get; init; }
    public int CoveredDays { get; init; }
    public int TotalDays { get; init; }
    public double? MinTemperatureCelsius { get; init; }
    public double? MaxTemperatureCelsius { get; init; }
    public double? PrecipitationMillimeters { get; init; }
    public double? PrecipitationProbabilityPercent { get; init; }
    public double? HistoricalRainFrequency { get; init; }
    public double? MaxWindSpeedKmh { get; init; }
    public double? MaxUvIndex { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class PackingListResponse
{
    public required PackingListItem?[] Items { get; init; }
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed class PackingListItem
{
    public required string Name { get; init; }
    public required string Category { get; init; }
    public int? Quantity { get; init; }
    public string? Note { get; init; }
    public required string?[] DestinationRefs { get; init; }
}
