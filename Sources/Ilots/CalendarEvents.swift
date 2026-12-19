import EventKit
import SwiftUI

/// One event as the date menu lists it.
struct DayEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let color: Color
}

/// The user's calendar events, for the date menu. Reading them needs the Calendars
/// permission, which is only asked for when the user clicks the button in the menu.
final class CalendarStore: ObservableObject {
    static let shared = CalendarStore()

    enum Access { case undetermined, granted, denied }

    @Published private(set) var access = CalendarStore.currentAccess
    /// Events of each day (keyed by the start of the day) in the range last loaded.
    @Published private(set) var byDay: [Date: [DayEvent]] = [:]

    /// True while macOS is asking the user for the permission.
    private(set) var requesting = false

    private var store = EKEventStore()
    private let queue = DispatchQueue(label: "ilots.calendar", qos: .userInitiated)
    private var loaded: DateInterval?

    private static var currentAccess: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .notDetermined: return .undetermined
        default: return .denied
        }
    }

    /// Sample events around today, for the README images.
    func loadDemo() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func event(_ title: String, day: Int, _ hour: Int, _ minute: Int, minutes: Int, _ color: UInt32) -> (Date, DayEvent) {
            let date = calendar.date(byAdding: .day, value: day, to: today) ?? today
            let start = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
            return (date, DayEvent(id: "\(title)-\(day)", title: title, start: start,
                                   end: start.addingTimeInterval(Double(minutes) * 60), allDay: false,
                                   color: Color(argb: color)))
        }
        let blue: UInt32 = 0xff5b9cf5, green: UInt32 = 0xff6fcf97, orange: UInt32 = 0xfff2a65a
        let all = [
            event(french ? "Point d’équipe" : "Team sync", day: 0, 9, 30, minutes: 30, blue),
            event(french ? "Déjeuner avec Léa" : "Lunch with Léa", day: 0, 12, 30, minutes: 60, green),
            event(french ? "Séance de sport" : "Workout", day: 0, 18, 0, minutes: 60, orange),
            event(french ? "Revue de projet" : "Project review", day: 2, 14, 0, minutes: 45, blue),
            event(french ? "Dentiste" : "Dentist", day: 5, 11, 0, minutes: 30, orange),
            event(french ? "Cinéma" : "Cinema", day: -3, 20, 30, minutes: 120, green),
            event(french ? "Appel client" : "Client call", day: 8, 10, 0, minutes: 30, blue),
        ]
        access = .granted
        byDay = Dictionary(grouping: all, by: { $0.0 }).mapValues { $0.map(\.1) }
    }

    /// Makes macOS ask the user whether the bar may read their calendars.
    func requestAccess() {
        requesting = true
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.requesting = false
                // A store created before the grant keeps seeing nothing.
                self.store = EKEventStore()
                self.access = Self.currentAccess
                log("calendrier: accès \(self.access)")
                if let loaded = self.loaded { self.load(loaded) }
            }
        }
    }

    /// Loads the events of a range of days (the weeks the menu shows).
    func load(_ range: DateInterval) {
        if Demo.active { return }
        let now = Self.currentAccess
        if now != access { access = now }
        loaded = range
        guard access == .granted else { return }
        let store = self.store
        queue.async {
            let calendar = Calendar.current
            let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
            var byDay: [Date: [DayEvent]] = [:]
            for event in store.events(matching: predicate) {
                guard let start = event.startDate, let end = event.endDate else { continue }
                let item = DayEvent(id: "\(event.eventIdentifier ?? event.title ?? "")-\(start.timeIntervalSince1970)",
                                    title: event.title ?? "", start: start, end: end, allDay: event.isAllDay,
                                    color: event.calendar.map { Color(cgColor: $0.cgColor) } ?? .gray)
                // An event that spans several days shows on each of them.
                let last = end > start ? end.addingTimeInterval(-1) : end
                var day = calendar.startOfDay(for: max(start, range.start))
                while day <= last, day < range.end {
                    byDay[day, default: []].append(item)
                    guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                    day = next
                }
            }
            for key in byDay.keys {
                byDay[key]?.sort { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
            }
            DispatchQueue.main.async {
                if self.loaded == range, byDay != self.byDay { self.byDay = byDay }
            }
        }
    }
}
