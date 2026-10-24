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
    var places: [Place]
    
    init(name: String, places: [Place] = []) {
        self.name = name
        self.places = places
    }
}
