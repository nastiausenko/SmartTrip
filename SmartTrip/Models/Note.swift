//
//  Note.swift
//  SmartTrip
//
//  Created by Анастасія on 25.10.2026.
//
import SwiftData

@Model
class Note {
    var text: String
    
    init(text: String) {
        self.text = text
    }
}
