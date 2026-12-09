import AppKit
import EventKit
import Observation
import SwiftUI

struct DayEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let color: Color
    let isAllDay: Bool
    /// Zoom / Google Meet / Teams / Webex link found in URL, location or notes.
    let joinURL: URL?
}

struct ReminderItem: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    let color: Color
    var done: Bool
}

/// Calendar + Reminders through ONE EKEventStore (EventKit's recommendation).
/// Fetched on open + on EKEventStoreChanged, cached. The "meeting soon" ear is driven by one
/// scheduled wake-up (not polling); during the final 15 min it ticks once a minute.
@Observable
@MainActor
final class CalendarService: NotchFeature {
    private(set) var week: [Date] = []
    private(set) var eventsByDay: [Date: [DayEvent]] = [:]
    private(set) var authorized = false
    private(set) var minutesToNext: Int?
    private(set) var nextEvent: DayEvent?
    /// Day picked in the week strip (defaults to today).
    var selectedDay: Date = Calendar.current.startOfDay(for: .now)

    private(set) var remindersAuthorized = false
    private(set) var reminders: [ReminderItem] = []

    /// Created on first use (fetch, access request, add) rather than at launch.
    @ObservationIgnored private var _store: EKEventStore?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var changeDebounce: Task<Void, Never>?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var lastFetch: Date?

    private var store: EKEventStore {
        if let s = _store { return s }
        let s = EKEventStore()
        _store = s
        return s
    }

    var page: PageID? { .today }

    var ear: EarState? {
        guard let m = minutesToNext, m <= 15 else { return nil }
        return EarState(priority: .meeting, left: .dot(Tokens.Color.meetingDot),
                        right: .text(m <= 0 ? "now" : "in \(m) min"))
    }

    func start() {
        if DemoMode.isEnabled { loadDemo(); return }
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        remindersAuthorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        if authorized || remindersAuthorized {
            observeStoreChanges()
            refresh(force: true)
        }
    }

