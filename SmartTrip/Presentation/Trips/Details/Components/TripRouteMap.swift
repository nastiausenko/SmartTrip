import SwiftUI
import MapKit

struct TripRouteMap: View {
    let destinations: [DestinationPlan]
    var showsRoute = true

    @State private var camera: MapCameraPosition = .automatic
    @State private var showFullMap = false

    var body: some View {
        VStack(spacing: 8) {
            routeMap
                .frame(height: 170)
                .overlay(alignment: .bottomTrailing) {
                    Button { showFullMap = true } label: {
                        Image(systemName: "map")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TripStyle.blue)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .background(.white.opacity(0.95), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(stops.isEmpty)
                    .opacity(stops.isEmpty ? 0 : 1)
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
        .onChange(of: destinations, initial: true) {
            if !showsRoute, let stop = stops.first {
                camera = .region(MKCoordinateRegion(center: stop.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)))
            } else {
                camera = .automatic
            }
        }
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
            if stops.isEmpty {
                ContentUnavailableView {
                    Label(destinations.isEmpty ? "No destinations yet" : "Locations not set", systemImage: "map")
                        .font(.system(size: 16, weight: .semibold))
                } description: {
                    Text(showsRoute ? "Select a city from search in Edit Trip to place it on the map." : "Select a city from search when editing this destination to place it on the map.")
                        .font(.system(size: 13))
                }
            } else {
                Map(position: $camera) {
                    ForEach(legs) { leg in
                        MapPolyline(coordinates: leg.coordinates)
                            .stroke(TripStyle.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
                    }
                    ForEach(stops) { stop in
                        Marker(showsRoute ? "\(stop.number). \(stop.name)" : stop.name, coordinate: stop.coordinate)
                            .tint(TripStyle.blue)
                    }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            }
        }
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
