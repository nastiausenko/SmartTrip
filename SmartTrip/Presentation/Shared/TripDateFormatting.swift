import Foundation

enum TripDateFormatting {
    static func range(start: Date?, end: Date?) -> String {
        switch (start, end) {
        case let (start?, end?):
            "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated).year()))"
        case let (start?, nil):
            "From \(start.formatted(.dateTime.day().month(.abbreviated).year()))"
        case let (nil, end?):
            "Until \(end.formatted(.dateTime.day().month(.abbreviated).year()))"
        case (nil, nil):
            "Dates not set"
        }
    }
}