    /// EKEventStoreChanged often arrives in bursts (sync); coalesce into one refetch ~1 s later.
    /// Registered only once Calendar or Reminders access exists (no store needed before that).
    private func observeStoreChanges() {
        guard changeObserver == nil else { return }
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.changeDebounce?.cancel()
                self.changeDebounce = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    self?.refresh(force: true)
                }
            }
        }
    }

    func pageWillAppear() {
        selectedDay = Calendar.current.startOfDay(for: .now)
        refresh(force: false)
    }

    func requestAccess() {
        guard !DemoMode.isEnabled else { return }
        Task {
            authorized = (try? await store.requestFullAccessToEvents()) ?? false
            if authorized { observeStoreChanges(); refresh(force: true) }
        }
    }

    func requestRemindersAccess() {
        guard !DemoMode.isEnabled else { return }
        Task {
            remindersAuthorized = (try? await store.requestFullAccessToReminders()) ?? false
            if remindersAuthorized { observeStoreChanges(); refresh(force: true) }
        }
    }

    func events(on day: Date) -> [DayEvent] { eventsByDay[Calendar.current.startOfDay(for: day)] ?? [] }

    // MARK: Actions

    /// Opens the event in Calendar.app.
    func open(_ event: DayEvent) {
        guard !DemoMode.isEnabled else { return }     // demo events aren't in Calendar.app
        let encoded = event.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.id
        if let url = URL(string: "ical://ekevent/\(encoded)?method=show&options=more") {
            NSWorkspace.shared.open(url)
        }
    }

    func join(_ event: DayEvent) {
        guard !DemoMode.isEnabled else { return }     // demo meeting links go nowhere
        if let url = event.joinURL { NSWorkspace.shared.open(url) }
    }

    /// Quick add: "Lunch with Andi tomorrow 12" → event tomorrow 12:00–13:00 titled "Lunch with Andi".
    /// Dates are understood by NSDataDetector (follows the system language). Returns a short
    /// confirmation or nil if nothing was created.
    @discardableResult
    func quickAdd(_ text: String) -> String? {
        guard authorized else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var title = trimmed
        var start = selectedDay.addingTimeInterval(9 * 3600)     // default 09:00 on the selected day
        var duration: TimeInterval = 3600
        var allDay = false
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let match = detector.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let date = match.date, let r = Range(match.range, in: trimmed) {
            start = date
            if match.duration > 0 { duration = match.duration }
            // A date with no time ("tomorrow") → all-day.
            allDay = Calendar.current.component(.hour, from: date) == 12 && !trimmed[r].contains(where: \.isNumber)
            title = trimmed.replacingCharacters(in: r, with: "")
                .replacingOccurrences(of: "  ", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        if title.isEmpty { title = "New event" }

        if DemoMode.isEnabled {
            return demoAdd(title: title, start: start, duration: duration, allDay: allDay)
        }

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(duration)
        event.isAllDay = allDay
        event.calendar = store.defaultCalendarForNewEvents
        do {
            try store.save(event, span: .thisEvent, commit: true)
            selectedDay = Calendar.current.startOfDay(for: start)
            refresh(force: true)
            let when = allDay ? start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                              : start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            return "Added “\(title)” · \(when)"
        } catch {
            Log.feature.error("Quick add failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func toggle(_ reminder: ReminderItem) {
        if DemoMode.isEnabled {
            if let i = reminders.firstIndex(where: { $0.id == reminder.id }) {
                withNotchAnimation(.notchQuick) { reminders[i].done.toggle() }
            }
            return
        }
        guard let r = store.calendarItem(withIdentifier: reminder.id) as? EKReminder else { return }
        r.isCompleted.toggle()
        try? store.save(r, commit: true)
        if let i = reminders.firstIndex(where: { $0.id == reminder.id }) {
            withNotchAnimation(.notchQuick) { reminders[i].done = r.isCompleted }
        }
    }

    func addReminder(_ text: String) {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard remindersAuthorized, !title.isEmpty else { return }
        if DemoMode.isEnabled {
            let item = ReminderItem(id: "demo-reminder-\(UUID().uuidString)", title: title, due: .now,
                                    color: Tokens.Color.accentBlue, done: false)
            withNotchAnimation(.notchQuick) { reminders.insert(item, at: 0) }
            return
        }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = store.defaultCalendarForNewReminders()
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        try? store.save(r, commit: true)
        refresh(force: true)
    }

    // MARK: Fetch

    /// Cached: re-fetch at most once a minute unless the store changed.
    private func refresh(force: Bool) {
        guard !DemoMode.isEnabled else { return }
        if !force, let last = lastFetch, Date.now.timeIntervalSince(last) < 60 { return }
        lastFetch = .now
        if authorized { fetchEvents() }
        if remindersAuthorized { fetchReminders() }
    }

    private func fetchEvents() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        week = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        let end = cal.date(byAdding: .day, value: 7, to: weekStart)!

        let predicate = store.predicateForEvents(withStart: weekStart, end: end, calendars: nil)
        let events = store.events(matching: predicate).map { e in
            DayEvent(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "Untitled",
                     start: e.startDate, end: e.endDate,
                     color: Color(nsColor: e.calendar?.color ?? .systemBlue), isAllDay: e.isAllDay,
                     joinURL: Self.meetingLink(in: [e.url?.absoluteString, e.location, e.notes]))
        }
        eventsByDay = Dictionary(grouping: events) { cal.startOfDay(for: $0.start) }
            .mapValues { $0.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) } }
        nextEvent = events.filter { !$0.isAllDay && $0.end > .now }.min { $0.start < $1.start }
        scheduleMeetingEar()
    }

    private func fetchReminders() {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] found in
            let items = (found ?? []).prefix(12).map { r in
                ReminderItem(id: r.calendarItemIdentifier, title: r.title ?? "",
                             due: r.dueDateComponents?.date, color: Color(nsColor: r.calendar?.color ?? .systemOrange),
                             done: r.isCompleted)
            }
            Task { @MainActor in withNotchAnimation(.notchQuick) { self?.reminders = Array(items) } }
        }
    }

    // MARK: Demo mode (in memory only, EventKit is never touched)

    private func loadDemo() {
        let day = DemoData.calendar()
        authorized = true
        remindersAuthorized = true
        week = day.week
        eventsByDay = day.eventsByDay
        reminders = day.reminders
        nextEvent = eventsByDay.values.joined().filter { !$0.isAllDay && $0.end > .now }.min { $0.start < $1.start }
        scheduleMeetingEar()
    }

    private func demoAdd(title: String, start: Date, duration: TimeInterval, allDay: Bool) -> String {
        let cal = Calendar.current
        let event = DayEvent(id: "demo-\(UUID().uuidString)", title: title, start: start, end: start.addingTimeInterval(duration),
                             color: Tokens.Color.accentBlue, isAllDay: allDay, joinURL: nil)
        let key = cal.startOfDay(for: start)
        eventsByDay[key, default: []].append(event)
        eventsByDay[key]?.sort { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
        selectedDay = key
        let when = allDay ? start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                          : start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        return "Added “\(title)” · \(when)"
    }

    private static let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                       "webex.com", "whereby.com", "meet.jit.si"]

    /// Built once: NSDataDetector creation is expensive and it is called per event per fetch.
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func meetingLink(in texts: [String?]) -> URL? {
        guard let detector = linkDetector else { return nil }
        for text in texts.compactMap({ $0 }) {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let url = m.url, let host = url.host?.lowercased(),
                   meetingHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                    return url
                }
            }
        }
        return nil
    }

    private func scheduleMeetingEar() {
        wakeTask?.cancel()
        guard let next = nextEvent else { minutesToNext = nil; return }
        wakeTask = Task { [weak self] in
            // Sleep until 15 min before; then tick once a minute until it starts.
            let wake = next.start.addingTimeInterval(-15 * 60)
            if wake > .now { try? await Task.sleep(for: .seconds(wake.timeIntervalSinceNow)) }
            while !Task.isCancelled {
                let m = Int(ceil(next.start.timeIntervalSinceNow / 60))
                guard let self else { return }
                if m < 0 { self.minutesToNext = nil; self.refresh(force: true); return }
                withNotchAnimation(.notchQuick) { self.minutesToNext = m }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
