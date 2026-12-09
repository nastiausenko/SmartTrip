import MapKit
import SwiftUI

private enum ExploreMapStyle: String, CaseIterable {
    case standard, satellite, hybrid

    var title: String {
        switch self {
        case .standard: L10n.text("Standard")
        case .satellite: L10n.text("Satellite")
        case .hybrid: L10n.text("Hybrid")
        }
    }

    var style: MapStyle {
        switch self {
        case .standard: .standard(elevation: .realistic)
        case .satellite: .imagery(elevation: .realistic)
        case .hybrid: .hybrid(elevation: .realistic)
        }
    }
}

struct ExploreMapView: View {
    @Binding var camera: MapCameraPosition
    @SceneStorage("exploreMapStyle") private var selectedStyle = ExploreMapStyle.standard.rawValue

    var body: some View {
        Map(position: $camera, interactionModes: .all)
            .mapStyle((ExploreMapStyle(rawValue: selectedStyle) ?? .standard).style)
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .topLeading) {
                Menu {
                    Picker(L10n.text("Map style"), selection: $selectedStyle) {
                        ForEach(ExploreMapStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style.rawValue)
                        }
                    }
                } label: {
                    TripHeaderIcon(systemName: "square.3.layers.3d")
                        .tripShadow()
                }
                .accessibilityLabel(L10n.text("Map style"))
                .padding(16)
            }
    }
}
