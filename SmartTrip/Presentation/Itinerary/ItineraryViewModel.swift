import Foundation
import Observation

@MainActor @Observable
final class ItineraryViewModel {
    private(set) var savedDays: [ItineraryDay] = []
    private(set) var dates: [String] = []
    private(set) var error: String?
    var selectedDate: String?
    var allDates: [String] { Array(Set(dates + savedDays.map(\.date))).sorted() }
    var plannedDays: Int { dates.filter { date in savedDays.contains { $0.date == date && !$0.items.isEmpty } }.count }
    var selectedDay: ItineraryDay? { savedDays.first { $0.date == selectedDate } }
    func hasActivities(_ date: String) -> Bool { savedDays.contains { $0.date == date && !$0.items.isEmpty } }
    func load(destination: DestinationPlan, tripID: UUID, repository: any ItineraryRepository?, now: Date = Date(), resetSelection: Bool = false) {
        error = nil
        do {
            if let repository {
                savedDays = try repository.itineraryDays(tripID: tripID, destinationID: destination.id)
            } else {
                error = L10n.text("Itinerary unavailable")
            }
        } catch { self.error = L10n.error(error) }
        do {
            // Weather availability must never change the itinerary's calendar or selection.
            let zone = savedDays.first?.timeZoneID ?? TimeZone.current.identifier
            let calendar = ItineraryCalendar(timeZoneID: zone)
            dates = try calendar.dates(for: destination)
            if resetSelection || selectedDate == nil || !allDates.contains(selectedDate ?? "") {
                let today = calendar.day(now)
                selectedDate = dates.contains(today) ? today : nil
            }
        } catch { dates = []; selectedDate = nil; self.error = L10n.error(error) }
    }

    func startTime(_ minute: Int?) -> String {
        guard let minute else {
            return L10n.text("Any time")
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(
            year: 2000,
            month: 1,
            day: 1,
            hour: minute / 60,
            minute: minute % 60,
        )) else {
            return "—"
        }
        let formatter = DateFormatter(); formatter.locale = L10n.locale; formatter.timeZone = .gmt; formatter
            .timeStyle = .short
        return formatter.string(from: date)
    }

    func duration(_ minutes: Int) -> String {
        let formatter = DateComponentsFormatter(); formatter
            .calendar = { var calendar = Calendar.current; calendar.locale = L10n.locale; return calendar }(); formatter
            .unitsStyle = .abbreviated; formatter.allowedUnits = [
                .hour,
                .minute,
            ]
        return formatter.string(from: TimeInterval(minutes * 60)) ?? ""
    }
}
