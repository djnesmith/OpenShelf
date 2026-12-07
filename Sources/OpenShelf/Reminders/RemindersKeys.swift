import Foundation

/// Single keys for Reminders (ROADMAP I6), as pure rules: which key does what, the `g` and
/// `*` prefixes, and when a key must go to Reminders untouched. The menu titles are Reminders 7.0's own
/// (MainMenu.nib; Check Reminders, 2026-12-07).
enum RemindersKeys {
    enum Action: Equatable, Sendable {
        case next, previous, firstReminder, lastReminder
        case complete, delete, dueDate, clearDueDate, newReminder, undo, showKeys
        case flag, urgent, info, addTag, indent, outdent, search
        /// Edit › Priority › this item.
        case priority(String)
        /// v and l: a picker of Edit › List's lists.
        case moveToList
        /// g l: a picker of the sidebar's lists.
        case goToList
        /// View › Go To › this item.
        case goTo(String)
        case selectAll, selectNone
    }

    enum Outcome: Equatable, Sendable {
        /// Not ours: the key goes to Reminders.
        case pass
        /// g or *: waits for the next key.
        case prefix(Character)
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
        // The rest of Mail's keys, and David's extras (2026-12-07): ! urgent, 0-3 priority,
        // # tag, > and < indent and outdent.
        "G": .lastReminder,
        "s": .flag, "!": .urgent, "o": .info, "/": .search,
        "v": .moveToList, "l": .moveToList,
        "0": .priority("None"), "1": .priority("Low"), "2": .priority("Medium"), "3": .priority("High"),
        "#": .addTag, ">": .indent, "<": .outdent,
    ]

    /// After g: View › Go To's items (Check Reminders, all six looks: Today ⌘1 … Assigned
    /// to Me ⌘7), g l a list by name, g g the first reminder.
    static let afterG: [Character: Action] = [
        "t": .goTo("Today"), "s": .goTo("Scheduled"), "a": .goTo("All"), "f": .goTo("Flagged"),
        "u": .goTo("Urgent"), "c": .goTo("Completed"), "A": .goTo("Assigned to Me"),
        "l": .goToList, "g": .firstReminder,
    ]

    static let afterStar: [Character: Action] = ["a": .selectAll, "n": .selectNone]

    /// How long a prefix waits for its second key, as in Mail.
    static let prefixTimeout: TimeInterval = MailKeys.prefixTimeout

    static let escape: Character = "\u{1b}"

    static func outcome(for key: Character, pending: Character? = nil) -> Outcome {
        switch pending {
        case "g": return afterG[key].map(Outcome.act) ?? .pass
        case "*": return afterStar[key].map(Outcome.act) ?? .pass
        default: break
        }
        if key == "g" || key == "*" { return .prefix(key) }
        return single[key].map(Outcome.act) ?? .pass
    }

    // MARK: Menu items

    static let complete = ["Edit", "Mark as Completed"]
    static let delete = ["Edit", "Delete"]
    static let dueDateMenu = ["Edit", "Mark Due Date As"]
    /// File › New Reminder ⌘N, on in all six looks of Check Reminders.
    static let newReminder = ["File", "New Reminder"]
    static let goToMenu = ["View", "Go To"]
    static let priorityMenu = ["Edit", "Priority"]
    static let listMenu = ["Edit", "List"]
    static let addTag = ["Edit", "Tags", "Add Tag…"]
    static let indent = ["Edit", "Indent Reminder"]
    static let outdent = ["Edit", "Outdent Reminder"]
    static let search = ["Edit", "Search"]
    static let selectAll = ["Edit", "Select All"]
    /// File's ⌘I item: 18 characters and on with a reminder selected (looks 1, 2, 5, 6);
    /// RemindersUICore's only 18-character "Show … Info" for a reminder. Not yet seen by
    /// name.
    static let info = ["File", "Show Reminder Info"]
    /// Toggles: each item's other title once it is set (RemindersUICore Localizable.strings
    /// "Unflag", "Remove Urgent Alarm", "Remove Urgent Alarms"). The first one there is
    /// pressed.
    static let flagToggle = [["Edit", "Flag"], ["Edit", "Unflag"]]
    static let urgentToggle = [["Edit", "Mark as Urgent"], ["Edit", "Remove Urgent Alarm"], ["Edit", "Remove Urgent Alarms"]]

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
        switch action {
        case .complete, .delete, .dueDate, .clearDueDate, .flag, .urgent, .info, .addTag, .indent, .outdent, .priority, .moveToList: true
        default: false
        }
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

    // MARK: b with a typed date (the QuickBar route, Check Reminders look 9)

