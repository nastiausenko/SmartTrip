namespace SmartTrip.Api.Features.PlaceEnrichment;

// Observability only: these methods never participate in candidate selection.
public static class GeographicMatchDiagnostics
{
    public static void Input(ILogger? logger, ResolveRequest request, string stage)
    {
        logger?.LogInformation(
            "Geo input stage={Stage} name={Name} kind={Kind} language={Language} identificationLanguage={IdentificationLanguage} latitude={Latitude} longitude={Longitude} country={Country} adminQid={AdminQid} adminName={AdminName} typeHint={TypeHint} entityId={EntityId} knownQid={KnownQid}",
            stage, request.Name, request.Kind, request.Language, request.IdentificationLanguage,
            request.Coordinate?.Latitude, request.Coordinate?.Longitude,
            request.CountryCode, request.AdminQid, request.AdminName, request.TypeHint, request.EntityId,
            request.KnownIdentity?.ExternalId);
    }

    public static double? Distance(ResolveRequest request, ResolveCoordinate? point)
    {
        return GeographicMatcher.DistanceMeters(request, point);
    }

    public static void Candidate(
        ILogger? logger,
        ResolveRequest request,
        GeographicEntitySnapshot entity,
        string stage,
        string? sourceRejection = null)
    {
        if (logger?.IsEnabled(LogLevel.Information) != true)
        {
            return;
        }

        var matchedName = entity.Names.Where(x =>
                GeographicMatcher.NameMatchesForDiagnostics(x.Value, request.Name, request.Kind == "place"))
            .OrderByDescending(x =>
                CatalogCacheKey.NormalizeName(x.Value) == CatalogCacheKey.NormalizeName(request.Name))
            .ThenByDescending(x => x.Preferred).FirstOrDefault();
        bool identityBypass = request.KnownIdentity?.ExternalId == entity.Qid ||
            (request.EntityId is not null && request.EntityId == entity.CatalogId);
        string countryCheck = request.CountryCode is null ? "not_requested" :
            entity.CountryCode is null ? "unknown" :
            entity.CountryCode == request.CountryCode ? "passed" : "conflict";
        logger.LogInformation(
            "Geo candidate stage={Stage} provider={Provider} qid={Qid} nameMatch={NameMatch} matchedName={MatchedName} matchedNameLanguage={NameLanguage} matchedNameKind={NameKind} identityBypass={IdentityBypass} candidateKind={Kind} kindMatch={KindMatch} candidateLatitude={Latitude} candidateLongitude={Longitude} distanceMeters={DistanceMeters} radiusMeters={RadiusMeters} withinArea={WithinArea} requestedCountry={RequestedCountry} candidateCountry={Country} countryQids={CountryQids} countryCheck={CountryCheck} rejection={Rejection} nameRank={NameRank}",
            stage, entity.Provider, entity.Qid, matchedName is not null, matchedName?.Value, matchedName?.Language,
            matchedName is null ? "none" : matchedName.Preferred ? "label" : "alias", identityBypass,
            entity.CatalogKind,
            entity.CatalogKind == (request.Kind == "city" ? GeoEntityKind.City : GeoEntityKind.Place),
            entity.Coordinate?.Latitude, entity.Coordinate?.Longitude,
            Distance(request, entity.Coordinate), request.Kind == "city" ? 10000 : 200,
            GeographicMatcher.WithinCandidateArea(request, entity),
            request.CountryCode, entity.CountryCode, string.Join(',', entity.CountryQids), countryCheck,
            sourceRejection ?? GeographicMatcher.RejectionReason(request, entity) ?? "none",
            GeographicMatcher.NameRank(request, entity));
    }

    public static void Match(
        ILogger? logger,
        ResolveRequest request,
        IEnumerable<GeographicEntitySnapshot> input,
        (string Status, GeographicEntitySnapshot[] Candidates) result,
        bool truncated,
        string stage,
        string incompleteReason)
    {
        if (logger?.IsEnabled(LogLevel.Information) != true)
        {
            return;
        }

        GeographicEntitySnapshot[] raw = input.ToArray();
        GeographicEntitySnapshot[] unique = raw.GroupBy(x => x.Qid).Select(group =>
            GeographicMatcher.RankPlaces(request, group).FirstOrDefault() ?? group.First()).ToArray();
        foreach (var entity in unique)
        {
            Candidate(logger, request, entity, stage);
        }

        GeographicEntitySnapshot[] passing = GeographicMatcher.RankPlaces(request, raw).ToArray();
        List<string> reasons = new();
        if (truncated)
        {
            reasons.Add(incompleteReason);
        }

        if (passing.Length > 1)
        {
            reasons.Add("multiple_valid_unique_qids");
        }

        if (request.Coordinate is null)
        {
            reasons.Add("missing_request_coordinates");
        }

        logger.LogInformation(
            "Geo decision stage={Stage} status={Status} rawCount={RawCount} uniqueQidCount={UniqueCount} duplicateCount={DuplicateCount} duplicateQids={DuplicateQids} passingCount={PassingCount} passingQids={PassingQids} truncated={Truncated} ambiguousReason={AmbiguousReason} dedupPolicy={DedupPolicy} selectedQid={SelectedQid} selectionPolicy={SelectionPolicy}",
            stage, result.Status, raw.Length, unique.Length, raw.Length - unique.Length,
            string.Join(',', raw.GroupBy(x => x.Qid).Where(x => x.Count() > 1).Select(x => x.Key)),
            passing.Length, string.Join(',', passing.Select(x => x.Qid)), truncated,
            result.Status == "ambiguous" ? string.Join('|', reasons) : "none", "best_valid_record_per_qid",
            result.Status == "resolved" ? result.Candidates.FirstOrDefault()?.Qid : null,
            "name_then_distance_then_qid");
    }
}
