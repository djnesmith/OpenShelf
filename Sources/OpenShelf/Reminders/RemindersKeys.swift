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
        /// ⌘J and ⌘K: the next or previous of the sidebar's lists.
        case nextList, previousList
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

    // MARK: ⌘J and ⌘K

    /// ⌘J and ⌘K (David, 2026-12-23: "i want to move through the lists up and down with
    /// command k and command j"). `commandOnly`: ⌘ and no other modifier but Caps Lock or fn.
    static func commandAction(_ key: Character, commandOnly: Bool) -> Action? {
        guard commandOnly else { return nil }
        switch key {
        case "j", "J": return .nextList
        case "k", "K": return .previousList
        default: return nil
        }
    }

    enum ListKeyPlan: Equatable {
        case act
        /// Reminders gets the key.
        case pass(String)
        /// Taken, and nothing done.
        case drop(String)
    }

    /// What ⌘J or ⌘K does. Reminders' own ⌘K is Edit › Mark Due Date As › This Weekend, so
    /// a ⌘K let through can change a reminder's date (David, 2026-12-23, asked whether it may
    /// stop meaning that in the list: "yes"). It is let through only when a place that should
    /// have it was seen: a text field, a sheet or popover, a dialog, another app. Anything
    /// unread, and focus anywhere else, is dropped.
    static func listKeyPlan(_ focus: Focus?) -> ListKeyPlan {
        guard let focus, let role = focus.role else { return .drop("focus can't be read") }
        if focus.isEditable || MailKeys.textRoles.contains(role) { return .pass("focus is a text field") }
        if role == "AXPopover" || role == "AXSheet" { return .pass("a sheet or popover is up") }
        guard !focus.isUnread else { return .drop("Reminders can't be read") }
        guard focus.hasKeyboard else { return .pass("Reminders doesn't have the keyboard") }
        guard !focus.hasSheetOrPopover else { return .pass("a sheet or popover is up") }
        guard focus.windowIsStandard else { return .pass("the window isn't a standard window") }
        guard role == "AXOutline" || role == "AXWindow" else { return .drop("focus is \(role), not a list or the window") }
        // The window has the keyboard, not the title, but its reminder still looks edited.
        if role == "AXWindow", focus.windowListEditing { return .drop("a reminder is being edited") }
        return .act
    }

    /// The cell of one of David's lists in the sidebar, shared and custom smart lists too
    /// (Check Reminders, every look). Account headings, groups, Recently Deleted and Tags
    /// have other cells; the Today, Scheduled … tiles are one row with none.
    static let listCell = "TTRMAccountsListsTableCellView"

    /// The sidebar row ⌘J (`step` 1) or ⌘K (-1) goes to: the next list that way, wrapping at
    /// the ends as Mail's folders do; from no selected row (a tile is shown) the first or
    /// last. Nil: no list. The same row: it is the only one.
    static func listRow(current: Int?, step: Int, count: Int, isList: (Int) -> Bool) -> Int? {
        targetRow(current: current, step: step, count: count, isReminder: isList)
            ?? targetRow(current: nil, step: step, count: count, isReminder: isList)
    }

    enum ListMove: Equatable {
        case go(Int)
        case onlyList
        /// Why, for keys.log and for the toast.
        case refused(String, toast: String)
    }

    /// Where ⌘J or ⌘K goes from the sidebar's selection: `selected` rows (nil: unread), the
    /// first of them at `current` (nil: not among the rows read). Never a guess.
    static func listMove(selected: Int?, current: Int?, step: Int, count: Int, isList: (Int) -> Bool) -> ListMove {
        guard let selected else { return .refused("the sidebar's selection can't be read", toast: "Reminders' sidebar can't be read") }
        guard selected == 0 || current != nil else {
            return .refused("the selected row isn't among the sidebar's rows", toast: "Reminders' sidebar can't be read")
        }
        guard let row = listRow(current: current, step: step, count: count, isList: isList) else {
            return .refused("no row of \(count) in the sidebar reads as a list", toast: "The sidebar shows no lists")
        }
        return row == current ? .onlyList : .go(row)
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
        /// Its subrole: "AXSearchField" for a search field.
        var subrole: String? = nil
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
        /// With the window itself focused: rows selected in its reminder list, and whether one
        /// of them is being edited (its QuickBar shows).
        var windowListSelected: Int = 0
        var windowListEditing: Bool = false
        /// The window's reminder list was found but its selection can't be read: keys pass.
        var windowListUnread: Bool = false
        /// `hasKeyboard`, `windowIsStandard` or `hasSheetOrPopover` couldn't be read and holds
        /// the value that lets a key pass.
        var isUnread: Bool = false

        /// Takes the three reads in; nil is one that failed.
        mutating func setReads(keyboard: Bool?, windowSubrole: String?, sheetOrPopover: Bool?) {
            hasKeyboard = keyboard ?? false
            windowIsStandard = windowSubrole == "AXStandardWindow"
            hasSheetOrPopover = sheetOrPopover ?? true
            isUnread = keyboard == nil || windowSubrole == nil || sheetOrPopover == nil
        }
    }

    /// Why a key goes to Reminders, or nil when it is taken. Taken while the reminders
    /// outline has the keyboard, or the window itself has it with a reminder selected in its
    /// list and none being edited: typing in a title or notes moves focus to a text
    /// field (Check Reminders look 3), and a Reminders dialog or popover takes it too.
    /// Anything unread passes. `undoWaiting`: u or z (and g with Go To, `takenOffTheList`)
    /// while a typed date can still be undone is taken on any outline, the sidebar's or one
    /// Reminders emptied when the date moved the reminder out of it (David, 2026-12-08, Today: "it disappeared ... when i hit u it
    /// didn't come back"; keys.log: "focus is not the reminder list").
    /// `landing`: after Go To or g l, while OpenShelf waits for the new list, Reminders has
    /// focus on its window; a key that waits for the list (`waitsForLanding`) is taken there
    /// too, never sent to Reminders, and run once the list has landed if focus is on it.
    /// `goesToList`: g and the g lists (`goesToList(_:)`) need no reminder, so they are taken
    /// in an empty list too, on its outline or on the window, where Reminders leaves focus
    /// (David, 2026-12-23: "when i am in a list that is empty g l does not work"; keys.log
    /// 19:10:30Z: "focus is AXWindow, not the reminder list"), and on the sidebar (asked
    /// whether g should start a command there, not a list's name: "yes").
    static func refusal(_ focus: Focus?, modifiers: MailKeys.Modifiers, undoWaiting: Bool = false, landing: Bool = false, goesToList: Bool = false) -> String? {
        guard let focus else { return "focus can't be read" }
        guard focus.hasKeyboard else { return "Reminders doesn't have the keyboard" }
        guard modifiers.isEmpty || modifiers == .shift else { return "a modifier is held" }
        guard !focus.hasSheetOrPopover else { return "a sheet or popover is up" }
        guard focus.windowIsStandard else { return "the window isn't a standard window" }
        guard !focus.isEditable else { return "focus is editable" }
        if landing, focus.role == "AXWindow" { return nil }
        // Focus on the window itself (after Command-Tab back, an Undo, a Go To that didn't
        // land) stays there until a click (keys.log, 2026-12-14). With a reminder selected in
        // its list the key is taken and the list gets the keyboard (`listIfStillAllowed`).
        // Typing never reaches here: a title, notes or search has a text field focused.
        if focus.role == "AXWindow", focus.windowListUnread { return "the window's reminder list can't be read" }
        if focus.role == "AXWindow", focus.windowListSelected > 0 {
            return focus.windowListEditing ? "a reminder is being edited" : nil
        }
        if goesToList, focus.role == "AXWindow" || focus.role == "AXOutline" { return nil }
        guard focus.role == "AXOutline" else { return "focus is \(focus.role ?? "nothing"), not the reminder list" }
        if undoWaiting { return nil }
        guard focus.isReminderList else { return focus.isSidebar ? "focus is the sidebar" : "focus is not the reminder list" }
        return nil
    }

    /// j or k with no reminder selected, focus on the sidebar or the window itself (after
    /// Command-Tab back, keys.log 2026-12-14 23:12:51Z: "focus is the sidebar", "window list
    /// selected 0"): the key is taken and the first reminder of the list shown is selected
    /// (David, 2026-12-14: "a select first reminder"). Every other key passes there. A title
    /// being typed has a text field focused (Check Reminders look 3), not the sidebar or the
    /// window; a list rename and notes are taken to be the same (not looked at). Typing a
    /// list's name in the sidebar is kept apart by `typeSelectPause`.
    static func selectsFirstReminder(_ focus: Focus?, modifiers: MailKeys.Modifiers, key: Character) -> Bool {
        guard key == "j" || key == "k", modifiers.isEmpty, let focus, focus.hasKeyboard, !focus.hasSheetOrPopover,
              focus.windowIsStandard, !focus.isEditable else { return false }
        let outsideTheList = focus.role == "AXWindow" || (focus.role == "AXOutline" && focus.isSidebar)
        return outsideTheList && focus.windowListSelected == 0 && !focus.windowListUnread
    }

    /// The sidebar selects a list by its typed name (type-to-select, AppKit's default for an
    /// outline; not checked in Reminders). A j or k within this long of a key that went to
    /// Reminders is part of a name and passes; and after j or k has selected the first
    /// reminder, any other key within this long passes, so "keep" can't complete it with
    /// its e. A g in the sidebar passes the same way. Seconds.
    static let typeSelectPause: TimeInterval = 1

    /// Keys that act on the selected reminders. With none selected, Reminders turns their
    /// menu items off or hides them (Check Reminders look 4), so the key says "Nothing
    /// selected" instead of naming a missing item.
    static func needsSelection(_ action: Action) -> Bool {
        switch action {
        case .complete, .delete, .dueDate, .clearDueDate, .flag, .urgent, .info, .addTag, .indent, .outdent, .priority, .moveToList: true
        default: false
        }
    }

    /// A held key repeats: only j and k repeat (⌘J and ⌘K: `takesListKey`); any other key's repeats do nothing, so a
    /// held x never deletes the next reminder.
    static func repeats(_ action: Action) -> Bool {
        action == .next || action == .previous
    }

    enum EscapePlan: Equatable {
        case pass, focusList, clearSelection
        /// In the search field: the Esc goes on to Reminders, which clears the search and
        /// keeps focus there (David's hands, 2026-12-08); then the reminder list gets it.
        case leaveSearch
    }

    /// Whether focus is Reminders' toolbar search field: an AXTextField with subrole
    /// AXSearchField (Check Reminders, every look: AXToolbar > AXGroup > AXTextField
    /// AXSearchField; a title field has no subrole, look 3).
    static func isSearchField(_ focus: Focus) -> Bool {
        focus.role == "AXTextField" && focus.subrole == "AXSearchField"
    }

    /// Esc: in the reminder list with several selected, select none; in the sidebar, give
    /// the reminder list the keyboard; in the search field, empty or not, Reminders' Esc
    /// and then the reminder list (David, 2026-12-08: "so you do not need Tab"). Anything
    /// else (typing in another field, a dialog, a popover, one selected) is Reminders' Esc.
    static func escapePlan(_ focus: Focus?, modifiers: MailKeys.Modifiers) -> EscapePlan {
        guard let focus, focus.hasKeyboard, modifiers.isEmpty, !focus.hasSheetOrPopover, focus.windowIsStandard else { return .pass }
        if isSearchField(focus) { return .leaveSearch }
        guard !focus.isEditable, focus.role == "AXOutline" else { return .pass }
        if focus.isReminderList { return focus.selectedCount > 1 ? .clearSelection : .pass }
        return focus.isSidebar ? .focusList : .pass
    }

    // MARK: b with a typed date (EventKit, David's pick 2026-12-07)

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

    /// The day a row's due line shows: "Today", "Tomorrow", "Yesterday", or a date in a
    /// usual style, with or without a weekday or year. Nil when it can't be read: never a
    /// guess.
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

    /// The hour and minute a due line shows; nil when it can't be read.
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
    /// ahead: how a due line may show this week's days.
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

    /// How the toast says the due date: "Fri, Dec 12 at 2:00 PM", or "Fri, Dec 12" for a day.
    static func describeDue(_ date: Date, setsTime: Bool, calendar: Calendar) -> String {
        let full = SnoozeTime.describe(date, calendar: calendar)
        return setsTime ? full : full.components(separatedBy: " at ")[0]
    }

    /// A reminder EventKit found with the selected row's title: only what the match needs.
    struct DueDateCandidate: Equatable {
        var listName: String
        var completed = false
        var repeats = false
        var due: DateComponents?
        var start: DateComponents?
    }

    enum DueDateMatch: Equatable {
        case found(Int)
        case refused(String)
    }

    /// Which reminder with the row's title is the selected one, or why none is written.
    /// Reminders, open and completed, in every list, with that exact title: exactly one,
    /// so a completed row or a smart list named like a list can't point at another one. In
    /// a list (its name is one of `listNames`) it must be in that list. A completed or
    /// repeating reminder is refused (a change through EventKit moves a whole series, with
    /// no question asked). Each of the row's lines that names a day must name the
    /// reminder's due day or start day (a row shows the start date when it has one: David's
    /// row, 2026-12-14); a line that is only a time (Today's rows) must be one of their times.
    static func matchSelected(_ candidates: [DueDateCandidate], listShown: String?, listNames: Set<String>, rowLines: [String],
                              now: Date, calendar: Calendar, locale: Locale = .current) -> DueDateMatch {
        guard !candidates.isEmpty else { return .refused("Reminders' data has no reminder with this title") }
        guard candidates.count == 1 else { return .refused("More than one reminder has this title: set its date in Reminders") }
        let one = candidates[0]
        if let listShown, listNames.contains(listShown), one.listName != listShown {
            return .refused("Reminders' data has no reminder with this title in this list")
        }
        guard !one.completed else { return .refused("This reminder is completed") }
        guard !one.repeats else { return .refused("This reminder repeats: set its date in Reminders") }
        let differ = DueDateMatch.refused(rowDiffers)
        let dates = [one.due, one.start].compactMap { $0 }
        for line in rowLines {
            if lineNamesADay(line, now: now, calendar: calendar, locale: locale) {
                let shown = dates.contains { date in
                    calendar.date(from: DateComponents(year: date.year, month: date.month, day: date.day))
                        .map { rowShowsDue(line, date: $0, setsTime: false, now: now, calendar: calendar, locale: locale) } ?? false
                }
                guard shown else { return differ }
            } else if let time = shownTime(line, calendar: calendar, locale: locale) {
                guard dates.contains(where: { $0.hour == time.hour && ($0.minute ?? 0) == time.minute }) else { return differ }
            }
        }
        return .found(0)
    }

    static let rowDiffers = "The reminder's row and Reminders' data show different dates"

    /// A refused row whose reminder already has the date typed says so (`alreadyHas`): the
    /// date landed on an earlier try (David, 2026-12-14: his second "1 month" was refused
    /// 23 s after the first was set). Otherwise the refusal stands.
    static func rowDiffersResult(_ one: DueDateCandidate, wanted: DateComponents, when: String) -> TypedDueDateResult {
        alreadyHas(one, wanted: wanted, when: when) ?? .notSet(rowDiffers)
    }

    /// Nothing to write when the due date and the start date (if any) are already the one
    /// typed: the window hasn't caught up. Nil when either differs, so it is written.
    static func alreadyHas(_ one: DueDateCandidate, wanted: DateComponents, when: String) -> TypedDueDateResult? {
        guard dueMatches(one.due, wanted), one.start == nil || startMatches(one.start, wanted) else { return nil }
        return .alreadySet(when)
    }

    /// Which of the dates a fresh read got wrong, for keys.log (never the dates); nil when both match.
    static func readBackDiffers(_ read: (due: DateComponents?, start: DateComponents?)?, due: DateComponents?, start: DateComponents?) -> String? {
        guard let read else { return "unread" }
        switch (dueMatches(read.due, due), startMatches(read.start, start)) {
        case (true, true): return nil
        case (false, true): return "due date"
        case (true, false): return "start date"
        case (false, false): return "due and start dates"
        }
    }

    /// Whether a start date is `date`: the same day and time, or, for a day with no time,
    /// that day at 00:00, as EventKit keeps an all-day start (probe, 2026-12-14).
    static func startMatches(_ start: DateComponents?, _ date: DateComponents?) -> Bool {
        if dueMatches(start, date) { return true }
        guard let start, let date, date.hour == nil, start.hour == 0, (start.minute ?? 0) == 0 else { return false }
        return [start.year, start.month, start.day] == [date.year, date.month, date.day]
    }

    /// The start date written with a typed due date: any start date becomes the new due
    /// date, since Reminders' rows show the start date (David, 2026-12-14: "Always move the
    /// start date with the due date": "a would fix it? if so yes"). None stays none,
    /// and is written as none: left out, EventKit adds one equal to the due date (probe,
    /// 2026-12-14).
    static func startWritten(_ start: DateComponents?, newDue: DateComponents) -> DateComponents? {
        start == nil ? nil : newDue
    }

    /// Whether a due line starts with a day ("Today", "Fri, Dec 12", "Friday"): other lines
    /// (a time alone, notes, a location) say nothing about the date.
    static func lineNamesADay(_ line: String, now: Date, calendar: Calendar, locale: Locale = .current) -> Bool {
        let parts = line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let formatter = DateFormatter()
        formatter.locale = locale
        let weekdays = Set([formatter.weekdaySymbols, formatter.shortWeekdaySymbols].compactMap { $0 }.joined().map { $0.lowercased() })
        return (1...parts.count).contains { split in
            let text = parts[0..<split].joined(separator: ", ")
            return shownDay(text, now: now, calendar: calendar, locale: locale) != nil || weekdays.contains(text.lowercased())
        }
    }

    /// The due date written: the typed day, with the typed time in David's time zone (the
    /// time he typed is his clock's); with no time typed, the time the reminder had (if
    /// any) is kept, in its own time zone.
    static func newDue(_ date: Date, setsTime: Bool, old: DateComponents?, calendar: Calendar) -> DateComponents {
        var due = calendar.dateComponents([.year, .month, .day], from: date)
        if setsTime {
            let time = calendar.dateComponents([.hour, .minute], from: date)
            due.hour = time.hour
            due.minute = time.minute
            due.timeZone = calendar.timeZone
        } else if let old, old.hour != nil {
            due.hour = old.hour
            due.minute = old.minute ?? 0
            due.timeZone = old.timeZone
        }
        return due
    }

    /// Whether a due date read back is the one written: year, month, day, hour and minute
    /// (a minute left out with an hour is 0).
    static func dueMatches(_ read: DateComponents?, _ wanted: DateComponents?) -> Bool {
        func fields(_ due: DateComponents?) -> [Int?] { [due?.year, due?.month, due?.day, due?.hour, due?.hour == nil ? nil : due?.minute ?? 0] }
        return (read == nil) == (wanted == nil) && fields(read) == fields(wanted)
    }

    enum TypedDueDateResult: Equatable {
        /// Written and read back.
        case set(String)
        /// Nothing written: Reminders' data already has the date typed.
        case alreadySet(String)
        /// Nothing in Reminders changed.
        case notSet(String)
        /// Written, read back wrong, and the old date put back and read back.
        case restored(String)
        /// Written, and it couldn't be read back or put back.
        case mayHaveChanged(String)
    }

    /// The keys.log line for a result: what happened, never the date.
    static func logLine(_ result: TypedDueDateResult) -> String {
        switch result {
        case .set: "set"
        case .alreadySet: "not written: Reminders' data already has that date; the row hasn't caught up"
        case .notSet(let reason): "not set: \(reason)"
        case .restored(let what): "not set: \(what); the old date is back"
        case .mayHaveChanged(let what): "may have changed: \(what)"
        }
    }

    /// The toast after a typed date: title and subtitle. A set date can be undone with u
    /// (`DueDateUndo`), so the toast says so (David, 2026-12-08).
    static func typedDueDateToast(_ result: TypedDueDateResult) -> (String, String?) {
        switch result {
        case .set(let when): ("Due Date: \(when)", "Type u to undo")
        case .alreadySet(let when): ("Due Date: \(when)", "Already set. Reminders' window hasn't caught up yet")
        case .notSet(let reason): ("Due Date not set", reason)
        case .restored(let what): ("Due Date not set", "\(what); the old date is back")
        case .mayHaveChanged(let what): ("Due Date may have changed", "\(what); check the reminder")
        }
    }

    /// Whether a key ends a typed date's undo window: only keys that change something
    /// (David's pick, 2026-12-08: "Moving around with j, k or g does not"). Moving and
    /// looking keep it: j k, g …, G, * a, * n, ?. Esc and the key that closes help never
    /// reach here and keep it too. / and o open Reminders' search and Info, where things
    /// get changed, so they end it.
    static func endsDueDateUndo(_ action: Action) -> Bool {
        switch action {
        case .next, .previous, .firstReminder, .lastReminder, .goTo, .goToList, .nextList, .previousList, .selectAll, .selectNone, .showKeys, .undo: false
        default: true
        }
    }

    /// The keys that, typed while a list lands, wait for it (David, 2026-12-08: "a j, k or g
    /// typed in the short time after Go To ... must not be lost or sent to Reminders"): the
    /// moves, the g lists and g l. On the window any other key goes to Reminders, as it
    /// would without a landing.
    static func waitsForLanding(_ outcome: Outcome) -> Bool {
        switch outcome {
        case .prefix("g"), .act(.next), .act(.previous), .act(.firstReminder), .act(.lastReminder), .act(.goTo), .act(.goToList): true
        default: false
        }
    }

    /// The keys that go to a list whatever is selected: g, g l and View › Go To's.
    static func goesToList(_ outcome: Outcome) -> Bool {
        switch outcome {
        case .prefix("g"), .act(.goToList), .act(.goTo): true
        default: false
        }
    }

    /// What is taken on any outline while a typed date's undo waits (`refusal`'s
    /// `undoWaiting`): u and z, and g with View › Go To, so g u on an emptied list is still
    /// Go To Urgent, never the undo.
    static func takenOffTheList(_ outcome: Outcome) -> Bool {
        switch outcome {
        case .act(.undo), .prefix("g"), .act(.goTo): true
        default: false
        }
    }

    enum OffListRoute: Equatable {
        case undoTypedDate
        case goTo(String)
        /// Everything else first checks the reminder list still has the keyboard.
        case needsList
    }

    /// How an action taken off the list runs while a typed date's undo waits: u puts the
    /// date back and Go To presses its menu item; neither needs the reminder list.
    static func offListRoute(_ action: Action, undoWaiting: Bool) -> OffListRoute {
        guard undoWaiting else { return .needsList }
        switch action {
        case .undo: return .undoTypedDate
        case .goTo(let name): return .goTo(name)
        default: return .needsList
        }
    }

    /// What u and z need to undo a typed due date: one level, kept in memory only. Reminders'
    /// own Undo doesn't see an EventKit write, so OpenShelf puts the old date back itself.
    struct DueDateUndo: Equatable {
        var reminderID: String
        var old: DateComponents?
        var written: DateComponents
        var setAt: Date
        /// The start date it had, put back with it, and the one written (the same unless moved).
        var oldStart: DateComponents?
        var writtenStart: DateComponents?
    }

    /// How long after a typed date u still undoes it.
    static let dueDateUndoWindow: TimeInterval = 60

    /// Whether u puts the old date back: within the window, whatever is selected now (a new
    /// date can move the reminder out of the list shown, and David may click it in All to
    /// see it). The reminder is found by its EventKit ID, and a date changed since is never
    /// overwritten (`dueDateUndoRefusal`). A key that changes something ends the window
    /// before u is read (`endsDueDateUndo`); moving keys and clicks do not.
    static func undoesDueDate(_ undo: DueDateUndo?, now: Date) -> Bool {
        guard let undo else { return false }
        let since = now.timeIntervalSince(undo.setAt)
        return since >= 0 && since < dueDateUndoWindow
    }

    /// Why the old date is not put back, from the reminder as Reminders' data has it now
    /// (nil when it can't be read); nil when it may be. A date changed since OpenShelf
    /// wrote it is never overwritten.
    static func dueDateUndoRefusal(_ now: DueDateCandidate?, written: DateComponents, writtenStart: DateComponents?) -> String? {
        guard let now else { return "Reminders' data no longer has this reminder" }
        guard dueMatches(now.due, written), startMatches(now.start, writtenStart) else { return "Its date changed since; it is left as it is" }
        guard !now.completed else { return "This reminder is completed" }
        guard !now.repeats else { return "This reminder repeats" }
        return nil
    }

    enum DueDateUndoResult: Equatable {
        /// The old date written and read back.
        case undone(String)
        /// Nothing in Reminders changed.
        case notUndone(String)
        /// Written, and it couldn't be read back as the old date.
        case mayHaveChanged(String)
    }

    /// What an undo's write came to: the save's error, if any, and the old date read back
    /// from a fresh store (nil when it can't be read).
    static func undoResult(saveError: String?, readBack: DateComponents??, old: DateComponents?, calendar: Calendar,
                           startBack: DateComponents??, oldStart: DateComponents?) -> DueDateUndoResult {
        if let saveError { return .notUndone("Reminders didn't take the date (\(saveError))") }
        guard let readBack else { return .mayHaveChanged("The old date couldn't be read back") }
        guard dueMatches(readBack, old) else { return .mayHaveChanged("Reminders kept another date") }
        guard let startBack else { return .mayHaveChanged("The old date couldn't be read back") }
        guard startMatches(startBack, oldStart) else { return .mayHaveChanged("Reminders kept another date") }
        return .undone(describeDue(old, calendar: calendar))
    }

    /// Reminders' Undo title after ⇧B's clear (keys.log, 2026-12-08: pressed at 9:54:55 ET,
    /// 1 s after a clear).
    static let clearUndoTitle = "Undo Due Date Change"

    /// ⇧B's clear, for u: kept in memory from the clear until u, a key that changes
    /// something, or `dueDateUndoWindow`.
    struct ClearUndo: Equatable {
        /// Edit's Undo title just before the clear.
        var before: String?
        var at: Date
        /// `RemindersKeyActions.changingKeys` at the clear: a watch for an older ⇧B stops.
        var keys: Int
        /// Undo has shown the clear.
        var shown = false
        /// A u came before it showed: Undo is pressed once it does.
        var undoWaiting = false
    }

    /// Whether u still acts on ⇧B's clear: within the window, as a typed date.
    static func clearUndoLive(_ clear: ClearUndo?, now: Date) -> Bool {
        guard let clear else { return false }
        let since = now.timeIntervalSince(clear.at)
        return since >= 0 && since < dueDateUndoWindow
    }

    enum ClearCheck: Equatable {
        /// Reminders' Undo doesn't show the clear yet: look again.
        case wait
        case undoable
        case notUndoable
    }

    /// How long ⇧B watches Reminders' Undo for the clear. Reminders renames it late: still
    /// the old title 250 ms after the clear, the clear's title by about 1 s (keys.log).
    static let clearCheckLimit: TimeInterval = 2
    /// When Undo already read the clear's title before it (an earlier date change), its
    /// title can't show the clear arriving: it counts only after this long.
    static let clearSettle: TimeInterval = 1.2

    /// One look at Edit's Undo after ⇧B, `waited` seconds after the clear: undoable once it
    /// reads the clear's title, new or (when it read that before the clear) after
    /// `clearSettle`. Any other title is never the clear: the hint and u agree.
    static func clearCheck(before: String?, after: String?, waited: TimeInterval) -> ClearCheck {
        if after == clearUndoTitle, before != clearUndoTitle || waited >= clearSettle { return .undoable }
        return waited >= clearCheckLimit ? .notUndoable : .wait
    }

    enum ClearOutcome: Equatable {
        /// The toast; `hint` is "Type u to undo".
        case toast(hint: Bool)
        /// u came during the watch and the clear is on Undo: press it.
        case pressUndo
        /// u came during the watch and the clear never showed: Undo isn't pressed.
        case undoNotPressed
    }

    /// What ⇧B's watch does once `clearCheck` has decided.
    static func clearOutcome(_ check: ClearCheck, undoRequested: Bool) -> ClearOutcome {
        guard undoRequested else { return .toast(hint: check == .undoable) }
        return check == .undoable ? .pressUndo : .undoNotPressed
    }

    /// Whether u may press Undo for ⇧B's clear now: only when it reads the clear's title,
    /// so another change (typing, a click) is never undone in its place.
    static func clearUndoRefusal(undoTitle: String?) -> String? {
        undoTitle == clearUndoTitle ? nil : "Reminders' Undo shows another change"
    }

    enum UndoPlan: Equatable {
        /// A typed date is still being written: say to wait.
        case waitForTypedDate
        /// ⇧B's clear hasn't shown on Undo yet: press it once it does.
        case afterClear
        /// ⇧B's clear is on Undo: press it.
        case clearUndo
        /// Put a typed date's old date back.
        case typedDate(DueDateUndo)
        /// Reminders' own Edit › Undo; `windowOver` when a typed date's minute ran out.
        case remindersUndo(windowOver: Bool)
    }

    /// What u and z do, first rule that applies.
    static func undoPlan(settingDueDate: Bool, clear: ClearUndo?, typed: DueDateUndo?, now: Date) -> UndoPlan {
        if settingDueDate { return .waitForTypedDate }
        if let clear, clearUndoLive(clear, now: now) { return clear.shown ? .clearUndo : .afterClear }
        guard let typed else { return .remindersUndo(windowOver: false) }
        return undoesDueDate(typed, now: now) ? .typedDate(typed) : .remindersUndo(windowOver: true)
    }

    /// How the toast says a due date: "Fri, Dec 12 at 2:00 PM", "Fri, Dec 12", or "no date".
    /// A time is shown on David's clock, from the zone it was saved in.
    static func describeDue(_ due: DateComponents?, calendar: Calendar) -> String {
        guard let due, let year = due.year, let month = due.month, let day = due.day else { return "no date" }
        var zoned = calendar
        if due.hour != nil, let zone = due.timeZone { zoned.timeZone = zone }
        let minute = due.hour == nil ? 0 : due.minute ?? 0
        let parts = DateComponents(year: year, month: month, day: day, hour: due.hour ?? 0, minute: minute)
        guard let date = zoned.date(from: parts) else { return "no date" }
        return describeDue(date, setsTime: due.hour != nil, calendar: calendar)
    }

    /// The keys.log line for an undo: what happened, never the date.
    static func logLine(_ result: DueDateUndoResult) -> String {
        switch result {
        case .undone: "undone"
        case .notUndone(let reason): "not undone: \(reason)"
        case .mayHaveChanged(let what): "undo may have changed it: \(what)"
        }
    }

    static func dueDateUndoToast(_ result: DueDateUndoResult) -> (String, String?) {
        switch result {
        case .undone(let when): ("Due Date undone", "Back to \(when)")
        case .notUndone(let reason): ("Due Date not undone", reason)
        case .mayHaveChanged(let what): ("Due Date may have changed", "\(what); check the reminder")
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

    /// Why j, k, g g or G found no row to select, for keys.log (row numbers from 1, no title).
    /// It used to return without a word (keys.log, 2026-12-14 23:02:43Z: j taken, nothing
    /// moved, no line).
    static func noTargetReason(current: Int?, step: Int, count: Int) -> String {
        guard count > 0 else { return "the list has no rows" }
        guard let current else { return "no row of \(count) reads as a reminder" }
        return "no row \(step > 0 ? "after" : "before") row \(current + 1) of \(count) reads as a reminder"
    }

    /// When an OpenShelf key lands on a list, its first reminder is selected (as g g) only
    /// when the selection reads as empty: a selected row is left, and so is a selection
    /// that can't be read.
    static func selectsFirstOnLanding(selected: Int?) -> Bool {
        selected == 0
    }

    /// When to look for the new list after Go To or g l (seconds after the press).
    static let landingChecks: [TimeInterval] = [0.15, 0.4, 0.8]

    /// The looks for one press. `chained`: ⌘J or ⌘K again while the list before still lands.
    /// That one may show up first and pass for the new one, so only the last look counts.
    static func landingLooks(chained: Bool) -> [TimeInterval] {
        chained ? Array(landingChecks.suffix(1)) : landingChecks
    }

    /// What tells the new list from the one shown before the press: its row count and its
    /// first reminder's title (in memory only, never logged).
    struct ListShown: Equatable {
        var rows: Int
        var firstTitle: String?
    }

    /// Whether a look after Go To or g l lands: once the list shown differs from the one
    /// before, or at the last look (going to the list already shown). Only while focus is on
    /// an outline or on the window itself: after Go To, Reminders leaves focus on its window
    /// (keys.log, 2026-12-08 10:37 ET: "focus is AXWindow" right after Go To › Scheduled),
    /// so the next g or j passed until the list got the keyboard. Never once David has moved
    /// on (search, a title, a new reminder, another app, a sheet); focus is left there.
    static func landsNow(before: ListShown?, now: ListShown, lastLook: Bool, focus: Focus?) -> Bool {
        guard refusal(focus, modifiers: [], undoWaiting: true, landing: true) == nil else { return false }
        return lastLook || now != before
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
        ("⌘J / ⌘K", "next / previous list"),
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
