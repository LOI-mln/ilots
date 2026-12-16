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
