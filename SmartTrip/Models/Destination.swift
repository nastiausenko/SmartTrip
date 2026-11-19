//
//  Destination.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import Foundation
import SwiftData

@Model
class Destination {
    var name: String
    @Relationship(deleteRule: .cascade) var places: [Place]
    var country: String?
    var arrivalDate: Date?
    var departureDate: Date?
    var coverAssetName: String?
    
    init(
        name: String,
        places: [Place] = [],
        country: String? = nil,
        arrivalDate: Date? = nil,
        departureDate: Date? = nil,
        coverAssetName: String? = nil
    ) {
        self.name = name
        self.places = places
        self.country = country
        self.arrivalDate = arrivalDate
        self.departureDate = departureDate
        self.coverAssetName = coverAssetName
    }
}
