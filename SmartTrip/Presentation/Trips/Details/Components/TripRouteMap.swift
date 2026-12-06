import SwiftUI
import MapKit

struct TripRouteMap: View {
    let destinations: [DestinationPlan]
    let searchService: any LocationSearchService

    @State private var stops: [MapStop] = []
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 48, longitude: 12),
        span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 40)
    ))
    @State private var showFullMap = false

    var body: some View {
        routeMap
            .frame(height: 170)
            .overlay(alignment: .bottomTrailing) {
                Button {
                    showFullMap = true
                } label: {
                   Image(systemName: "map")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TripStyle.blue)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(.white.opacity(0.95), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 10)
                .padding(.bottom, 10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(4)
            .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 22))
            .task(id: destinations) {
                await loadStops()
            }
            .sheet(isPresented: $showFullMap) {
                NavigationStack {
                    routeMap
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Trip map")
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
        Map(position: $camera) {
            if stops.count > 1 {
                MapPolyline(coordinates: stops.map(\.coordinate))
                    .stroke(TripStyle.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
            }

            ForEach(stops) { stop in
                Marker(stop.name, coordinate: stop.coordinate)
                    .tint(TripStyle.blue)
                    .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    private func loadStops() async {
        stops = []
        for destination in destinations {
            guard !Task.isCancelled else { return }

            if let coordinate = destination.coordinate, coordinate.isValid {
                stops.append(MapStop(
                    id: destination.id,
                    name: destination.name,
                    coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
                ))
                camera = .automatic
                continue
            }

            // Keep the existing lookup fallback for legacy stops whose coordinates are not stored yet.
            let query = [destination.name, destination.country].compactMap { $0 }.joined(separator: ", ")
            if let results = try? await searchService.search(query: query, addressesOnly: true),
               let item = results.first {
                guard !Task.isCancelled else { return }
                stops.append(MapStop(
                    id: destination.id,
                    name: destination.name,
                    coordinate: CLLocationCoordinate2D(latitude: item.coordinate.latitude, longitude: item.coordinate.longitude)
                ))
                camera = .automatic
            }
        }
    }

    private struct MapStop: Identifiable {
        let id: UUID
        let name: String
        let coordinate: CLLocationCoordinate2D
    }
}
