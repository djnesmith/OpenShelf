import Foundation

/// Single keys for Reminders (ROADMAP I6, slice 1), as pure rules: which key does what, and
/// when a key must go to Reminders untouched. The menu titles are Reminders 7.0's own
/// (MainMenu.nib; Check Reminders, 2026-12-07).
enum RemindersKeys {
    enum Action: Equatable, Sendable {
        case next, previous, complete, delete, dueDate, clearDueDate, newReminder, undo, showKeys
    }

    enum Outcome: Equatable, Sendable {
        /// Not ours: the key goes to Reminders.
        case pass
        case act(Action)
    }

    /// David's set (2026-12-07): x deletes, e completes, b the Due Date prompt (never
    /// "snooze"), ⇧B clears the due date, c a new reminder (David, 2026-12-07: "like c for
    /// compose"); the rest as in Mail.
    static let single: [Character: Action] = [
        "j": .next, "k": .previous,
        "e": .complete, "x": .delete,
        "b": .dueDate, "B": .clearDueDate,
        "c": .newReminder,
        "u": .undo, "z": .undo,
        "?": .showKeys,
    ]

    static let escape: Character = "\u{1b}"

    static func outcome(for key: Character) -> Outcome {
        single[key].map(Outcome.act) ?? .pass
    }

    // MARK: Menu items

    static let complete = ["Edit", "Mark as Completed"]
    static let delete = ["Edit", "Delete"]
    static let dueDateMenu = ["Edit", "Mark Due Date As"]
    /// File › New Reminder ⌘N, on in all six looks of Check Reminders.
    static let newReminder = ["File", "New Reminder"]

    /// Edit › Mark Due Date As's items: ⌘1 to ⌘4 in the Due Date prompt. A typed time is
    /// read by Mail's snooze parser, but setting it needs a route not yet seen (the Info
    /// popover).
    static let duePresets = ["Today", "Tomorrow", "This Weekend", "Next Week"]
    static let clearDue = "None"

    /// Undo's title right after a delete (RemindersUICore `DELETE_REMINDER_UNDO_ACTION`, and
    /// Check Reminders look 1). Once editing starts it is plain "Undo", off.
    static let deleteUndoTitle = "Undo Delete Reminder"

    // MARK: When a key is taken

    /// What the key rule reads from Reminders.
    struct Focus: Equatable {
        /// Reminders has the keyboard (no panel of another app over it).
        var hasKeyboard: Bool
        /// The app's focused element's role.
        var role: String?
        var isEditable: Bool
        /// The focused element is the reminders outline (its rows hold
        /// TTRMRemindersListCellView), not the sidebar's.
        var isReminderList: Bool
        /// The focused element is the sidebar's outline (its rows hold TTRMAccountsLists…).
        var isSidebar: Bool = false
        /// The focused window is a standard window (not a dialog).
        var windowIsStandard: Bool
        /// A sheet or popover is up (a delete warning, the Info popover).
        var hasSheetOrPopover: Bool
        /// Rows selected in the focused outline.
        var selectedCount: Int = 0
    }

    /// Why a key goes to Reminders, or nil when it is taken. Taken only while the reminders
    /// outline itself has the keyboard: typing in a title or notes moves focus to a text
    /// field (Check Reminders look 3), and a Reminders dialog or popover takes it too.
    /// Anything unread passes.
    static func refusal(_ focus: Focus?, modifiers: MailKeys.Modifiers) -> String? {
        guard let focus else { return "focus can't be read" }
        guard focus.hasKeyboard else { return "Reminders doesn't have the keyboard" }
        guard modifiers.isEmpty || modifiers == .shift else { return "a modifier is held" }
        guard !focus.hasSheetOrPopover else { return "a sheet or popover is up" }
        guard focus.windowIsStandard else { return "the window isn't a standard window" }
        guard !focus.isEditable else { return "focus is editable" }
        guard focus.role == "AXOutline" else { return "focus is \(focus.role ?? "nothing"), not the reminder list" }
        guard focus.isReminderList else { return focus.isSidebar ? "focus is the sidebar" : "focus is not the reminder list" }
        return nil
    }

