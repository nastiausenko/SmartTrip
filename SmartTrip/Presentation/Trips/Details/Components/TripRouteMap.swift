import MapKit
import SwiftUI

struct TripRouteMap: View {
    let destinations: [DestinationPlan]
    var showsRoute = true
    var accommodation: Accommodation?
    var places: [SavedPlace] = []
    var onPlaceOpen: ((SavedPlace) -> Void)?
    var itineraryStops: [ItineraryMapStop] = []
    var routePaths: [[GeographicCoordinate]] = []
    var alwaysShowsMap = false
    var showsFrame = true
    var height: CGFloat = 170

    @Environment(\.locale) private var locale
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @State private var geographicNames = GeographicNamesModel()
    @State private var camera: MapCameraPosition = .automatic
    @State private var showFullMap = false

    var body: some View {
        VStack(spacing: 8) {
            routeMap
                .frame(height: height)
                .overlay(alignment: .bottomTrailing) {
                    Button { updateCamera(); showFullMap = true } label: {
                        Image(systemName: "map")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TripStyle.blue)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .background(.white.opacity(0.95), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!alwaysShowsMap && stops.isEmpty && accommodation == nil && places.isEmpty)
                    .opacity(!alwaysShowsMap && stops.isEmpty && accommodation == nil && places.isEmpty ? 0 : 1)
                    .accessibilityLabel(showsRoute ? L10n.text("Open trip map") : L10n.text("Open destination map"))
                    .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))

            if !stops.isEmpty, stops.count < destinations.count {
                Text(L10n.format(
                    "Locations are missing for %@ stops. Choose them in Edit Trip to complete the map.",
                    String(describing: destinations.count - stops.count),
                ))
                .font(.system(size: 12))
                .foregroundStyle(TripStyle.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
        }
        .padding(showsFrame ? 4 : 0)
        .background(showsFrame ? Color.white.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 22)).tripShadow()
        .task(id: "\(destinations.hashValue):\(places.hashValue):\(locale.identifier)") {
            await geographicNames.load(
                destinations.map { .destinationName($0) } + places.map { .savedPlace($0) },
                language: locale.language.languageCode?.identifier ?? "en",
                repository: enrichment,
                fetchMissing: false,
            )
        }
        .onChange(of: destinations, initial: true) { updateCamera() }
        .onChange(of: itineraryStops) { updateCamera() }
        .onChange(of: routePaths) { updateCamera() }
        .onChange(of: accommodation) { updateCamera() }
        .sheet(isPresented: $showFullMap) {
            NavigationStack {
                routeMap
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(
                        showsRoute ? L10n.text("Trip map") : destinations.first
                            .map { geographicNames.name(.destinationName($0)) } ?? L10n.text("Destination map"),
                    )
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(L10n.text("Done")) { showFullMap = false }
                        }
                    }
            }
            .tint(TripStyle.blue)
        }
    }

    @ViewBuilder
    private var routeMap: some View {
        if !alwaysShowsMap, stops.isEmpty, accommodation == nil, places.isEmpty {
            ContentUnavailableView {
                Label(
                    destinations.isEmpty ? L10n.text("No destinations yet") : L10n.text("Locations not set"),
                    systemImage: "map",
                )
                .font(.system(size: 16, weight: .semibold))
            } description: {
                Text(
                    showsRoute ? L10n.text("Select a city from search in Edit Trip to place it on the map.") : L10n
                        .text("Select a city from search when editing this destination to place it on the map."),
                )
                .font(.system(size: 13))
            }
        } else {
            Map(position: $camera) {
                ForEach(routePaths.indices, id: \.self) { index in
                    MapPolyline(coordinates: routePaths[index].map { CLLocationCoordinate2D(
                        latitude: $0.latitude,
                        longitude: $0.longitude,
                    ) }).stroke(TripStyle.blue, lineWidth: 3)
                }
                ForEach(itineraryStops) { stop in
                    Annotation(
                        stop.title,
                        coordinate: CLLocationCoordinate2D(
                            latitude: stop.coordinate.latitude,
                            longitude: stop.coordinate.longitude,
                        ),
                    ) {
                        Text("\(stop.number)").font(.caption.bold()).foregroundStyle(.white).padding(9).background(
                            TripStyle.blue,
                            in: Circle(),
                        ).overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
                ForEach(legs) { leg in
                    MapPolyline(coordinates: leg.coordinates)
                        .stroke(TripStyle.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
                }
                if let accommodation {
                    Marker(accommodation.name, systemImage: "house.fill", coordinate: CLLocationCoordinate2D(
                        latitude: accommodation.coordinate.latitude, longitude: accommodation.coordinate.longitude,
                    ))
                    .tint(.orange)
                }
                ForEach(places) { place in
                    Annotation(
                        geographicNames.name(.savedPlace(place)),
                        coordinate: CLLocationCoordinate2D(
                            latitude: place.coordinate.latitude,
                            longitude: place.coordinate.longitude,
                        ),
                    ) {
                        if let onPlaceOpen {
                            Button { onPlaceOpen(place) } label: {
                                placeMapIcon(place.category)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(geographicNames.name(.savedPlace(place)))
                        } else {
                            placeMapIcon(place.category)
                        }
                    }
                }
                if accommodation == nil {
                    ForEach(stops) { stop in
                        Marker(
                            showsRoute ? "\(stop.number). \(stop.name)" : stop.name,
                            systemImage: "flag.fill",
                            coordinate: stop.coordinate,
                        )
                        .tint(TripStyle.blue)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        }
    }

    private func placeMapIcon(_ category: PlaceCategory) -> some View {
        Image(systemName: category.systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(TripStyle.blue.gradient, in: Circle())
            .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
            .tripShadow(.mapMarker)
    }

    private func updateCamera() {
        if !itineraryStops.isEmpty || !routePaths.isEmpty {
            let coordinates = routePaths.flatMap(\.self) + itineraryStops
                .map(\.coordinate) + [accommodation?.coordinate ?? destinations.first?.coordinate].compactMap(\.self)
            var rect = MKMapRect.null
            for coordinate in coordinates where coordinate.isValid {
                let point = MKMapPoint(CLLocationCoordinate2D(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                ))
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            if !rect.isNull {
                let latitude = coordinates.first?.latitude ?? 0
                let minimumPadding = MKMapPointsPerMeterAtLatitude(latitude) * 80
                camera = .rect(rect.insetBy(
                    dx: -max(rect.width * 0.08, minimumPadding),
                    dy: -max(rect.height * 0.08, minimumPadding),
                ))
                return
            }
        }

        guard !showsRoute || stops.count == 1 else {
            camera = .automatic
            return
        }
        let center = accommodation?.coordinate ?? destinations.first(where: { $0.coordinate?.isValid == true })?
            .coordinate
        guard let center, center.isValid else {
            camera = .automatic
            return
        }
        // Set a position only when the underlying destination/accommodation changes; gestures remain free.
        camera = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12),
        ))
    }

    private var stops: [MapStop] {
        destinations.enumerated().compactMap { index, destination in
            guard let coordinate = destination.coordinate, coordinate.isValid else {
                return nil
            }
            return MapStop(
                id: destination.id, name: geographicNames.name(.destinationName(destination)), number: index + 1,
                coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude),
            )
        }
    }

    private var legs: [MapLeg] {
        // Only connect adjacent known stops; a missing location leaves a gap in the route.
        destinations.indices.dropLast().compactMap { index in
            guard let start = destinations[index].coordinate, start.isValid,
                  let end = destinations[index + 1].coordinate, end.isValid
            else {
                return nil
            }
            return MapLeg(id: destinations[index].id, coordinates: [
                CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude),
                CLLocationCoordinate2D(latitude: end.latitude, longitude: end.longitude),
            ])
        }
    }

    private struct MapStop: Identifiable {
        let id: UUID
        let name: String
        let number: Int
        let coordinate: CLLocationCoordinate2D
    }

    private struct MapLeg: Identifiable {
        let id: UUID
        let coordinates: [CLLocationCoordinate2D]
    }
}