    /// Whether the typed text names a time of day: a clock time ("2pm", "14:30", "noon"),
    /// a part of the day ("tonight", "tomorrow morning"), or minutes or hours from now
    /// ("5", "2h", "in 3 hours"). Otherwise only the day is written: the Time field is left
    /// as it is (a time the reminder had is kept; none stays none). Mail's parser fills in
    /// 7am, which is dropped then.
    static func typedTime(_ text: String) -> Bool {
        let typed = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let clock = #"\d\s*(am|pm)\b|\d:\d|\bnoon\b|\bmidnight\b|\bmorning\b|\bafternoon\b|\bevening\b|\btonight\b|\bnight\b"#
        if typed.range(of: clock, options: .regularExpression) != nil { return true }
        let hoursOrMinutes = #"^(in )?(\d+|a|an|one|two|three|four|five|six|seven|eight|nine|ten)\s*(m|min|mins|minute|minutes|h|hr|hrs|hour|hours)?( from now)?$"#
        return typed.range(of: hoursOrMinutes, options: .regularExpression) != nil
    }

    /// Why a typed due date isn't set, or nil to go on: exactly one reminder selected, the
    /// same row as when the prompt opened.
    static func typedDueDateRefusal(selected: Int, sameRow: Bool) -> String? {
        guard selected > 0 else { return "Select a reminder first" }
        guard selected == 1 else { return "One reminder at a time for a typed date" }
        guard sameRow else { return "The selection changed" }
        return nil
    }

    /// Reminders' undo names for a due date or time change (RemindersUICore
    /// DUE_DATE_CHANGE_UNDO_ACTION, DUE_DATE_TIME_CHANGE_UNDO_ACTION): the only Undo pressed
    /// after a half-done typed date.
    static let dueDateUndoTitles: Set<String> = ["Undo Due Date Change", "Undo Time Change"]

    /// The QuickBar's fields (Check Reminders looks 3, 5, 6, 9): Date is a text field that
    /// can be set and confirmed; Time is a group whose child text field can.
    static let quickBarDateID = "RemindersList.QuickBar.ID.Date"
    static let quickBarTimeID = "RemindersList.QuickBar.ID.Time"
    /// The longest the cursor may stay in the reminder's title (where David's typing would
    /// go): past it, nothing more is written and the list gets the keyboard back.
    /// How long the row is read again for, after the list has the keyboard back: the save
    /// and the redraw land late.
    static let typedDueDateReadBack: Duration = .milliseconds(1500)
    static let typedDueDateCap: Duration = .milliseconds(1500)

    /// The text written into the Date field: the medium date style in David's locale
    /// ("Dec 12, 2026"). Month as a word and the year written out: no day-month order to
    /// guess and no year to infer, which is what a date field's parser reads most surely.
    static func fieldDate(_ date: Date, calendar: Calendar, locale: Locale = .current) -> String {
        formatter(calendar: calendar, locale: locale, date: .medium, time: .none).string(from: date)
    }

    /// The text written into the Time field: the short time style ("2:00 PM"), the form the
    /// field shows (look 9: 7 characters).
    static func fieldTime(_ date: Date, calendar: Calendar, locale: Locale = .current) -> String {
        formatter(calendar: calendar, locale: locale, date: .none, time: .short).string(from: date)
    }

