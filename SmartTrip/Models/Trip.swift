//
//  Trip.swift
//  SmartTrip
//
//  Created by Анастасія on 18.09.2026.
//
import Foundation
import SwiftData

@Model
class Trip {
    var name: String
    var destination: String
    var startDate: Date
    var endDate: Date
    var places: [Place]
    
    init(name: String, destination: String, startDate: Date, endDate: Date, places: [Place]) {
        self.name = name
        self.destination = destination
        self.startDate = startDate
        self.endDate = endDate
        self.places = places
    }
}
