import EventKit
import Foundation

/// b's typed date through EventKit (David's pick, 2026-12-07): the one place OpenShelf
/// touches Reminders' data. It reads open reminders with the selected row's title and
/// writes one reminder's dueDateComponents, nothing else: no title, notes, repeat, alarm,
/// completion, list, create or delete.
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

    /// Open reminders whose title is exactly `title`.
    static func openReminders(titled title: String) async -> [EKReminder] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let all: Found = await withCheckedContinuation { done in
            store.fetchReminders(matching: predicate) { done.resume(returning: Found(reminders: $0 ?? [])) }
        }
        return all.reminders.filter { $0.title == title }
    }

    /// EKReminder isn't Sendable; the fetch hands its array over once, to the main actor.
    private struct Found: @unchecked Sendable { let reminders: [EKReminder] }

    static func candidate(_ reminder: EKReminder) -> RemindersKeys.DueDateCandidate {
        RemindersKeys.DueDateCandidate(listName: reminder.calendar?.title ?? "", repeats: reminder.hasRecurrenceRules, due: reminder.dueDateComponents)
    }

    /// Writes `due` (nil clears it) and commits; nil on success, else the error's code.
    static func save(_ reminder: EKReminder, due: DateComponents?) -> String? {
        reminder.dueDateComponents = due
        do {
            try store.save(reminder, commit: true)
            return nil
        } catch {
            let ns = error as NSError
            return "\(ns.domain == EKErrorDomain ? "EKError" : ns.domain) \(ns.code)"
        }
    }

    /// The reminder's due date as a new store reads it from Reminders' data: not this
    /// store's copy of what was written. Nil when the reminder can't be read; `.some(nil)`
    /// when it has no due date.
    static func freshDue(of reminder: EKReminder) -> DateComponents?? {
        let fresh = EKEventStore()
        guard let read = fresh.calendarItem(withIdentifier: reminder.calendarItemIdentifier) as? EKReminder else { return nil }
        return .some(read.dueDateComponents)
    }
}
