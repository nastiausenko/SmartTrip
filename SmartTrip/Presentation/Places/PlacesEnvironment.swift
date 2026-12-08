import SwiftUI

extension EnvironmentValues {
    @Entry var placesRepository: (any PlacesRepository)? = nil
    @Entry var placeSearchService: (any PlaceSearchService)? = nil
}
