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
    var tripDescription: String?
    var startDate: Date
    var endDate: Date
    @Relationship(deleteRule: .cascade) var destinations: [Destination]
    var travelersCount: Int
    var coverAssetName: String?
    @Attribute(.externalStorage) var coverPhotoData: Data?
    var budgetAmount: Double?
    var budgetCurrencyCode: String?
    @Relationship(deleteRule: .cascade) var notes: [Note]
    
    init(
        name: String,
        tripDescription: String?,
        destinations: [Destination] = [],
        startDate: Date,
        endDate: Date,
        travelersCount: Int,
        coverAssetName: String? = nil,
        coverPhotoData: Data? = nil,
        budgetAmount: Double? = nil,
        budgetCurrencyCode: String? = nil,
        notes: [Note] = []
    ) {
        self.name = name
        self.tripDescription = tripDescription
        self.startDate = startDate
        self.endDate = endDate
        self.destinations = destinations
        self.travelersCount = travelersCount
        self.coverAssetName = coverAssetName
        self.coverPhotoData = coverPhotoData
        self.budgetAmount = budgetAmount
        self.budgetCurrencyCode = budgetCurrencyCode
        self.notes = notes
    }
}
