import SwiftUI

extension EnvironmentValues {
    @Entry var itineraryGenerationService: any ItineraryGenerationService?
}

struct ItineraryOptimizationSheet: View {
    let destination: DestinationPlan
    let selectedDate: String?
    let onApplied: () -> Void
    @State var model: ItineraryOptimizationViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.itineraryDirectionsService) private var directionsService
    @State private var routeModel = ItineraryPlanningModel()
    @State private var previewDate: String?
    @State private var confirmingApply = false
    private let formatting = ItineraryViewModel()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label(
                        model.proposal == nil ? L10n.text("Plan itinerary") : L10n.text("Preview plan"),
                        systemImage: "sparkles",
                    )
                    .font(.title2.bold())
                    .foregroundStyle(
                        LinearGradient(
                            colors: [TripStyle.blue, .purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing,
                        ),
                    )
                    GeographicName(query: .destinationName(destination)).foregroundStyle(TripStyle.secondary)
                    if let proposal = model.proposal {
                        preview(proposal)
                    } else {
                        options
                        if model.state == .loading {
                            VStack(spacing: 12) {
                                ProgressView(); Text(L10n.text("Preparing your itinerary…")); Button(
                                    L10n
                                        .text("Cancel generation"),
                                ) { model.cancel() }
                            }.frame(maxWidth: .infinity).padding(24)
                        }
                    }
                    if let message = model
                        .errorMessage
                    {
                        Label(message, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
                    }
                    if model.proposal != nil {
                        Button(L10n.text("Change options / discard preview")) { model.cancel(); previewDate = nil }
                    }
                }.padding(24)
            }.background(TripStyle.background.ignoresSafeArea()).foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.text("Cancel")) { model.cancel(); dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom) { bottomBar }
                .confirmationDialog(
                    L10n.text("Apply this plan?"),
                    isPresented: $confirmingApply,
                    titleVisibility: .visible,
                ) {
                    Button(L10n.text("Apply plan")) {
                        if model.apply() {
                            onApplied(); dismiss()
                        }
                    }
                    Button(L10n.text("Cancel"), role: .cancel) {}
                } message: {
                    Text(
                        L10n
                            .text(
                                "Only the selected scope will be updated. Review removals and time changes before applying.",
                            ),
                    )
                }
        }
        .interactiveDismissDisabled(model.state == .loading)
        .onDisappear { model.cancel() }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                model.checkFreshness()
            }
        }
        .onChange(of: model.proposal?.fingerprint) {
            previewDate = model.proposal?.days.first?.date
            routeModel.places = model.proposal?.input.places ?? []
            routeModel.accommodation = model.proposal?.input.accommodation
        }
        .task(id: routeModel.routePoints(
            day: previewDay,
            destination: model.proposal?.input.destination ?? destination,
        )) {
            await routeModel.calculate(
                points: routeModel
                    .routePoints(day: previewDay, destination: model.proposal?.input.destination ?? destination),
                service: directionsService,
            )
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("Scope")).font(.headline)
            TripSegmentedControl(
                options: [ItineraryGenerationScope.selectedDay, .entireStay],
                selection: $model.scope,
            ) {
                $0 == .selectedDay ? L10n.text("Selected day") : L10n.text("Entire stay")
            }
            if model.scope == .selectedDay {
                Text(selectedDate.map { WeatherDisplay.date($0, weekday: true) + ", " + WeatherDisplay.date(
                    $0,
                    weekday: false,
                ) } ?? L10n.text("Select a valid day first")).font(.subheadline).foregroundStyle(TripStyle.secondary)
            }
            Text(L10n.text("Place selection")).font(.headline)
            VStack(spacing: 10) {
                ForEach(ItineraryPlaceSelection.allCases) { mode in
                    Button { model.placeSelection = mode } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(placeTitle(mode)).font(.subheadline.weight(.semibold))
                                Text(placeDescription(mode)).font(.caption).foregroundStyle(TripStyle.secondary)
                            }
                            Spacer()
                            Image(systemName: model.placeSelection == mode ? "largecircle.fill.circle" : "circle")
                        }.padding(14).background(
                            model.placeSelection == mode ? TripStyle.panel : .white,
                            in: RoundedRectangle(cornerRadius: 16),
                        ).tripShadow()
                        .overlay { RoundedRectangle(cornerRadius: 16).stroke(
                            model.placeSelection == mode ? TripStyle.blue : .clear,
                            lineWidth: 1,
                        ) }
                    }.buttonStyle(.plain).accessibilityAddTraits(model.placeSelection == mode ? .isSelected : [])
                }
            }
            Text(L10n.text("Consider")).font(.headline)
            VStack(spacing: 18) {
                Toggle(isOn: $model.options.weatherConditions) { Label(
                    L10n.text("Weather conditions"),
                    systemImage: "cloud.sun",
                ) }
                Toggle(isOn: $model.options.accommodationLocation) { Label(
                    L10n.text("Accommodation location"),
                    systemImage: "bed.double",
                ) }
                Toggle(isOn: $model.options.placePriorities) {
                    Label(L10n.text("Place priorities"), systemImage: "flag")
                }
                Toggle(isOn: $model.options.minimizeTravelTime) { Label(
                    L10n.text("Minimize travel time"),
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                ) }
                Toggle(isOn: $model.options.keepExistingActivities) { Label(
                    L10n.text("Keep existing activities"),
                    systemImage: "checklist",
                ) }
            }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
            Text(
                L10n
                    .text(
                        "AI builds a plan from the selected source of places. Times are recommendations; MapKit estimates real walking routes.",
                    ),
            )
            .font(.caption).foregroundStyle(TripStyle.secondary)
        }.disabled(model.state == .loading)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if model.proposal != nil {
                if model
                    .isStale
                {
                    primary(L10n.text("Generate new plan")) {
                        model.generate(language: locale.identifier.replacingOccurrences(
                            of: "_",
                            with: "-",
                        ))
                    }
                } else {
                    primary(L10n.text("Apply plan"), isAI: false) {
                        model.checkFreshness(); if model.canApply {
                            confirmingApply = true
                        }
                    }.disabled(!model.canApply)
                }
            } else if model.state != .loading {
                primary(model.state == .failed ? L10n.text("Try again") : L10n.text("Generate plan")) {
                    model.generate(language: locale.identifier.replacingOccurrences(
                        of: "_",
                        with: "-",
                    ))
                }
                .disabled(model.scope == .selectedDay && selectedDate == nil)
            }
        }.padding(.horizontal, 24).padding(.vertical, 12).background(TripStyle.background)
    }

    private func primary(_ title: String, isAI: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 54).background(
                isAI ? AnyShapeStyle(TripStyle.aiGradient) : AnyShapeStyle(TripStyle.blue),
                in: Capsule(),
            ).tripShadow()
        }.buttonStyle(.plain)
    }

    private var previewDay: ItineraryDay? { model.proposal?.days.first { $0.date == previewDate } }
    private func preview(_ proposal: ItineraryProposal) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("Nothing is saved until you apply this plan.")).font(.callout)
                .foregroundStyle(TripStyle.secondary)
            Text(L10n.text("Recommended visit times do not verify opening hours. Walking times are MapKit estimates."))
                .font(.caption).foregroundStyle(TripStyle.secondary)
            if !proposal.warningCodes.isEmpty {
                ForEach(Array(Set(proposal.warningCodes)).sorted(), id: \.self) { code in
                    Text(warning(code)).font(.caption).foregroundStyle(.orange)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(proposal.days, id: \.date) { day in
                        PlaceFilterChip(
                            title: WeatherDisplay.date(day.date, weekday: true) + ", " + WeatherDisplay.date(
                                day.date,
                                weekday: false,
                            ),
                            isSelected: day.date == previewDate,
                        ) { previewDate = day.date }
                    }
                }
            }
            if let day = previewDay {
                Text(L10n.text("Walking route · ") + WeatherDisplay.date(day.date, weekday: false))
                    .font(.subheadline.weight(.semibold))
                TripRouteMap(
                    destinations: [proposal.input.destination],
                    showsRoute: false,
                    accommodation: proposal.input.accommodation,
                    itineraryStops: routeModel.stops(for: day),
                    routePaths: routeModel.route?.paths ?? [],
                    alwaysShowsMap: true,
                )
                if routeModel.stops(for: day).count < day.items
                    .count
                {
                    Text(L10n.text("Some activities have no location. A complete route is unavailable.")).font(.caption)
                        .foregroundStyle(TripStyle.secondary)
                }
                if let route = routeModel.route {
                    Text(L10n.format(
                        "Walking: %@ · %@",
                        String(
                            describing: Measurement(value: route.distanceMeters, unit: UnitLength.meters)
                                .formatted(.measurement(
                                    width: .abbreviated,
                                    usage: .road,
                                ).locale(L10n.locale)),
                        ),
                        String(describing: formatting.duration(Int(route.travelSeconds / 60))),
                    )).font(.caption).foregroundStyle(TripStyle.secondary)
                }
                if let message = routeModel.routeMessage {
                    Text(message).font(.caption).foregroundStyle(.orange)
                }
            }
            ForEach(proposal.days, id: \.date) { day in
                VStack(alignment: .leading, spacing: 8) {
                    Text(WeatherDisplay.date(day.date, weekday: true) + ", " + WeatherDisplay.date(
                        day.date,
                        weekday: false,
                    )).font(.headline)
                    if day.items
                        .isEmpty
                    {
                        Text(L10n.text("No activities")).font(.caption).foregroundStyle(TripStyle.secondary)
                    }
                    ForEach(Array(day.items.enumerated()), id: \.element.id) { index, item in
                        ItineraryTimelineRow(
                            item: item,
                            category: category(item, proposal: proposal),
                            isLast: index == day.items.count - 1,
                            badges: model.badges(for: item.id),
                        )
                        if proposal.changes.contains(where: { $0.activityID == item.id && $0.kind == .timeChanged }),
                           let old = proposal.input.days.flatMap(\.items).first(where: { $0.id == item.id })
                        {
                            Text(L10n.format(
                                "Previously: %@ · %@",
                                String(
                                    describing: old.startMinute.map { formatting.startTime($0) } ?? L10n
                                        .text("No start time"),
                                ),
                                String(
                                    describing: old.durationMinutes.map { formatting.duration($0) } ?? L10n
                                        .text("No duration"),
                                ),
                            )).font(.caption).foregroundStyle(TripStyle.secondary)
                        }
                    }
                    let removedIDs = Set(
                        proposal.changes.filter { $0.kind == .removed && $0.fromDate == day.date }
                            .map(\.activityID),
                    )
                    ForEach(proposal.input.days.flatMap(\.items).filter { removedIDs.contains($0.id) }) { item in
                        ItineraryTimelineRow(
                            item: item,
                            category: category(item, proposal: proposal),
                            isLast: true,
                            badges: [L10n.text("Removed")],
                        ).opacity(0.6)
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
                    .white,
                    in: RoundedRectangle(cornerRadius: 20),
                ).tripShadow()
            }
        }
    }

    private func category(
        _ item: ItineraryItem,
        proposal: ItineraryProposal,
    ) -> PlaceCategory? { proposal.input.places.first { $0.id == item.savedPlaceID }?
        .category ?? item.placeCategory
    }

    private func placeTitle(_ mode: ItineraryPlaceSelection) -> String {
        switch mode {
        case .myPlaces: L10n.text("My places"); case .recommendedPlaces: L10n
            .text("Recommended places"); case .combined: L10n.text("My places & recommendations")
        }
    }

    private func placeDescription(_ mode: ItineraryPlaceSelection) -> String {
        switch mode {
        case .myPlaces: L10n.text("Saved places and existing activities only.")
        case .recommendedPlaces: L10n.text("AI recommendations verified with MapKit.")
        case .combined: L10n.text("Your places first; recommendations for spare time and unplanned days.")
        }
    }

    private func warning(_ code: String) -> String {
        switch code {
        case "recommendationsUnavailable": L10n
            .text("Recommendations could not be verified. This proposal uses only your places and existing activities.")
        case "partialWeather": L10n.text("Weather information is incomplete.")
        case "unknownOpeningHours": L10n.text("Opening hours have not been verified.")
        case "travelTimeUnverified": L10n.text("AI has not verified travel times.")
        case "outsideStayActivities": L10n.text("Activities outside the current stay dates are preserved.")
        case "limitedCapacity": L10n.text("Some activities may not fit into the available time.")
        default: L10n.text("Review the proposed plan carefully.")
        }
    }
}
