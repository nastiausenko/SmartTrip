//
//  Places.swift
//  SmartTrip
//
//  Created by Анастасія on 18.09.2026.
//
import Foundation
import SwiftData

@Model
class Place {
    var name: String
    var latitude: Double
    var longtitude: Double
    var category: Category
    
    init(name: String, latitude: Double, longtitude: Double, category: Category) {
        self.name = name
        self.latitude = latitude
        self.longtitude = longtitude
        self.category = category
    }
}

enum Category: String, Codable, CaseIterable {
    case landmark, museum, nature, food, cafe, shopping, enterteinment, nightlife, viewpoint
}