    /// Keys that act on the selected reminders. With none selected, Reminders turns their
    /// menu items off or hides them (Check Reminders look 4), so the key says "Nothing
    /// selected" instead of naming a missing item.
    static func needsSelection(_ action: Action) -> Bool {
        [.complete, .delete, .dueDate, .clearDueDate].contains(action)
    }

    /// A held key repeats: only j and k repeat; any other key's repeats do nothing, so a
    /// held x never deletes the next reminder.
    static func repeats(_ action: Action) -> Bool {
        action == .next || action == .previous
    }

    enum EscapePlan: Equatable { case pass, focusList, clearSelection }

    /// Esc: in the reminder list with several selected, select none; in the sidebar, give
    /// the reminder list the keyboard. Anything else (typing, a dialog, a popover, one
    /// selected) is Reminders' Esc.
    static func escapePlan(_ focus: Focus?, modifiers: MailKeys.Modifiers) -> EscapePlan {
        guard let focus, focus.hasKeyboard, modifiers.isEmpty, !focus.hasSheetOrPopover, focus.windowIsStandard,
              !focus.isEditable, focus.role == "AXOutline" else { return .pass }
        if focus.isReminderList { return focus.selectedCount > 1 ? .clearSelection : .pass }
        return focus.isSidebar ? .focusList : .pass
    }

    // MARK: j and k

    /// The row j or k lands on: the next reminder row in that direction, skipping header
    /// rows and the empty new-reminder row; with none selected, the first (j) or last (k)
    /// reminder. Nil: nowhere to go.
    static func targetRow(current: Int?, step: Int, count: Int, isReminder: (Int) -> Bool) -> Int? {
        guard count > 0 else { return nil }
        var index = current.map { $0 + step } ?? (step > 0 ? 0 : count - 1)
        while index >= 0, index < count {
            if isReminder(index) { return index }
            index += step > 0 ? 1 : -1
        }
        return nil
    }

    // MARK: x

    enum DeleteResult: Equatable {
        /// The selected rows left; `undo`: Undo reads "Undo Delete Reminder".
        case deleted(undo: Bool)
        /// A Reminders dialog is up (a repeating reminder, subtasks): David answers it.
        case waiting
        /// Nothing seen yet.
        case notYet
    }

    /// What a delete came to, from the reminder list before and after. Deleted only when
    /// none of the rows selected before is in the list now, and the list lost at least that
    /// many rows (a reminder with subtasks shown takes their rows too). `rowsAfter` and
    /// `selectedGone` are nil when the list couldn't be read: never a claim then.
    static func deleteResult(rowsBefore: Int, selectedBefore: Int, rowsAfter: Int?, selectedGone: Bool?, dialogUp: Bool, undoTitle: String?) -> DeleteResult {
        if dialogUp { return .waiting }
        guard selectedBefore > 0, let rowsAfter, selectedGone == true, rowsAfter <= rowsBefore - selectedBefore else { return .notYet }
        return .deleted(undo: undoTitle == deleteUndoTitle)
    }

    /// The toast after x; nil says nothing (a dialog is up: no claim).
    static func deleteToast(_ result: DeleteResult) -> String? {
        switch result {
        case .deleted(undo: true): "Deleted · u to undo"
        case .deleted(undo: false): "Deleted"
        case .waiting: nil
        case .notYet: "Not sure it was deleted"
        }
    }

    // MARK: ?

    static var helpText: String {
        let width = help.map(\.0.count).max() ?? 0
        return help.map { $0.0.padding(toLength: width + 3, withPad: " ", startingAt: 0) + $0.1 }.joined(separator: "\n")
            + "\n\nAny key closes this."
    }

    static let help: [(String, String)] = [
        ("j / k  or  ⌃N / ⌃P", "next / previous reminder"),
        ("e", "complete"),
        ("x", "delete (Reminders asks about repeating reminders)"),
        ("b", "Due Date: ⌘1 Today, ⌘2 Tomorrow, ⌘3 This Weekend, ⌘4 Next Week"),
        ("⇧B", "clear the due date"),
        ("u  or  z", "undo"), ("c", "new reminder"),
        ("Esc", "select none (several selected); from the sidebar, back to the list"),
        ("?", "this list"),
    ]
}
