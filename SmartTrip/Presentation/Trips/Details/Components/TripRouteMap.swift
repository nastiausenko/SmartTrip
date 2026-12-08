import SwiftUI
import MapKit

struct TripRouteMap: View {
    let destinations: [DestinationPlan]
    var showsRoute = true
    var accommodation: Accommodation? = nil
    var places: [SavedPlace] = []
    var onPlaceOpen: ((SavedPlace) -> Void)? = nil
    var itineraryStops: [ItineraryMapStop] = []
    var routePaths: [[GeographicCoordinate]] = []
    var alwaysShowsMap = false

    @State private var camera: MapCameraPosition = .automatic
    @State private var showFullMap = false

    var body: some View {
        VStack(spacing: 8) {
            routeMap
                .frame(height: 170)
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
                    .accessibilityLabel(showsRoute ? "Open trip map" : "Open destination map")
                    .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))

            if !stops.isEmpty && stops.count < destinations.count {
                Text("Locations are missing for \(destinations.count - stops.count) stops. Choose them in Edit Trip to complete the map.")
                    .font(.system(size: 12))
                    .foregroundStyle(TripStyle.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
        .padding(4)
        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 22))
        .onChange(of: destinations, initial: true) { updateCamera() }
        .onChange(of: itineraryStops) { updateCamera() }
        .onChange(of: routePaths) { updateCamera() }
        .onChange(of: accommodation) { updateCamera() }
        .sheet(isPresented: $showFullMap) {
            NavigationStack {
                routeMap
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(showsRoute ? "Trip map" : destinations.first?.name ?? "Destination map")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showFullMap = false }
                        }
                    }
            }
            .tint(TripStyle.blue)
        }
    }

    private var routeMap: some View {
        Group {
            if !alwaysShowsMap && stops.isEmpty && accommodation == nil && places.isEmpty {
                ContentUnavailableView {
                    Label(destinations.isEmpty ? "No destinations yet" : "Locations not set", systemImage: "map")
                        .font(.system(size: 16, weight: .semibold))
                } description: {
                    Text(showsRoute ? "Select a city from search in Edit Trip to place it on the map." : "Select a city from search when editing this destination to place it on the map.")
                        .font(.system(size: 13))
                }
            } else {
                Map(position: $camera) {
                    ForEach(routePaths.indices, id: \.self) { index in
                        MapPolyline(coordinates: routePaths[index].map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }).stroke(TripStyle.blue, lineWidth: 3)
                    }
                    ForEach(itineraryStops) { stop in
                        Annotation(stop.title, coordinate: CLLocationCoordinate2D(latitude: stop.coordinate.latitude, longitude: stop.coordinate.longitude)) {
                            Text("\(stop.number)").font(.caption.bold()).foregroundStyle(.white).padding(9).background(TripStyle.blue, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                    ForEach(legs) { leg in
                        MapPolyline(coordinates: leg.coordinates)
                            .stroke(TripStyle.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
                    }
                    if let accommodation {
                        Marker(accommodation.name, systemImage: "house.fill", coordinate: CLLocationCoordinate2D(
                            latitude: accommodation.coordinate.latitude, longitude: accommodation.coordinate.longitude
                        ))
                        .tint(.orange)
                    }
                    ForEach(places) { place in
                        if let onPlaceOpen {
                            Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)) {
                                Button { onPlaceOpen(place) } label: {
                                    Image(systemName: place.category.systemImage).padding(8).foregroundStyle(.white).background(TripStyle.blue, in: Circle())
                                }.buttonStyle(.plain).accessibilityLabel(place.name)
                            }
                        } else {
                            Marker(place.name, systemImage: place.category.systemImage, coordinate: CLLocationCoordinate2D(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)).tint(TripStyle.blue)
                        }
                    }
                    if accommodation == nil {
                        ForEach(stops) { stop in
                            Marker(showsRoute ? "\(stop.number). \(stop.name)" : stop.name, systemImage: "flag.fill", coordinate: stop.coordinate)
                                .tint(TripStyle.blue)
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            }
        }
    }

    private func updateCamera() {
        if !itineraryStops.isEmpty || !routePaths.isEmpty {
            let coordinates = routePaths.flatMap { $0 } + itineraryStops.map(\.coordinate) + [accommodation?.coordinate ?? destinations.first?.coordinate].compactMap { $0 }
            var rect = MKMapRect.null
            for coordinate in coordinates where coordinate.isValid {
                let point = MKMapPoint(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            if !rect.isNull {
                let latitude = coordinates.first?.latitude ?? 0
                let minimumPadding = MKMapPointsPerMeterAtLatitude(latitude) * 80
                camera = .rect(rect.insetBy(dx: -max(rect.width * 0.08, minimumPadding), dy: -max(rect.height * 0.08, minimumPadding)))
                return
            }
        }

        guard !showsRoute || stops.count == 1 else {
            camera = .automatic
            return
        }
        let center = accommodation?.coordinate ?? destinations.first(where: { $0.coordinate?.isValid == true })?.coordinate
        guard let center, center.isValid else {
            camera = .automatic
            return
        }
        // Set a position only when the underlying destination/accommodation changes; gestures remain free.
        camera = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
        ))
    }

    private var stops: [MapStop] {
        destinations.enumerated().compactMap { index, destination in
            guard let coordinate = destination.coordinate, coordinate.isValid else { return nil }
            return MapStop(
                id: destination.id, name: destination.name, number: index + 1,
                coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
            )
        }
    }

    private var legs: [MapLeg] {
        // Only connect adjacent known stops; a missing location leaves a gap in the route.
        destinations.indices.dropLast().compactMap { index in
            guard let start = destinations[index].coordinate, start.isValid,
                  let end = destinations[index + 1].coordinate, end.isValid else { return nil }
            return MapLeg(id: destinations[index].id, coordinates: [
                CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude),
                CLLocationCoordinate2D(latitude: end.latitude, longitude: end.longitude)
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
