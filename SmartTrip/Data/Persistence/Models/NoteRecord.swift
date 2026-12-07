import Foundation
import SwiftData

extension TripSchemaV2 {
    @Model
    class Note {
        var text: String
        
        init(text: String) {
            self.text = text
        }
    }
}

typealias NoteRecord = TripSchemaV4.Note