    /// The day the Date field shows after a change: "Today", "Tomorrow", "Yesterday", or a
    /// date in a usual style, with or without a weekday or year. Nil when it can't be read:
    /// never a guess.
    static func shownDay(_ text: String, now: Date, calendar: Calendar, locale: Locale = .current) -> DateComponents? {
        let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let today = calendar.startOfDay(for: now)
        let relative = ["today": 0, "tomorrow": 1, "yesterday": -1]
        if let days = relative[shown.lowercased()], let day = calendar.date(byAdding: .day, value: days, to: today) {
            return calendar.dateComponents([.year, .month, .day], from: day)
        }
        for style in [DateFormatter.Style.medium, .short, .long, .full] {
            if let date = formatter(calendar: calendar, locale: locale, date: style, time: .none).date(from: shown) {
                return calendar.dateComponents([.year, .month, .day], from: date)
            }
        }
        // No year shown ("Fri, Dec 12", "Dec 12"): this year's, or next year's once it has passed.
        for template in ["EEEMMMd", "MMMd", "EEEEMMMMd", "MMMMd"] {
            let parse = DateFormatter()
            parse.calendar = calendar
            parse.timeZone = calendar.timeZone
            parse.locale = locale
            parse.dateFormat = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: locale)
            guard let date = parse.date(from: shown) else { continue }
            var parts = calendar.dateComponents([.month, .day], from: date)
            parts.year = calendar.component(.year, from: now)
            if let thisYear = calendar.date(from: parts), thisYear < today { parts.year! += 1 }
            return parts
        }
        return nil
    }

    /// The hour and minute the Time field shows; nil when it can't be read.
    static func shownTime(_ text: String, calendar: Calendar, locale: Locale = .current) -> DateComponents? {
        let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let date = formatter(calendar: calendar, locale: locale, date: .none, time: .short).date(from: shown) else { return nil }
        return calendar.dateComponents([.hour, .minute], from: date)
    }

    private static func formatter(calendar: Calendar, locale: Locale, date: DateFormatter.Style, time: DateFormatter.Style) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateStyle = date
        formatter.timeStyle = time
        return formatter
    }

    /// Whether `text` is a weekday name ("Friday", "Fri") for `date`, a day 1 to 6 days
    /// ahead: how a date field may show this week's days.
    static func weekdayShown(_ text: String, is date: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> Bool {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        guard (1...6).contains(days) else { return false }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let index = calendar.component(.weekday, from: date) - 1
        let names = [formatter.weekdaySymbols, formatter.shortWeekdaySymbols, formatter.standaloneWeekdaySymbols].compactMap { $0?[index].lowercased() }
        return names.contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Whether the reminder's row, out of editing, shows the due date asked for. The row's
    /// due line is Reminders' own rendering (looks 7 and 9: e.g. 17 characters for
    /// "Tomorrow, 9:00 AM"), never the text OpenShelf wrote. Read as a day, then a time,
    /// split at commas (a day may hold one: "Dec 12, 2026"). The day must match; with a
    /// typed time the time must too. Anything unread is a mismatch.
    static func rowShowsDue(_ line: String?, date: Date, setsTime: Bool, now: Date, calendar: Calendar, locale: Locale = .current) -> Bool {
        guard let line else { return false }
        let parts = line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let wanted = calendar.dateComponents([.year, .month, .day], from: date)
        for split in stride(from: parts.count, through: 1, by: -1) {
            let dayText = parts[0..<split].joined(separator: ", ")
            let dayMatches = shownDay(dayText, now: now, calendar: calendar, locale: locale) == wanted
                || weekdayShown(dayText, is: date, now: now, calendar: calendar, locale: locale)
            guard dayMatches else { continue }
            guard setsTime else { return true }
            let wantedTime = calendar.dateComponents([.hour, .minute], from: date)
            return parts[split...].contains { shownTime($0, calendar: calendar, locale: locale) == wantedTime }
        }
        return false
    }

    /// A due line's shape for keys.log, with no value in it: letters become "a", digits
    /// "9" ("Today, 9:00 AM" → "aaaaa, 9:99 aa").
    static func dueLineShape(_ line: String) -> String {
        String(line.map { $0.isLetter ? "a" : $0.isNumber ? "9" : $0 })
    }

    /// How the toast says the due date: "Fri, Dec 12 at 2:00 PM", or "Fri, Dec 12" for a day.
    static func describeDue(_ date: Date, setsTime: Bool, calendar: Calendar) -> String {
        let full = SnoozeTime.describe(date, calendar: calendar)
        return setsTime ? full : full.components(separatedBy: " at ")[0]
    }

    /// How many times Edit › Undo may be pressed after a mismatch: once per write Reminders
    /// took, and only when Undo names a due date change now but didn't before OpenShelf
    /// wrote (otherwise an earlier change of David's can't be told from ours).
    static func undoCount(writes: Int, undoBefore: String?, undoNow: String?) -> Int {
        guard writes > 0, undoBefore.map(dueDateUndoTitles.contains) != true, undoNow.map(dueDateUndoTitles.contains) == true else { return 0 }
        return min(writes, 2)
    }

    /// What a typed-date run came to.
    struct TypedDueDateRun: Equatable {
        var dateBarShown = true
        /// Date and Time writes Reminders accepted (set and confirmed).
        var writes = 0
        var dialog = false
        var outOfTime = false
        /// A time was typed but Reminders showed no Time field to put it in.
        var noTimeField = false
        /// After the write, no row in the list has the reminder's title: it left the list
        /// shown (a Today list and a date that isn't today), so its due line can't be read.
        var leftList = false
        /// After the write, Edit › Undo names a due date or time change, and didn't before.
        var ourUndo = false
        /// A time was typed: both Date and Time must be written.
        var setsTime = false
        var landed = false
        var focusBack = true
        var undone = 0
        /// Undo already named a due date change before OpenShelf wrote.
        var undoAmbiguous = false
    }

    /// Set, in a list it no longer belongs to: no row has its title now, every write
    /// landed, and Undo names our change.
    static func movedOut(_ run: TypedDueDateRun) -> Bool {
        run.leftList && run.ourUndo && !run.undoAmbiguous && run.writes == (run.setsTime ? 2 : 1)
    }

    static func typedDueDateOutcome(_ run: TypedDueDateRun, when: String) -> TypedDueDateResult {
        let cursor = run.focusBack ? "" : "; the cursor is still in the reminder"
        if run.dialog { return .waiting }
        if !run.dateBarShown { return .notSet("Reminders' date bar didn't show" + cursor) }
        if run.writes == 0 { return .notSet((run.outOfTime ? "Out of time" : "Reminders didn't take the date") + cursor) }
        if run.landed { return .set(when, focusBack: run.focusBack) }
        // David (2026-12-07): "Due Date changes should work in any list". A reminder that
        // left the list shown can't be read back; every write landed and Undo names ours,
        // so it is set, and the toast says where it went.
        if movedOut(run) {
            return .set(when + " · moved out of this list", focusBack: run.focusBack)
        }
        let what = run.leftList ? "The reminder left this list, so its date couldn't be checked"
            : run.noTimeField ? "Reminders' time field didn't show"
            : run.outOfTime ? "Out of time" : "Reminders didn't show the date typed"
        if run.undone > 0 { return .halfDone(what + cursor, undone: true) }
        return .halfDone(what + (run.undoAmbiguous ? "; not undone: an earlier date change is on Undo" : "") + cursor, undone: false)
    }

    enum TypedDueDateResult: Equatable {
        /// Set and read back; `focusBack`: the reminder list has the keyboard again.
        case set(String, focusBack: Bool)
        /// Nothing in Reminders changed.
        case notSet(String)
        /// A step failed after a change; `undone`: Edit › Undo took it back.
        case halfDone(String, undone: Bool)
        /// A Reminders dialog came up (a repeating reminder): David answers it.
        case waiting
    }

    /// The keys.log line for a result: what happened, never the date.
    static func logLine(_ result: TypedDueDateResult) -> String {
        switch result {
        case .set(_, let focusBack): "set\(focusBack ? "" : ", list doesn't have the keyboard")"
        case .notSet(let reason): "not set: \(reason)"
        case .halfDone(let what, let undone): "half done: \(what)\(undone ? ", undone" : ", not undone")"
        case .waiting: "a Reminders dialog is up; nothing more written"
        }
    }

    /// The toast after a typed date: title and subtitle.
    static func typedDueDateToast(_ result: TypedDueDateResult) -> (String, String?) {
        switch result {
        case .set(let when, focusBack: true): ("Due Date: \(when)", nil)
        case .set(let when, focusBack: false): ("Due Date: \(when)", "The cursor is still in the reminder: click the list before typing keys")
        case .notSet(let reason): ("Due Date not set", reason)
        case .halfDone(let what, undone: true): ("Due Date not set", "\(what); undone")
        case .halfDone(let what, undone: false): ("Due Date may have changed", "\(what); check the reminder (⌘Z may undo it)")
        case .waiting: ("Reminders is asking about this reminder", "Answer it there; OpenShelf wrote nothing more")
        }
    }

    // MARK: v, l and g l

    /// The lists a picker offers, from menu item or sidebar titles: no blanks, each once.
    /// The picker sorts them by name.
    static func listNames(_ titles: [String]) -> [String] {
        var seen: Set<String> = []
        return titles.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0).inserted }
    }

    /// Whether `name` is among `titles` more than once: such a list can't be told apart by
    /// its title, so it is never pressed.
    static func isRepeated(_ name: String, in titles: [String]) -> Bool {
        titles.filter { $0 == name }.count > 1
    }

    /// A list as the picker's row: the name is the whole path, its slashes escaped, so a
    /// list called "Home/Work" stays one name.
    static func pickerRow(_ name: String) -> MailFiling.Mailbox {
        MailFiling.Mailbox(account: "", path: name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "/", with: "\\/"))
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
        ("j / k  or  ⌃N / ⌃P", "next / previous reminder"), ("g g  /  G", "first / last reminder"),
        ("g t  g s  g a  g f", "Today, Scheduled, All, Flagged"),
        ("g u  g c  g A", "Urgent, Completed, Assigned to Me"), ("g l", "go to a list"),
        ("e", "complete"),
        ("x", "delete (Reminders asks about repeating reminders)"),
        ("b", "Due Date: ⌘1 Today, ⌘2 Tomorrow, ⌘3 This Weekend, ⌘4 Next Week"),
        ("⇧B", "clear the due date"),
        ("s", "flag / unflag"), ("!", "urgent / not urgent"), ("0 1 2 3", "priority none, low, medium, high"),
        ("#", "add a tag"), ("> / <", "indent / outdent"),
        ("v  or  l", "move to a list"), ("o", "info"), ("/", "search"), ("c", "new reminder"),
        ("u  or  z", "undo"),
        ("* a", "select all"), ("* n", "select none"),
        ("Esc", "select none (several selected); from the sidebar, back to the list"),
        ("?", "this list"),
    ]
}
