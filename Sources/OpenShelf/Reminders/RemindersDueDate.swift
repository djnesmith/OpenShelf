import EventKit
import Foundation

/// b's typed date through EventKit (David's pick, 2026-12-07): the one place OpenShelf
/// touches Reminders' data. It reads reminders with the selected row's title and writes
/// one reminder's dueDateComponents and startDateComponents (the start moved only when it
/// was the old due date, `RemindersKeys.startWritten`); u puts back both as they were. Nothing else: no title,
/// notes, repeat, alarm, completion, list, create or delete.
@MainActor
enum RemindersDueDate {
    private static let store = EKEventStore()

    /// Nil when OpenShelf may read and write reminders; otherwise why not. The first time,
    /// macOS asks David (NSRemindersFullAccessUsageDescription).
    static func access() async -> String? {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return nil
        case .notDetermined:
            let granted = (try? await store.requestFullAccessToReminders()) ?? false
            KeysLog.note("reminders: typed due date: access asked, \(granted ? "given" : "not given")")
            return granted ? nil : "OpenShelf has no access to Reminders"
        case .denied, .restricted, .writeOnly:
            return "Turn on OpenShelf in System Settings › Privacy & Security › Reminders"
        @unknown default:
            return "OpenShelf has no access to Reminders"
        }
    }

    /// The names of David's reminder lists.
    static var listNames: Set<String> { Set(store.calendars(for: .reminder).map(\.title)) }

    /// Reminders, open and completed, whose title is exactly `title`. The store drops what
    /// it held first, so each run reads Reminders' data as it is now.
    static func reminders(titled title: String) async -> [EKReminder] {
        store.reset()
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let completed = store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: nil)
        var titled: [EKReminder] = []
        for predicate in [open, completed] {
            let found: Found = await withCheckedContinuation { done in
                store.fetchReminders(matching: predicate) { done.resume(returning: Found(reminders: $0 ?? [])) }
            }
            titled += found.reminders.filter { $0.title == title }
        }
        return titled
    }

    /// The reminder with `id` as Reminders' data has it now (the store drops what it held
    /// first); nil when it is gone.
    static func reminder(id: String) -> EKReminder? {
        store.reset()
        return store.calendarItem(withIdentifier: id) as? EKReminder
    }

    /// EKReminder isn't Sendable; the fetch hands its array over once, to the main actor.
    private struct Found: @unchecked Sendable { let reminders: [EKReminder] }

    static func candidate(_ reminder: EKReminder) -> RemindersKeys.DueDateCandidate {
        RemindersKeys.DueDateCandidate(listName: reminder.calendar?.title ?? "", completed: reminder.isCompleted,
                                       repeats: reminder.hasRecurrenceRules, due: reminder.dueDateComponents,
                                       start: reminder.startDateComponents)
    }

    /// Writes `due` and `start` (nil clears either) and commits; nil on success, else the
    /// error's code. The start date is always written: left out, EventKit adds one equal to
    /// the due date (probe, 2026-12-14). A refused save leaves the reminder as it was, in
    /// Reminders and in this store.
    static func save(_ reminder: EKReminder, due: DateComponents?, start: DateComponents?) -> String? {
        let before = reminder.dueDateComponents
        let startBefore = reminder.startDateComponents
        reminder.dueDateComponents = due
        reminder.startDateComponents = start
        do {
            try store.save(reminder, commit: true)
            return nil
        } catch {
            reminder.dueDateComponents = before
            reminder.startDateComponents = startBefore
            let ns = error as NSError
            return "\(ns.domain == EKErrorDomain ? "EKError" : ns.domain) \(ns.code)"
        }
    }

    /// The reminder's due and start dates as a new store reads them; nil when it can't be read.
    static func freshDates(of reminder: EKReminder) -> (due: DateComponents?, start: DateComponents?)? {
        let fresh = EKEventStore()
        guard let read = fresh.calendarItem(withIdentifier: reminder.calendarItemIdentifier) as? EKReminder else { return nil }
        return (read.dueDateComponents, read.startDateComponents)
    }
}
