import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import OpenShelf

/// The Reminders single keys' rules. The tap is never installed and Reminders never read.
@MainActor
struct RemindersKeysTests {
    /// The reminders outline with the keyboard: where keys are taken.
    static let inList = RemindersKeys.Focus(hasKeyboard: true, role: "AXOutline", isEditable: false, isReminderList: true,
                                            windowIsStandard: true, hasSheetOrPopover: false, selectedCount: 1)

    static func key(_ text: String, flags: CGEventFlags = []) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
        let chars = Array(text.utf16)
        event.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
        event.flags = flags
        return event
    }

    @Test func davidsKeys() {
        #expect(RemindersKeys.outcome(for: "x") == .act(.delete))
        #expect(RemindersKeys.outcome(for: "e") == .act(.complete))
        #expect(RemindersKeys.outcome(for: "b") == .act(.dueDate))
        #expect(RemindersKeys.outcome(for: "B") == .act(.clearDueDate))
        #expect(RemindersKeys.outcome(for: "j") == .act(.next))
        #expect(RemindersKeys.outcome(for: "k") == .act(.previous))
        #expect(RemindersKeys.outcome(for: "u") == .act(.undo))
        #expect(RemindersKeys.outcome(for: "z") == .act(.undo))
        #expect(RemindersKeys.outcome(for: "?") == .act(.showKeys))
        #expect(RemindersKeys.outcome(for: "c") == .act(.newReminder))
        #expect(RemindersKeys.outcome(for: "s") == .act(.flag))
        #expect(RemindersKeys.outcome(for: "!") == .act(.urgent))
        #expect(RemindersKeys.outcome(for: "o") == .act(.info))
        #expect(RemindersKeys.outcome(for: "/") == .act(.search))
        #expect(RemindersKeys.outcome(for: "v") == .act(.moveToList))
        #expect(RemindersKeys.outcome(for: "l") == .act(.moveToList))
        #expect(RemindersKeys.outcome(for: "G") == .act(.lastReminder))
        #expect(RemindersKeys.outcome(for: "#") == .act(.addTag))
        #expect(RemindersKeys.outcome(for: ">") == .act(.indent))
        #expect(RemindersKeys.outcome(for: "<") == .act(.outdent))
        #expect(["0", "1", "2", "3"].map { RemindersKeys.outcome(for: $0) } == ["None", "Low", "Medium", "High"].map { .act(.priority($0)) })
        for key: Character in ["C", "4", "9", "w", "q", "a", "X", "E", "t"] {
            #expect(RemindersKeys.outcome(for: key) == .pass)
        }
    }

    @Test func takenOnlyWhenTheReminderListHasTheKeyboard() {
        #expect(RemindersKeys.refusal(Self.inList, modifiers: []) == nil)
        #expect(RemindersKeys.refusal(Self.inList, modifiers: .shift) == nil)
        #expect(RemindersKeys.refusal(Self.inList, modifiers: .other) == "a modifier is held")
        #expect(RemindersKeys.refusal(nil, modifiers: []) == "focus can't be read")
        var focus = Self.inList
        // Typing a title or notes (Check Reminders look 3: the title's AXTextField has focus).
        focus.role = "AXTextField"
        #expect(RemindersKeys.refusal(focus, modifiers: []) != nil)
        focus.role = "AXTextArea"
        #expect(RemindersKeys.refusal(focus, modifiers: []) != nil)
        focus = Self.inList
        focus.isEditable = true
        #expect(RemindersKeys.refusal(focus, modifiers: []) == "focus is editable")
        focus = Self.inList
        focus.isReminderList = false
        #expect(RemindersKeys.refusal(focus, modifiers: []) == "focus is not the reminder list")
        focus.isSidebar = true
        #expect(RemindersKeys.refusal(focus, modifiers: []) == "focus is the sidebar")
        focus = Self.inList
        focus.hasSheetOrPopover = true
        #expect(RemindersKeys.refusal(focus, modifiers: []) == "a sheet or popover is up")
        focus = Self.inList
        focus.windowIsStandard = false
        #expect(RemindersKeys.refusal(focus, modifiers: []) == "the window isn't a standard window")
        focus = Self.inList
        focus.hasKeyboard = false
        #expect(RemindersKeys.refusal(focus, modifiers: []) == "Reminders doesn't have the keyboard")
        // A dialog's button has focus while a repeating reminder's delete asks.
        focus = Self.inList
        focus.role = "AXButton"
        #expect(RemindersKeys.refusal(focus, modifiers: []) != nil)
    }

    @Test func escapeSelectsNoneOrGoesBackToTheList() {
        var focus = Self.inList
        focus.selectedCount = 3
        #expect(RemindersKeys.escapePlan(focus, modifiers: []) == .clearSelection)
        focus.selectedCount = 1
        #expect(RemindersKeys.escapePlan(focus, modifiers: []) == .pass)
        focus.isReminderList = false
        focus.isSidebar = true
        #expect(RemindersKeys.escapePlan(focus, modifiers: []) == .focusList)
        // An empty list (no reminder rows): Reminders' own Esc.
        focus.isSidebar = false
        #expect(RemindersKeys.escapePlan(focus, modifiers: []) == .pass)
        focus = Self.inList
        focus.role = "AXTextField"
        #expect(RemindersKeys.escapePlan(focus, modifiers: []) == .pass)
        focus = Self.inList
        focus.selectedCount = 3
        focus.hasSheetOrPopover = true
        #expect(RemindersKeys.escapePlan(focus, modifiers: []) == .pass)
        focus.hasSheetOrPopover = false
        #expect(RemindersKeys.escapePlan(focus, modifiers: .shift) == .pass)
        #expect(RemindersKeys.escapePlan(nil, modifiers: []) == .pass)
    }

    /// Esc in Reminders' search field, empty or not (the plan never reads the text): the
    /// plan to leave it, and the Esc still passed on to Reminders, which clears it. The
    /// focus move itself needs the real app. Any other text field keeps Reminders' Esc.
    @Test func escapeInTheSearchFieldPlansToLeaveIt() {
        var search = Self.inList
        search.role = "AXTextField"
        search.subrole = "AXSearchField"
        search.isReminderList = false
        search.selectedCount = 0
        #expect(RemindersKeys.escapePlan(search, modifiers: []) == .leaveSearch)
        // A title or notes field, a sheet, a popover, another window or a modifier: Reminders' Esc.
        var title = search
        title.subrole = nil
        #expect(RemindersKeys.escapePlan(title, modifiers: []) == .pass)
        var notes = search
        notes.role = "AXTextArea"
        #expect(RemindersKeys.escapePlan(notes, modifiers: []) == .pass)
        var sheet = search
        sheet.hasSheetOrPopover = true
        #expect(RemindersKeys.escapePlan(sheet, modifiers: []) == .pass)
        var dialog = search
        dialog.windowIsStandard = false
        #expect(RemindersKeys.escapePlan(dialog, modifiers: []) == .pass)
        var behind = search
        behind.hasKeyboard = false
        #expect(RemindersKeys.escapePlan(behind, modifiers: []) == .pass)
        #expect(RemindersKeys.escapePlan(search, modifiers: .shift) == .pass)

        // The tap passes that Esc on to Reminders and asks for the list after it; a typed
        // date's undo waiting is kept (Esc changes nothing and never reaches perform).
        let calls = Calls()
        let record = RemindersKeys.DueDateUndo(reminderID: "id", old: nil, written: DateComponents(year: 2026, month: 11, day: 20), setAt: .now)
        RemindersKeyActions.dueDateUndo = record
        defer { RemindersKeyActions.dueDateUndo = nil }
        #expect(!takes(Self.key("\u{1B}"), focus: search, calls: calls))
        #expect(!takes(Self.key("\u{1B}"), focus: title, calls: calls))
        #expect(calls.escapes == [.leaveSearch])
        #expect(calls.actions.isEmpty)
        #expect(RemindersKeyActions.dueDateUndo == record)
    }

    @Test func jAndKSkipHeadersAndTheNewReminderRow() {
        // Two header rows, two reminders, a section row, a reminder, the empty
        // new-reminder row and an empty row.
        let reminders: Set<Int> = [2, 3, 5]
        let isReminder: (Int) -> Bool = { reminders.contains($0) }
        #expect(RemindersKeys.targetRow(current: nil, step: 1, count: 8, isReminder: isReminder) == 2)
        #expect(RemindersKeys.targetRow(current: nil, step: -1, count: 8, isReminder: isReminder) == 5)
        #expect(RemindersKeys.targetRow(current: 3, step: 1, count: 8, isReminder: isReminder) == 5)
        #expect(RemindersKeys.targetRow(current: 5, step: 1, count: 8, isReminder: isReminder) == nil)
        #expect(RemindersKeys.targetRow(current: 2, step: -1, count: 8, isReminder: isReminder) == nil)
        #expect(RemindersKeys.targetRow(current: 5, step: -1, count: 8, isReminder: isReminder) == 3)
        #expect(RemindersKeys.targetRow(current: nil, step: 1, count: 0, isReminder: { _ in true }) == nil)
        #expect(RemindersKeys.targetRow(current: nil, step: 1, count: 3, isReminder: { _ in false }) == nil)
    }

    @Test func deleteIsClaimedOnlyWhenTheRowsLeftAndNoDialogIsUp() {
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 7, selectedGone: true, dialogUp: false, undoTitle: "Undo Delete Reminder") == .deleted(undo: true))
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 7, selectedGone: true, dialogUp: false, undoTitle: "Undo") == .deleted(undo: false))
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 7, selectedGone: true, dialogUp: false, undoTitle: nil) == .deleted(undo: false))
        // A reminder with its subtasks shown takes their rows too.
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 5, selectedGone: true, dialogUp: false, undoTitle: "Undo Delete Reminder") == .deleted(undo: true))
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 2, rowsAfter: 6, selectedGone: true, dialogUp: false, undoTitle: nil) == .deleted(undo: false))
        // Not yet: rows still there, or only some left.
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 8, selectedGone: true, dialogUp: false, undoTitle: nil) == .notYet)
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 2, rowsAfter: 7, selectedGone: true, dialogUp: false, undoTitle: nil) == .notYet)
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 0, rowsAfter: 7, selectedGone: true, dialogUp: false, undoTitle: nil) == .notYet)
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: nil, selectedGone: nil, dialogUp: false, undoTitle: nil) == .notYet)
        // Fewer rows, but a selected row is still there (another row left, e.g. a reminder
        // completed a moment before): no claim.
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 7, selectedGone: false, dialogUp: false, undoTitle: nil) == .notYet)
        // The list couldn't be read after: no claim.
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 0, selectedGone: nil, dialogUp: false, undoTitle: nil) == .notYet)
        // A repeating reminder's "all / one / cancel": David's to answer, nothing claimed.
        #expect(RemindersKeys.deleteResult(rowsBefore: 8, selectedBefore: 1, rowsAfter: 7, selectedGone: true, dialogUp: true, undoTitle: nil) == .waiting)
        #expect(RemindersKeys.deleteToast(.waiting) == nil)
        #expect(RemindersKeys.deleteToast(.deleted(undo: true)) == "Deleted · u to undo")
        #expect(RemindersKeys.deleteToast(.deleted(undo: false)) == "Deleted")
        #expect(RemindersKeys.deleteToast(.notYet) == "Not sure it was deleted")
    }

    @Test func menuPathsAreRemindersOwn() {
        #expect(RemindersKeys.complete == ["Edit", "Mark as Completed"])
        #expect(RemindersKeys.delete == ["Edit", "Delete"])
        #expect(RemindersKeys.duePresets.map { RemindersKeys.dueDateMenu + [$0] }.allSatisfy { $0.count == 3 })
        // Every title is Reminders' own: from its menu bar in Check Reminders, or (Show
        // Reminder Info, Unflag, Remove Urgent Alarm(s), Assigned to Me) from RemindersUICore's
        // strings, not yet seen by name in a look.
        let paths = [RemindersKeys.complete, RemindersKeys.delete, RemindersKeys.newReminder, RemindersKeys.dueDateMenu, RemindersKeys.duePresets,
                     [RemindersKeys.clearDue], RemindersKeys.goToMenu, RemindersKeys.priorityMenu, RemindersKeys.listMenu, RemindersKeys.addTag,
                     RemindersKeys.indent, RemindersKeys.outdent, RemindersKeys.search, RemindersKeys.selectAll, RemindersKeys.info]
            + RemindersKeys.flagToggle + RemindersKeys.urgentToggle
        let named = (Array(RemindersKeys.afterG.values) + Array(RemindersKeys.single.values)).compactMap { action -> String? in
            switch action {
            case .goTo(let name), .priority(let name): name
            default: nil
            }
        }
        for title in paths.flatMap { $0 } + named {
            #expect(RemindersCheckText.menuTitles.contains(title), "\(title)")
        }
        #expect(RemindersCheckText.undoActions.contains(String(RemindersKeys.deleteUndoTitle.dropFirst("Undo ".count))))
    }

    @Test func actionsOnTheSelectionNeedOne() {
        for action: RemindersKeys.Action in [.complete, .delete, .dueDate, .clearDueDate, .flag, .urgent, .info, .addTag, .indent, .outdent,
                                             .priority("Low"), .moveToList] {
            #expect(RemindersKeys.needsSelection(action))
        }
        for action: RemindersKeys.Action in [.next, .previous, .firstReminder, .lastReminder, .newReminder, .undo, .showKeys, .search,
                                             .goTo("Today"), .goToList, .nextList, .previousList, .selectAll, .selectNone] {
            #expect(!RemindersKeys.needsSelection(action))
        }
    }

    @Test func helpNamesDueDateNeverSnooze() {
        let text = RemindersKeys.helpText
        #expect(text.contains("Due Date"))
        #expect(!text.lowercased().contains("snooze"))
        for (key, _) in RemindersKeys.help { #expect(text.contains(key)) }
    }

    @Test func gAndStarWaitForTheNextKey() {
        #expect(RemindersKeys.outcome(for: "g") == .prefix("g"))
        #expect(RemindersKeys.outcome(for: "*") == .prefix("*"))
        let afterG: [Character: RemindersKeys.Action] = [
            "t": .goTo("Today"), "s": .goTo("Scheduled"), "a": .goTo("All"), "f": .goTo("Flagged"), "u": .goTo("Urgent"),
            "c": .goTo("Completed"), "A": .goTo("Assigned to Me"), "l": .goToList, "g": .firstReminder,
        ]
        for (key, action) in afterG { #expect(RemindersKeys.outcome(for: key, pending: "g") == .act(action)) }
        #expect(RemindersKeys.outcome(for: "x", pending: "g") == .pass)
        #expect(RemindersKeys.outcome(for: "a", pending: "*") == .act(.selectAll))
        #expect(RemindersKeys.outcome(for: "n", pending: "*") == .act(.selectNone))
        #expect(RemindersKeys.outcome(for: "x", pending: "*") == .pass)
    }

    @Test func listPickerRowsKeepWholeNames() {
        #expect(RemindersKeys.listNames(["", "Groceries", "Work", " ", "Groceries", "Home/Work"]) == ["Groceries", "Work", "Home/Work"])
        #expect(RemindersKeys.pickerRow("Home/Work").chain == ["Home/Work"])
        #expect(RemindersKeys.pickerRow("a\\b").chain == ["a\\b"])
        let picker = MailboxPicker(title: "List", placeholder: "Type part of a list name", noMatch: "No list matches", closesWhenLeft: true)
        let panel = picker.prepare(mailboxes: ["Work", "Home/Work"].map(RemindersKeys.pickerRow), recent: []) { _ in }
        #expect(panel.title == "List")
        #expect(picker.rowTexts.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "▸ ", with: "") } == ["Home/Work", "Work"])
        #expect(picker.pickerField.placeholderString == "Type part of a list name")
        #expect(MailboxPicker().prepare(mailboxes: [], recent: []) { _ in }.title == "Move to…")
    }

    // MARK: The tap's answer, with fake focus

    final class Calls {
        var actions: [RemindersKeys.Action] = []
        var escapes: [RemindersKeys.EscapePlan] = []
        var firstSelected: [String] = []
    }

    func takes(_ event: CGEvent, focus: RemindersKeys.Focus?, ownPanel: Bool = false, helpOpen: Bool = false, calls: Calls) -> Bool {
        RemindersKeyTap().takes(type: .keyDown, event: event, ownPanelHasKeyboard: ownPanel, helpIsOpen: helpOpen, closeHelp: {},
                                focus: { focus }, perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) },
                                selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in focus })
    }

    /// With no reminder selected and focus on the sidebar or the window (after Command-Tab
    /// back), j or k selects the first reminder of the list shown (David, 2026-12-14: "a
    /// select first reminder"; keys.log 23:12:51Z: "focus is the sidebar ... window list
    /// selected 0" for 10 keys). Every other key passes there. Typing never gets here: a
    /// list rename, a title, notes and search each have a text field focused.
    static var sidebarNothingSelected: RemindersKeys.Focus {
        var focus = inList
        focus.isReminderList = false
        focus.isSidebar = true
        focus.selectedCount = 1
        focus.windowListSelected = 0
        return focus
    }

    @Test func jOrKWithNothingSelectedSelectsTheFirstReminder() {
        let sidebar = Self.sidebarNothingSelected
        var window = sidebar
        window.role = "AXWindow"
        window.isSidebar = false
        window.selectedCount = 0
        for focus in [sidebar, window] {
            #expect(RemindersKeys.selectsFirstReminder(focus, modifiers: [], key: "j"))
            #expect(RemindersKeys.selectsFirstReminder(focus, modifiers: [], key: "k"))
            for other in ["x", "e", "b", "u", "g", "G", "c", "s", "0", "?"] as [Character] {
                #expect(!RemindersKeys.selectsFirstReminder(focus, modifiers: [], key: other))
            }
            #expect(!RemindersKeys.selectsFirstReminder(focus, modifiers: .shift, key: "j"))
            #expect(!RemindersKeys.selectsFirstReminder(focus, modifiers: .other, key: "j"))
        }
        // The list's selection can't be read: j passes, on the window every key passes.
        for focus in [sidebar, window] {
            var unread = focus
            unread.windowListUnread = true
            #expect(!RemindersKeys.selectsFirstReminder(unread, modifiers: [], key: "j"))
        }
        var unreadWindow = window
        unreadWindow.windowListUnread = true
        unreadWindow.windowListSelected = 0
        #expect(RemindersKeys.refusal(unreadWindow, modifiers: []) == "the window's reminder list can't be read")
        // A reminder selected: the sidebar passes as before; the window has its own rule.
        var selected = sidebar
        selected.windowListSelected = 1
        #expect(!RemindersKeys.selectsFirstReminder(selected, modifiers: [], key: "j"))
        // Never while typing or in a dialog.
        for role in ["AXTextField", "AXTextArea", "AXOutline", "AXTable", "AXButton", nil] as [String?] {
            var typing = sidebar
            typing.role = role
            typing.isSidebar = false
            #expect(!RemindersKeys.selectsFirstReminder(typing, modifiers: [], key: "j"))
        }
        var search = sidebar
        search.role = "AXTextField"
        search.subrole = "AXSearchField"
        #expect(!RemindersKeys.selectsFirstReminder(search, modifiers: [], key: "j"))
        var editable = sidebar
        editable.isEditable = true
        #expect(!RemindersKeys.selectsFirstReminder(editable, modifiers: [], key: "j"))
        var sheet = sidebar
        sheet.hasSheetOrPopover = true
        #expect(!RemindersKeys.selectsFirstReminder(sheet, modifiers: [], key: "j"))
        var dialog = sidebar
        dialog.windowIsStandard = false
        #expect(!RemindersKeys.selectsFirstReminder(dialog, modifiers: [], key: "j"))
        var behind = sidebar
        behind.hasKeyboard = false
        #expect(!RemindersKeys.selectsFirstReminder(behind, modifiers: [], key: "j"))
        #expect(!RemindersKeys.selectsFirstReminder(nil, modifiers: [], key: "j"))
    }

    @Test func theTapTakesJOnTheSidebarAndPassesTheRest() {
        let calls = Calls()
        #expect(takes(Self.key("j"), focus: Self.sidebarNothingSelected, calls: calls))
        #expect(takes(Self.key("k"), focus: Self.sidebarNothingSelected, calls: calls))
        #expect(!takes(Self.key("x"), focus: Self.sidebarNothingSelected, calls: calls))
        #expect(!takes(Self.key("w"), focus: Self.sidebarNothingSelected, calls: calls))
        #expect(calls.firstSelected == ["j", "k"])
        #expect(calls.actions.isEmpty)
        // In the reminder list j moves, as before.
        #expect(takes(Self.key("j"), focus: Self.inList, calls: calls))
        #expect(calls.actions == [.next])
        #expect(calls.firstSelected == ["j", "k"])
    }

    /// Typing a list's name in the sidebar (type-to-select): a j or k right after another key
    /// goes to Reminders, and after j or k has selected the first reminder the next key
    /// within the pause goes to Reminders too ("keep": k, then e must not complete it).
    @Test func typingAListNameInTheSidebarIsNotTaken() {
        let calls = Calls()
        let tap = RemindersKeyTap()
        var at = Date(timeIntervalSince1970: 1000)
        var focusNow = Self.sidebarNothingSelected
        func takes(_ text: String, flags: CGEventFlags = []) -> Bool {
            tap.takes(type: .keyDown, event: Self.key(text, flags: flags), ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                      focus: { focusNow }, perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) },
                      selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in focusNow }, now: { at })
        }
        var lines: [String] = []
        tap.note = { lines.append($0) }
        // "wok": w and o go to Reminders; k 0.3 s later is part of the name.
        #expect(!takes("w"))
        at += 0.3
        #expect(!takes("o"))
        at += 0.3
        #expect(!takes("k"))
        #expect(calls.firstSelected.isEmpty)
        #expect(lines.last == "key passed: j or k right after another key (a list's name being typed?)")
        // On the window there is no name to type: j right after another key selects first.
        var window = Self.sidebarNothingSelected
        window.role = "AXWindow"
        window.isSidebar = false
        focusNow = window
        at += 0.3
        #expect(!takes("w"))
        at += 0.3
        #expect(takes("j"))
        #expect(calls.firstSelected == ["j"])
        calls.firstSelected = []
        focusNow = Self.sidebarNothingSelected
        // After a pause, k selects the first reminder; the list then has the keyboard.
        at += 1.5
        #expect(takes("k"))
        #expect(calls.firstSelected == ["k"])
        focusNow = Self.inList
        // "keep": e 0.2 s later goes to Reminders, j still moves.
        at += 0.2
        #expect(!takes("e"))
        #expect(!takes("x"))
        #expect(takes("j"))
        #expect(calls.actions == [.next])
        // After the pause, e completes as usual.
        at += 1.1
        #expect(takes("e"))
        #expect(calls.actions == [.next, .complete])
        // ⌃N is j: it selects the first reminder too.
        focusNow = Self.sidebarNothingSelected
        at += 2
        #expect(takes("\u{0E}", flags: .maskControl))
        #expect(calls.firstSelected == ["k", "j"])
    }

    @Test func tapTakesKeysInTheListAndPassesTyping() {
        let calls = Calls()
        #expect(takes(Self.key("x"), focus: Self.inList, calls: calls))
        #expect(takes(Self.key("B", flags: .maskShift), focus: Self.inList, calls: calls))
        var typing = Self.inList
        typing.role = "AXTextField"
        #expect(!takes(Self.key("x"), focus: typing, calls: calls))
        #expect(!takes(Self.key("e"), focus: nil, calls: calls))
        // ⌘X is Cut, never x.
        #expect(!takes(Self.key("x", flags: .maskCommand), focus: Self.inList, calls: calls))
        // Not a Reminders key: passes.
        #expect(!takes(Self.key("q"), focus: Self.inList, calls: calls))
        // Caps Lock: b would be ⇧B; it passes.
        #expect(!takes(Self.key("B", flags: .maskAlphaShift), focus: Self.inList, calls: calls))
        #expect(calls.actions == [.delete, .clearDueDate])
    }

    /// g then t is one action; a g while typing is typed; g then a key that isn't a g key
    /// goes to Reminders.
    @Test func prefixesInTheTap() {
        let tap = RemindersKeyTap()
        let calls = Calls()
        var focus: RemindersKeys.Focus? = Self.inList
        func takes(_ event: CGEvent) -> Bool {
            tap.takes(type: .keyDown, event: event, ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                      focus: { focus }, perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) }, selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in focus })
        }
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("t")))
        #expect(takes(Self.key("*")))
        #expect(takes(Self.key("n")))
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("A", flags: .maskShift)))
        // g then x: x goes to Reminders and nothing is done.
        #expect(takes(Self.key("g")))
        #expect(!takes(Self.key("x")))
        // Esc drops a waiting g: the t after it isn't g t.
        #expect(takes(Self.key("g")))
        #expect(!takes(Self.key("\u{1b}")))
        #expect(!takes(Self.key("t")))
        // ⌃N after g is j.
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("\u{0E}", flags: .maskControl)))
        // Typing: g is typed, and so is the t after it.
        focus?.role = "AXTextField"
        #expect(!takes(Self.key("g")))
        #expect(!takes(Self.key("t")))
        #expect(calls.actions == [.goTo("Today"), .selectNone, .goTo("Assigned to Me"), .next])
    }

    /// A held c makes one reminder: its repeats are taken even after focus has moved to the
    /// new title, so they aren't typed there.
    @Test func repeatsOfATakenKeyAreTakenAfterFocusMoves() {
        let tap = RemindersKeyTap()
        let calls = Calls()
        var focus: RemindersKeys.Focus? = Self.inList
        func takes(_ event: CGEvent) -> Bool {
            tap.takes(type: .keyDown, event: event, ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                      focus: { focus }, perform: { calls.actions.append($0) }, escape: { _ in }, selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in focus })
        }
        let held = Self.key("c")
        held.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(takes(Self.key("c")))
        focus?.role = "AXTextField"
        #expect(takes(held))
        #expect(takes(held))
        // A new press while typing is typed.
        #expect(!takes(Self.key("c")))
        #expect(!takes(held))
        // A held j while typing is typed too.
        let heldJ = Self.key("j")
        heldJ.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        focus = Self.inList
        #expect(takes(Self.key("j")))
        focus?.role = "AXTextField"
        #expect(!takes(heldJ))
        #expect(calls.actions == [.newReminder, .next])
    }

    @Test func togglesPressWhicheverTitleIsThere() {
        typealias Item = MailMenuTests.FakeItem
        let flagged: [MenuNode] = [Item("Edit", [Item("Unflag"), Item("Remove Urgent Alarm")])]
        let plain: [MenuNode] = [Item("Edit", [Item("Flag"), Item("Mark as Urgent")])]
        #expect(RemindersKeyActions.firstPresent(RemindersKeys.flagToggle, in: flagged) == ["Edit", "Unflag"])
        #expect(RemindersKeyActions.firstPresent(RemindersKeys.urgentToggle, in: flagged) == ["Edit", "Remove Urgent Alarm"])
        #expect(RemindersKeyActions.firstPresent(RemindersKeys.flagToggle, in: plain) == ["Edit", "Flag"])
        #expect(RemindersKeyActions.firstPresent(RemindersKeys.urgentToggle, in: plain) == ["Edit", "Mark as Urgent"])
        #expect(RemindersKeyActions.firstPresent(RemindersKeys.flagToggle, in: []) == ["Edit", "Flag"])
    }

    @Test func aListNameShownTwiceIsNeverPressed() {
        #expect(RemindersKeys.isRepeated("Reminders", in: ["Reminders", "Work", "Reminders"]))
        #expect(!RemindersKeys.isRepeated("Work", in: ["Reminders", "Work", "Reminders"]))
    }

    /// The Reminders prompt and picker close when Reminders is clicked; Mail's don't.
    @Test func onlyRemindersPanelsCloseWhenLeft() {
        let note = Notification(name: NSWindow.didResignKeyNotification)
        var picked: [String] = []
        let prompt = SnoozePrompt(title: "Due Date", menuPresets: RemindersKeys.duePresets, closesWhenLeft: true)
        prompt.prepare(onChoose: { _ in }, onMenuPreset: { picked.append($0) })
        prompt.windowDidResignKey(note)
        prompt.choosePreset(0)
        #expect(picked.isEmpty)

        var chosen: [Date] = []
        let mail = SnoozePrompt()
        mail.prepare { chosen.append($0) }
        mail.windowDidResignKey(note)
        mail.choosePreset(0)
        #expect(chosen.count == 1)

        let picker = MailboxPicker(closesWhenLeft: true)
        let mailPicker = MailboxPicker()
        var filed: [String] = []
        mailPicker.prepare(mailboxes: [RemindersKeys.pickerRow("Work")], recent: []) { filed.append($0.path) }
        mailPicker.windowDidResignKey(note)
        _ = mailPicker.control(mailPicker.pickerField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(filed == ["Work"])
        var left: [String] = []
        picker.prepare(mailboxes: [RemindersKeys.pickerRow("Work")], recent: []) { left.append($0.path) }
        picker.windowDidResignKey(note)
        _ = picker.control(picker.pickerField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(left.isEmpty)
    }

    /// The Info popover (Check Reminders look 7: "Focused element: AXPopover focused", in
    /// the selected row): every key and Esc go to Reminders, so o then typing in Info types.
    @Test func infoPopoverGetsEveryKey() {
        var info = Self.inList
        info.role = "AXPopover"
        #expect(RemindersKeys.refusal(info, modifiers: []) == "focus is AXPopover, not the reminder list")
        #expect(RemindersKeys.escapePlan(info, modifiers: []) == .pass)
        let calls = Calls()
        for key in ["x", "e", "g", "t", "*", "j", "1", "#", "\u{1b}"] {
            #expect(!takes(Self.key(key), focus: info, calls: calls))
        }
        #expect(calls.actions.isEmpty && calls.escapes.isEmpty)
    }

    @Test func aTimeIsTypedOnlyWhenOneIsNamed() {
        for text in ["fri 2pm", "Dec 3 9:30", "14:30", "noon", "tonight", "tomorrow morning", "this afternoon", "5", "2h", "in 3 hours", "two hours", "45 min from now",
                     "tomorrow night", "friday night"] {
            #expect(RemindersKeys.typedTime(text), "\(text)")
        }
        for text in ["fri", "tomorrow", "dec 3", "12/3", "3d", "2w", "next week", "in two days", "monday after next", "end of month", "1 month", ""] {
            #expect(!RemindersKeys.typedTime(text), "\(text)")
        }
    }

    @Test func aTypedDateNeedsOneReminderAndTheSameRow() {
        #expect(RemindersKeys.typedDueDateRefusal(selected: 1, sameRow: true) == nil)
        #expect(RemindersKeys.typedDueDateRefusal(selected: 0, sameRow: true) == "Select a reminder first")
        #expect(RemindersKeys.typedDueDateRefusal(selected: 2, sameRow: true) == "One reminder at a time for a typed date")
        #expect(RemindersKeys.typedDueDateRefusal(selected: 1, sameRow: false) == "The selection changed")
    }

    @Test func typedDateToastsSayWhatHappened() {
        #expect(RemindersKeys.typedDueDateToast(.set("Fri, Dec 12 at 2:00 PM")) == ("Due Date: Fri, Dec 12 at 2:00 PM", "Type u to undo"))
        #expect(RemindersKeys.typedDueDateToast(.notSet("The selection changed")) == ("Due Date not set", "The selection changed"))
        #expect(RemindersKeys.typedDueDateToast(.restored("Reminders kept another date")) == ("Due Date not set", "Reminders kept another date; the old date is back"))
        #expect(RemindersKeys.typedDueDateToast(.mayHaveChanged("Reminders kept another date")) == ("Due Date may have changed", "Reminders kept another date; check the reminder"))
    }

    /// How a row's due line is read.
    @Test func dueLinesAreRead() {
        let calendar = SnoozeTimeTests.calendar
        let us = Locale(identifier: "en_US")
        let now = SnoozeTimeTests.wednesday(10)
        let friday2pm = SnoozeTime.parse("fri 2pm", now: now, calendar: calendar)!

        let friday = DateComponents(year: 2026, month: 11, day: 20)
        #expect(RemindersKeys.shownDay("Nov 20, 2026", now: now, calendar: calendar, locale: us) == friday)
        #expect(RemindersKeys.shownDay("11/20/26", now: now, calendar: calendar, locale: us) == friday)
        #expect(RemindersKeys.shownDay("Fri, Nov 20", now: now, calendar: calendar, locale: us) == friday)
        #expect(RemindersKeys.shownDay("Today", now: now, calendar: calendar, locale: us) == DateComponents(year: 2026, month: 11, day: 18))
        #expect(RemindersKeys.shownDay("Tomorrow", now: now, calendar: calendar, locale: us) == DateComponents(year: 2026, month: 11, day: 19))
        // A day already past this year, shown without a year, is next year's.
        #expect(RemindersKeys.shownDay("Jan 5", now: now, calendar: calendar, locale: us) == DateComponents(year: 2027, month: 1, day: 5))
        for unread in ["", "Date", "Someday", "Fri"] {
            #expect(RemindersKeys.shownDay(unread, now: now, calendar: calendar, locale: us) == nil, "\(unread)")
        }
        #expect(RemindersKeys.shownTime("9:00 AM", calendar: calendar, locale: us) == DateComponents(hour: 9, minute: 0))
        #expect(RemindersKeys.shownTime("later", calendar: calendar, locale: us) == nil)

        func shows(_ line: String?, setsTime: Bool) -> Bool {
            RemindersKeys.rowShowsDue(line, date: friday2pm, setsTime: setsTime, now: now, calendar: calendar, locale: us)
        }
        #expect(shows("Fri, Nov 20, 2:00 PM", setsTime: true))
        #expect(shows("Nov 20, 2026, 2:00 PM", setsTime: true))
        #expect(shows("Friday, 2:00 PM", setsTime: true))
        #expect(shows("11/20/26", setsTime: false))
        #expect(shows("Friday, 9:00 AM", setsTime: false))
        #expect(!shows("Friday, 3:00 PM", setsTime: true))
        #expect(!shows("Saturday, 2:00 PM", setsTime: true))
        #expect(!shows(nil, setsTime: false))
        // A weekday stands for a day 1 to 6 days ahead only.
        let nextWeekFriday = calendar.date(byAdding: .day, value: 7, to: friday2pm)!
        #expect(!RemindersKeys.weekdayShown("Friday", is: nextWeekFriday, now: now, calendar: calendar, locale: us))
        #expect(RemindersKeys.weekdayShown("Fri", is: friday2pm, now: now, calendar: calendar, locale: us))

        // Only a line that starts with a day says anything about the date.
        for line in ["Today", "Today, 9:00 AM", "Fri, Nov 20", "Friday, 2:00 PM", "11/20/26"] {
            #expect(RemindersKeys.lineNamesADay(line, now: now, calendar: calendar, locale: us), "\(line)")
        }
        for line in ["9:00 AM", "Buy milk on the way", "", "Home"] {
            #expect(!RemindersKeys.lineNamesADay(line, now: now, calendar: calendar, locale: us), "\(line)")
        }

        #expect(RemindersKeys.describeDue(friday2pm, setsTime: true, calendar: calendar) == "Fri, Nov 20 at 2:00 PM")
        #expect(RemindersKeys.describeDue(friday2pm, setsTime: false, calendar: calendar) == "Fri, Nov 20")
    }

    /// Which reminder with the row's title is written, and when none is.
    @Test func theSelectedReminderIsMatchedOrRefused() {
        typealias Candidate = RemindersKeys.DueDateCandidate
        let calendar = SnoozeTimeTests.calendar
        let us = Locale(identifier: "en_US")
        let now = SnoozeTimeTests.wednesday(10)
        let today9 = DateComponents(year: 2026, month: 11, day: 18, hour: 9, minute: 0)
        let lists: Set<String> = ["Home", "Work"]
        func match(_ candidates: [Candidate], shown: String? = "Home", lines: [String] = []) -> RemindersKeys.DueDateMatch {
            RemindersKeys.matchSelected(candidates, listShown: shown, listNames: lists, rowLines: lines, now: now, calendar: calendar, locale: us)
        }
        let home = Candidate(listName: "Home")
        let work = Candidate(listName: "Work")
        let twoOfThem = RemindersKeys.DueDateMatch.refused("More than one reminder has this title: set its date in Reminders")

        #expect(match([home]) == .found(0))
        #expect(match([]) == .refused("Reminders' data has no reminder with this title"))
        // One title, one reminder, across every list, open or completed: a smart list named
        // like a list, or a completed row, can't point at another reminder.
        #expect(match([work, home]) == twoOfThem)
        #expect(match([work, home], shown: "Today") == twoOfThem)
        #expect(match([home, Candidate(listName: "Home", completed: true)]) == twoOfThem)
        #expect(match([home, home]) == twoOfThem)
        // In a list, the one reminder must be in it; in a smart list (or unread), any list.
        #expect(match([work]) == .refused("Reminders' data has no reminder with this title in this list"))
        #expect(match([work], shown: "Today") == .found(0))
        #expect(match([work], shown: nil) == .found(0))
        #expect(match([Candidate(listName: "")], shown: "Today") == .found(0))
        #expect(match([Candidate(listName: "Home", completed: true)]) == .refused("This reminder is completed"))
        #expect(match([Candidate(listName: "Home", repeats: true, due: today9)]) == .refused("This reminder repeats: set its date in Reminders"))

        // Each row line that names a day must name the reminder's day; a time alone, its time.
        let differ = RemindersKeys.DueDateMatch.refused("The reminder's row and Reminders' data show different dates")
        let dueToday9 = Candidate(listName: "Home", due: today9)
        #expect(match([dueToday9], lines: ["Today, 9:00 AM"]) == .found(0))
        #expect(match([dueToday9], lines: ["Tomorrow"]) == differ)
        #expect(match([home], lines: ["Today"]) == differ)
        #expect(match([dueToday9], lines: ["9:00 AM"]) == .found(0))
        #expect(match([dueToday9], lines: ["10:00 AM"]) == differ)
        #expect(match([home], lines: ["9:00 AM"]) == differ)
        // Notes first, the due line after: the due line is still checked.
        #expect(match([dueToday9], lines: ["Buy milk on the way", "Tomorrow"]) == differ)
        #expect(match([dueToday9], lines: ["Buy milk on the way", "Today"]) == .found(0))
        // A line that names neither (notes, "Overdue") says nothing about the date.
        #expect(match([home], lines: ["Buy milk on the way"]) == .found(0))
        #expect(match([dueToday9], lines: ["Overdue"]) == .found(0))
    }

    /// The due date written, and how it is read back.
    @Test func theDueDateWrittenAndReadBack() {
        let calendar = SnoozeTimeTests.calendar
        let now = SnoozeTimeTests.wednesday(10)
        let friday2pm = SnoozeTime.parse("fri 2pm", now: now, calendar: calendar)!
        let zone = TimeZone(identifier: "Europe/Paris")!
        let timed = DateComponents(timeZone: zone, year: 2026, month: 11, day: 18, hour: 9, minute: 30)
        let dayOnly = DateComponents(year: 2026, month: 11, day: 18)

        // A typed time: day and time on David's clock, whatever zone the reminder had.
        #expect(RemindersKeys.newDue(friday2pm, setsTime: true, old: nil, calendar: calendar)
                == DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 20, hour: 14, minute: 0))
        #expect(RemindersKeys.newDue(friday2pm, setsTime: true, old: timed, calendar: calendar).timeZone == calendar.timeZone)
        // An hour with no minute keeps the hour, at minute 0.
        #expect(RemindersKeys.newDue(friday2pm, setsTime: false, old: DateComponents(year: 2026, month: 11, day: 18, hour: 9), calendar: calendar)
                == DateComponents(year: 2026, month: 11, day: 20, hour: 9, minute: 0))
        // A day alone keeps the time the reminder had; none stays none.
        #expect(RemindersKeys.newDue(friday2pm, setsTime: false, old: timed, calendar: calendar)
                == DateComponents(timeZone: zone, year: 2026, month: 11, day: 20, hour: 9, minute: 30))
        #expect(RemindersKeys.newDue(friday2pm, setsTime: false, old: dayOnly, calendar: calendar) == DateComponents(year: 2026, month: 11, day: 20))
        #expect(RemindersKeys.newDue(friday2pm, setsTime: false, old: nil, calendar: calendar) == DateComponents(year: 2026, month: 11, day: 20))

        let wanted = DateComponents(year: 2026, month: 11, day: 20, hour: 14, minute: 0)
        // Read back: year, month, day, hour, minute; other fields Reminders adds don't matter.
        #expect(RemindersKeys.dueMatches(DateComponents(timeZone: zone, year: 2026, month: 11, day: 20, hour: 14, minute: 0, second: 0), wanted))
        #expect(!RemindersKeys.dueMatches(DateComponents(year: 2026, month: 11, day: 20, hour: 15, minute: 0), wanted))
        #expect(!RemindersKeys.dueMatches(DateComponents(year: 2026, month: 11, day: 20), wanted))
        #expect(!RemindersKeys.dueMatches(nil, wanted))
        // A minute left out with an hour reads as 0.
        #expect(RemindersKeys.dueMatches(DateComponents(year: 2026, month: 11, day: 20, hour: 14), wanted))
        // Putting back "no date" reads back as no date.
        #expect(RemindersKeys.dueMatches(nil, nil))
        #expect(!RemindersKeys.dueMatches(dayOnly, nil))
    }

    /// A typed due date sets any start date to the new due date, so the row shows what was
    /// typed (David, 2026-12-14: "Always move the start date with the due date": "a would fix
    /// it? if so yes"). No start date stays none.
    @Test func aStartDateAlwaysMovesWithTheDueDate() {
        let today930 = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 30)
        let jan930 = DateComponents(year: 2027, month: 1, day: 14, hour: 9, minute: 30)
        let todayMidnight = DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 0, second: 0)
        let janAllDay = DateComponents(year: 2027, month: 1, day: 14)
        let earlier = DateComponents(year: 2026, month: 12, day: 1, hour: 8, minute: 0)

        #expect(RemindersKeys.startWritten(today930, newDue: jan930) == jan930)
        #expect(RemindersKeys.startWritten(todayMidnight, newDue: janAllDay) == janAllDay)
        // A start date of its own moves too (due a month ahead, start today: David's case, 2026-12-14).
        #expect(RemindersKeys.startWritten(earlier, newDue: jan930) == jan930)
        #expect(RemindersKeys.startWritten(DateComponents(year: 2026, month: 12, day: 14), newDue: jan930) == jan930)
        // No start date: none, written as none.
        #expect(RemindersKeys.startWritten(nil, newDue: jan930) == nil)
    }

    /// A row shows the start date when there is one: that row is the reminder's, not a reason
    /// to refuse it. A day or time that is neither date still is.
    @Test func aRowShowingTheStartDateIsStillTheReminder() {
        typealias Candidate = RemindersKeys.DueDateCandidate
        let calendar = SnoozeTimeTests.calendar
        let us = Locale(identifier: "en_US")
        let now = SnoozeTimeTests.wednesday(10)
        let today9 = DateComponents(year: 2026, month: 11, day: 18, hour: 9, minute: 0)
        let nextMonth9 = DateComponents(year: 2026, month: 12, day: 18, hour: 9, minute: 0)
        let started = Candidate(listName: "Work", due: nextMonth9, start: today9)
        func match(_ lines: [String], _ one: Candidate = started) -> RemindersKeys.DueDateMatch {
            RemindersKeys.matchSelected([one], listShown: nil, listNames: ["Work"], rowLines: lines, now: now, calendar: calendar, locale: us)
        }
        let differ = RemindersKeys.DueDateMatch.refused(RemindersKeys.rowDiffers)

        #expect(match(["Today"]) == .found(0))
        #expect(match(["9:00 AM"]) == .found(0))
        #expect(match(["Fri, Dec 18"]) == .found(0))
        #expect(match(["Tomorrow"]) == differ)
        #expect(match(["10:00 AM"]) == differ)
        // Without a start date, only the due date counts.
        #expect(match(["Today"], Candidate(listName: "Work", due: nextMonth9)) == differ)
    }

    /// u puts back the start date it moved, and checks it: a start date changed since is
    /// left as it is, and one read back wrong says so.
    @Test func uPutsBackTheStartDateItMoved() {
        let calendar = SnoozeTimeTests.calendar
        let today930 = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 30)
        let jan930 = DateComponents(year: 2027, month: 1, day: 14, hour: 9, minute: 30)
        let other = DateComponents(year: 2026, month: 12, day: 20, hour: 8, minute: 0)
        func refusal(start: DateComponents?) -> String? {
            RemindersKeys.dueDateUndoRefusal(.init(listName: "Work", due: jan930, start: start), written: jan930, writtenStart: jan930)
        }
        func result(startBack: DateComponents??) -> RemindersKeys.DueDateUndoResult {
            RemindersKeys.undoResult(saveError: nil, readBack: .some(today930), old: today930, calendar: calendar, startBack: startBack, oldStart: today930)
        }

        #expect(refusal(start: jan930) == nil)
        #expect(refusal(start: other) == "Its date changed since; it is left as it is")
        #expect(result(startBack: .some(today930)) == .undone(RemindersKeys.describeDue(today930, calendar: calendar)))
        #expect(result(startBack: .some(jan930)) == .mayHaveChanged("Reminders kept another date"))
        #expect(result(startBack: nil) == .mayHaveChanged("The old date couldn't be read back"))
        // The start date written is checked too: changed since, u refuses.
        #expect(RemindersKeys.dueDateUndoRefusal(.init(listName: "Work", due: jan930, start: other), written: jan930, writtenStart: other) == nil)
        #expect(RemindersKeys.dueDateUndoRefusal(.init(listName: "Work", due: jan930, start: today930), written: jan930, writtenStart: other)
                == "Its date changed since; it is left as it is")
    }

    /// A refused row whose reminder already has the date typed says the date is set and the
    /// window hasn't caught up, not "Due Date not set" (David, 2026-12-14).
    @Test func aDateAlreadySetSaysTheWindowHasntCaughtUp() {
        let jan930 = DateComponents(year: 2027, month: 1, day: 14, hour: 9, minute: 30)
        let today930 = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 30)
        let when = "Thu, Jan 14 (its time kept)"
        let already = RemindersKeys.rowDiffersResult(.init(listName: "Work", due: jan930), wanted: jan930, when: when)
        #expect(already == .alreadySet(when))
        let (title, subtitle) = RemindersKeys.typedDueDateToast(already)
        #expect(title == "Due Date: \(when)")
        #expect(subtitle == "Already set. Reminders' window hasn't caught up yet")
        #expect(!RemindersKeys.logLine(already).contains("Jan"))
        #expect(RemindersKeys.rowDiffersResult(.init(listName: "Work", due: today930), wanted: jan930, when: when) == .notSet(RemindersKeys.rowDiffers))
        #expect(RemindersKeys.typedDueDateToast(.notSet(RemindersKeys.rowDiffers)).0 == "Due Date not set")
    }

    /// Nothing is written only when the due date and the start date (if any) are already the
    /// date typed. A start date that differs is written, so a reminder due Jan 14 9:30 with its
    /// start on Dec 14 9:30 gets its start moved and the row shows Jan 14.
    @Test func alreadySetOnlyWhenBothDatesAreThere() {
        let jan930 = DateComponents(year: 2027, month: 1, day: 14, hour: 9, minute: 30)
        let today930 = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 30)
        let when = "Thu, Jan 14 (its time kept)"
        func already(start: DateComponents?, due: DateComponents? = jan930) -> RemindersKeys.TypedDueDateResult? {
            RemindersKeys.alreadyHas(.init(listName: "Work", due: due, start: start), wanted: jan930, when: when)
        }
        #expect(already(start: nil) == .alreadySet(when))
        #expect(already(start: jan930) == .alreadySet(when))
        #expect(already(start: today930) == nil)
        #expect(already(start: nil, due: today930) == nil)
        // The row-differs refusal follows the same rule.
        #expect(RemindersKeys.rowDiffersResult(.init(listName: "Work", due: jan930, start: today930), wanted: jan930, when: when)
                == .notSet(RemindersKeys.rowDiffers))
    }

    /// The read-back checks both dates: the start written, or none.
    @Test func theReadBackChecksBothDates() {
        let jan930 = DateComponents(year: 2027, month: 1, day: 14, hour: 9, minute: 30)
        let today930 = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 30)
        #expect(nil == RemindersKeys.readBackDiffers((jan930, jan930), due: jan930, start: jan930))
        #expect(nil == RemindersKeys.readBackDiffers((jan930, nil), due: jan930, start: nil))
        #expect(nil != RemindersKeys.readBackDiffers((jan930, today930), due: jan930, start: jan930))
        #expect(nil != RemindersKeys.readBackDiffers((jan930, jan930), due: jan930, start: nil))
        #expect(nil != RemindersKeys.readBackDiffers((today930, jan930), due: jan930, start: jan930))
        #expect(nil != RemindersKeys.readBackDiffers(nil, due: jan930, start: nil))
        // u: a moved start date cleared since doesn't read back as put back.
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(today930), old: today930, calendar: SnoozeTimeTests.calendar,
                                         startBack: .some(nil), oldStart: today930) == .mayHaveChanged("Reminders kept another date"))
    }

    /// keys.log says which date read back wrong, never the date.
    @Test func theReadBackSaysWhichDateDiffered() {
        let jan = DateComponents(year: 2027, month: 1, day: 14)
        let dec = DateComponents(year: 2026, month: 12, day: 14)
        #expect(RemindersKeys.readBackDiffers((dec, jan), due: jan, start: jan) == "due date")
        #expect(RemindersKeys.readBackDiffers((jan, dec), due: jan, start: jan) == "start date")
        #expect(RemindersKeys.readBackDiffers((dec, dec), due: jan, start: jan) == "due and start dates")
        #expect(RemindersKeys.readBackDiffers((jan, jan), due: jan, start: jan) == nil)
        #expect(RemindersKeys.readBackDiffers(nil, due: jan, start: jan) == "unread")
    }

    /// EventKit keeps an all-day start date at 00:00 while the due date has no time
    /// (probe, 2026-12-14): that start is the same day as the due date.
    @Test func anAllDayStartAtMidnightIsTheDueDay() {
        let day14 = DateComponents(year: 2026, month: 12, day: 14)
        let midnight14 = DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 0, second: 0)
        let jan14 = DateComponents(year: 2027, month: 1, day: 14)
        #expect(RemindersKeys.startMatches(midnight14, day14))
        #expect(RemindersKeys.startMatches(day14, day14))
        #expect(!RemindersKeys.startMatches(midnight14, jan14))
        #expect(!RemindersKeys.startMatches(DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 0), day14))
        #expect(!RemindersKeys.startMatches(DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 30), day14))
        // A due date at midnight is a time, not a day: only an exact match.
        #expect(!RemindersKeys.startMatches(day14, midnight14))
        #expect(RemindersKeys.startMatches(nil, nil))
        #expect(!RemindersKeys.startMatches(midnight14, nil))
        // An all-day reminder's stored start moves with its due date.
        #expect(RemindersKeys.startWritten(midnight14, newDue: jan14) == jan14)
        // Its read-back: the start written as a day comes back at 00:00.
        let jan14midnight = DateComponents(year: 2027, month: 1, day: 14, hour: 0, minute: 0, second: 0)
        #expect(nil == RemindersKeys.readBackDiffers((jan14, jan14midnight), due: jan14, start: jan14))
        #expect(RemindersKeys.alreadyHas(.init(listName: "Work", due: jan14, start: jan14midnight), wanted: jan14, when: "Thu, Jan 14") == .alreadySet("Thu, Jan 14"))
    }

    /// The start date written with a typed due date is always given: moved to the new due
    /// date, or none. EventKit adds a start date equal to the due date when it is left
    /// out (probe, 2026-12-14), which left a reminder due Dec 14 and starting Jan 14.
    @Test func theStartDateWrittenIsAlwaysGiven() {
        let dec = DateComponents(year: 2026, month: 12, day: 14)
        let jan = DateComponents(year: 2027, month: 1, day: 14)
        let decMidnight = DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 0, second: 0)
        let other = DateComponents(year: 2026, month: 12, day: 1, hour: 8, minute: 0)
        #expect(RemindersKeys.startWritten(nil, newDue: jan) == nil)
        #expect(RemindersKeys.startWritten(other, newDue: jan) == jan)
        #expect(RemindersKeys.startWritten(decMidnight, newDue: jan) == jan)
        // A start EventKit added, read back where none was written, is a failed write...
        #expect(nil != RemindersKeys.readBackDiffers((jan, jan), due: jan, start: nil))
        // ...and u, putting back "no start", checks it is gone.
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(dec), old: dec, calendar: SnoozeTimeTests.calendar,
                                         startBack: .some(jan), oldStart: nil) == .mayHaveChanged("Reminders kept another date"))
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(dec), old: dec, calendar: SnoozeTimeTests.calendar,
                                         startBack: .some(decMidnight), oldStart: decMidnight) == .undone(RemindersKeys.describeDue(dec, calendar: SnoozeTimeTests.calendar)))
        // u refuses when the start date changed since, moved or not.
        #expect(RemindersKeys.dueDateUndoRefusal(.init(listName: "Work", due: jan, start: other), written: jan, writtenStart: nil)
                == "Its date changed since; it is left as it is")
        #expect(RemindersKeys.dueDateUndoRefusal(.init(listName: "Work", due: jan, start: nil), written: jan, writtenStart: nil) == nil)
    }

    /// u puts back a start date that differed from the due date, exactly (David's case,
    /// 2026-12-14: due Jan 14 9:30, start Dec 14 9:30, then "1 month").
    @Test func uPutsBackAStartThatDifferedFromTheDueDate() {
        let calendar = SnoozeTimeTests.calendar
        let jan930 = DateComponents(year: 2027, month: 1, day: 14, hour: 9, minute: 30)
        let dec930 = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 30)
        let written = RemindersKeys.startWritten(dec930, newDue: jan930)
        #expect(written == jan930)
        #expect(RemindersKeys.dueDateUndoRefusal(.init(listName: "Work", due: jan930, start: written), written: jan930, writtenStart: written) == nil)
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(jan930), old: jan930, calendar: calendar,
                                         startBack: .some(dec930), oldStart: dec930) == .undone(RemindersKeys.describeDue(jan930, calendar: calendar)))
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(jan930), old: jan930, calendar: calendar,
                                         startBack: .some(jan930), oldStart: dec930) == .mayHaveChanged("Reminders kept another date"))
    }

    @Test func typedDateLogLinesHoldNoDate() {
        let results: [RemindersKeys.TypedDueDateResult] = [.set("Fri, Nov 20 at 2:00 PM"), .notSet("The selection changed"),
                                                           .restored("Reminders kept another date"), .mayHaveChanged("The new date couldn't be read back")]
        for result in results {
            let line = RemindersKeys.logLine(result)
            #expect(!line.contains("Nov") && !line.contains("2:00"), "\(line)")
        }
        #expect(RemindersKeys.logLine(.set("Fri")) == "set")
    }

    /// u while a typed date can be undone is taken on an outline that isn't the reminder
    /// list: Today emptied when the date moved its reminder out (David, 2026-12-08), or the
    /// sidebar. Typing, a sheet, another window or a modifier still pass it to Reminders.
    @Test func uIsTakenOnAnEmptiedListWhileATypedDateCanBeUndone() {
        var emptied = Self.inList
        emptied.isReminderList = false
        emptied.selectedCount = 0
        #expect(RemindersKeys.refusal(emptied, modifiers: []) == "focus is not the reminder list")
        #expect(RemindersKeys.refusal(emptied, modifiers: [], undoWaiting: true) == nil)
        var sidebar = emptied
        sidebar.isSidebar = true
        #expect(RemindersKeys.refusal(sidebar, modifiers: [], undoWaiting: true) == nil)
        var typing = emptied
        typing.role = "AXTextField"
        #expect(RemindersKeys.refusal(typing, modifiers: [], undoWaiting: true) == "focus is AXTextField, not the reminder list")
        var editable = emptied
        editable.isEditable = true
        #expect(RemindersKeys.refusal(editable, modifiers: [], undoWaiting: true) == "focus is editable")
        var sheet = emptied
        sheet.hasSheetOrPopover = true
        #expect(RemindersKeys.refusal(sheet, modifiers: [], undoWaiting: true) == "a sheet or popover is up")
        var dialog = emptied
        dialog.windowIsStandard = false
        #expect(RemindersKeys.refusal(dialog, modifiers: [], undoWaiting: true) == "the window isn't a standard window")
        #expect(RemindersKeys.refusal(emptied, modifiers: .other, undoWaiting: true) == "a modifier is held")
    }

    /// The tap: u and z are taken on an emptied list only while an undo waits; g's lists always.
    @Test func onlyUZAndGoToAreTakenOffTheListWhileAnUndoWaits() {
        var emptied = Self.inList
        emptied.isReminderList = false
        emptied.selectedCount = 0
        let calls = Calls()
        var waiting = true
        let tap = RemindersKeyTap()
        func takes(_ event: CGEvent) -> Bool {
            tap.takes(type: .keyDown, event: event, ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                      focus: { emptied }, undoWaiting: { waiting }, perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) }, selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in emptied })
        }
        #expect(takes(Self.key("u")))
        #expect(takes(Self.key("z")))
        for key in ["j", "x", "e", "b", "G"] {
            #expect(!takes(Self.key(key)), "\(key)")
        }
        // g u there is still Go To Urgent, never the undo; g t Go To Today.
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("u")))
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("t")))
        // g then a key that isn't Go To (g g needs the list): it goes to Reminders.
        #expect(takes(Self.key("g")))
        #expect(!takes(Self.key("g")))
        // * isn't taken there.
        #expect(!takes(Self.key("*")))
        // No undo waiting: u goes to Reminders too; g still goes to a list.
        waiting = false
        #expect(!takes(Self.key("u")))
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("l")))
        #expect(calls.actions == [.undo, .undo, .goTo("Urgent"), .goTo("Today"), .goToList])
    }

    /// Only keys that change something end a typed date's undo window (David's pick,
    /// 2026-12-08); moving and looking keep it.
    @Test func onlyKeysThatChangeSomethingEndTheUndoWindow() {
        let keeps: [RemindersKeys.Action] = [.next, .previous, .firstReminder, .lastReminder, .goTo("Urgent"), .goToList, .nextList, .previousList,
                                             .selectAll, .selectNone, .showKeys, .undo]
        for action in keeps {
            #expect(!RemindersKeys.endsDueDateUndo(action), "\(action)")
        }
        let ends: [RemindersKeys.Action] = [.complete, .delete, .dueDate, .clearDueDate, .newReminder, .flag, .urgent, .info,
                                            .addTag, .indent, .outdent, .search, .priority("High"), .moveToList]
        for action in ends {
            #expect(RemindersKeys.endsDueDateUndo(action), "\(action)")
        }
        // What perform runs without the reminder list while an undo waits: u and Go To.
        #expect(RemindersKeys.offListRoute(.undo, undoWaiting: true) == .undoTypedDate)
        #expect(RemindersKeys.offListRoute(.goTo("Urgent"), undoWaiting: true) == .goTo("Urgent"))
        #expect(RemindersKeys.offListRoute(.next, undoWaiting: true) == .needsList)
        #expect(RemindersKeys.offListRoute(.undo, undoWaiting: false) == .needsList)
        #expect(RemindersKeys.offListRoute(.goTo("Urgent"), undoWaiting: false) == .needsList)
        // What the tap takes off the list while an undo waits: u, and g with Go To.
        #expect(RemindersKeys.takenOffTheList(.act(.undo)))
        #expect(RemindersKeys.takenOffTheList(.prefix("g")))
        #expect(RemindersKeys.takenOffTheList(.act(.goTo("Urgent"))))
        #expect(!RemindersKeys.takenOffTheList(.prefix("*")))
        #expect(!RemindersKeys.takenOffTheList(.act(.next)))
        #expect(!RemindersKeys.takenOffTheList(.act(.goToList)))
    }

    /// perform's first step: j and Go To keep a waiting undo; e ends it.
    @Test func performKeepsTheUndoForMovingKeysOnly() {
        let record = RemindersKeys.DueDateUndo(reminderID: "id", old: nil, written: DateComponents(year: 2026, month: 11, day: 20), setAt: .now)
        RemindersKeyActions.dueDateUndo = record
        defer { RemindersKeyActions.dueDateUndo = nil }
        let before = RemindersKeyActions.changingKeys
        for action: RemindersKeys.Action in [.next, .previous, .goTo("Urgent"), .lastReminder, .selectNone, .showKeys, .undo] {
            RemindersKeyActions.keyActed(action)
            #expect(RemindersKeyActions.dueDateUndo == record, "\(action)")
        }
        #expect(RemindersKeyActions.changingKeys == before)
        RemindersKeyActions.keyActed(.complete)
        #expect(RemindersKeyActions.dueDateUndo == nil)
        #expect(RemindersKeyActions.changingKeys == before + 1)
    }

    /// ⇧B watches Reminders' Undo, which shows the clear late (old title at 250 ms,
    /// "Undo Due Date Change" by about 1 s, keys.log 2026-12-08), and a u pressed meanwhile
    /// waits for it.
    @Test func shiftBWatchesUndoAndUWaitsForIt() {
        let old = "Undo Change Reminder"
        let clearTitle = RemindersKeys.clearUndoTitle
        #expect(clearTitle == "Undo Due Date Change")
        // The old title still there: look again, until the limit.
        #expect(RemindersKeys.clearCheck(before: old, after: old, waited: 0.25) == .wait)
        #expect(RemindersKeys.clearCheck(before: old, after: nil, waited: 1.9) == .wait)
        #expect(RemindersKeys.clearCheck(before: old, after: old, waited: 2) == .notUndoable)
        #expect(RemindersKeys.clearCheck(before: nil, after: nil, waited: 2) == .notUndoable)
        // The clear's title, new: undoable as soon as it shows.
        #expect(RemindersKeys.clearCheck(before: old, after: clearTitle, waited: 0.1) == .undoable)
        #expect(RemindersKeys.clearCheck(before: nil, after: clearTitle, waited: 0.1) == .undoable)
        // Any other new title is never the clear: no hint, so the hint and u agree.
        #expect(RemindersKeys.clearCheck(before: nil, after: "Undo Typing", waited: 0.1) == .wait)
        #expect(RemindersKeys.clearCheck(before: old, after: "Undo Typing", waited: 2) == .notUndoable)
        // Undo already read the clear's title (an earlier date change): its title can't show
        // the clear arriving, so it counts only after the settle time.
        #expect(RemindersKeys.clearCheck(before: clearTitle, after: clearTitle, waited: 0.1) == .wait)
        #expect(RemindersKeys.clearCheck(before: clearTitle, after: clearTitle, waited: 1.1) == .wait)
        #expect(RemindersKeys.clearCheck(before: clearTitle, after: clearTitle, waited: 1.2) == .undoable)

        // No u: the toast, with the hint only when the clear showed.
        #expect(RemindersKeys.clearOutcome(.undoable, undoRequested: false) == .toast(hint: true))
        #expect(RemindersKeys.clearOutcome(.notUndoable, undoRequested: false) == .toast(hint: false))
        // A u during the watch: Undo is pressed only once the clear is on it, never before.
        #expect(RemindersKeys.clearOutcome(.undoable, undoRequested: true) == .pressUndo)
        #expect(RemindersKeys.clearOutcome(.notUndoable, undoRequested: true) == .undoNotPressed)
        // And then only while Undo reads the clear's title: never typing or another change.
        #expect(RemindersKeys.clearUndoRefusal(undoTitle: clearTitle) == nil)
        #expect(RemindersKeys.clearUndoRefusal(undoTitle: "Undo Typing") == "Reminders' Undo shows another change")
        #expect(RemindersKeys.clearUndoRefusal(undoTitle: nil) == "Reminders' Undo shows another change")

        // What u does: a typed date being written; ⇧B's clear (waiting for Undo, or on it)
        // within its minute; a typed date's minute; else Reminders' own Undo.
        let now = SnoozeTimeTests.wednesday(10)
        let typed = RemindersKeys.DueDateUndo(reminderID: "id", old: nil, written: DateComponents(year: 2026, month: 11, day: 20), setAt: now)
        let watching = RemindersKeys.ClearUndo(before: old, at: now, keys: 1)
        var shown = watching
        shown.shown = true
        #expect(RemindersKeys.undoPlan(settingDueDate: true, clear: watching, typed: typed, now: now) == .waitForTypedDate)
        #expect(RemindersKeys.undoPlan(settingDueDate: false, clear: watching, typed: nil, now: now.addingTimeInterval(0.5)) == .afterClear)
        #expect(RemindersKeys.undoPlan(settingDueDate: false, clear: shown, typed: nil, now: now.addingTimeInterval(30)) == .clearUndo)
        #expect(RemindersKeys.undoPlan(settingDueDate: false, clear: shown, typed: nil, now: now.addingTimeInterval(60)) == .remindersUndo(windowOver: false))
        #expect(RemindersKeys.undoPlan(settingDueDate: false, clear: nil, typed: typed, now: now.addingTimeInterval(5)) == .typedDate(typed))
        #expect(RemindersKeys.undoPlan(settingDueDate: false, clear: nil, typed: typed, now: now.addingTimeInterval(61)) == .remindersUndo(windowOver: true))
        #expect(RemindersKeys.undoPlan(settingDueDate: false, clear: nil, typed: nil, now: now) == .remindersUndo(windowOver: false))
    }

    /// A key that changes something ends ⇧B's clear for u at once, and says when a u that
    /// was waiting for it is dropped; moving keys keep it.
    @Test func aChangingKeyEndsTheClearUndo() {
        var clear = RemindersKeys.ClearUndo(before: nil, at: .now, keys: 0)
        RemindersKeyActions.clearUndo = clear
        defer { RemindersKeyActions.clearUndo = nil }
        #expect(!RemindersKeyActions.keyActed(.next))
        #expect(RemindersKeyActions.clearUndo == clear)
        #expect(!RemindersKeyActions.keyActed(.complete))
        #expect(RemindersKeyActions.clearUndo == nil)
        clear.undoWaiting = true
        RemindersKeyActions.clearUndo = clear
        #expect(RemindersKeyActions.keyActed(.delete))
        #expect(RemindersKeyActions.clearUndo == nil)
        // The clear's minute keeps u taken off the list (a list the clear emptied).
        RemindersKeyActions.clearUndo = clear
        #expect(RemindersKeyActions.dueDateUndoWaiting)
    }

    /// Landing on a list (g Go To, g l, Esc to the list, Esc in search): the first reminder
    /// is selected, as g g, unless a row is already selected; an empty list selects nothing.
    @Test func landingOnAListSelectsTheFirstReminder() {
        // The first reminder only with nothing selected; a selected row, or a selection
        // that can't be read, is left.
        #expect(RemindersKeys.selectsFirstOnLanding(selected: 0))
        #expect(!RemindersKeys.selectsFirstOnLanding(selected: 1))
        #expect(!RemindersKeys.selectsFirstOnLanding(selected: 3))
        #expect(!RemindersKeys.selectsFirstOnLanding(selected: nil))

        // After Go To or g l: land once the list shown differs from the one before, or at
        // the last look; never while focus has moved off the lists.
        let before = RemindersKeys.ListShown(rows: 9, firstTitle: "a")
        let newList = RemindersKeys.ListShown(rows: 46, firstTitle: "b")
        let sameCount = RemindersKeys.ListShown(rows: 9, firstTitle: "b")
        var sidebar = Self.inList
        sidebar.isReminderList = false
        sidebar.isSidebar = true
        #expect(!RemindersKeys.landsNow(before: before, now: before, lastLook: false, focus: Self.inList))
        #expect(RemindersKeys.landsNow(before: before, now: newList, lastLook: false, focus: Self.inList))
        #expect(RemindersKeys.landsNow(before: before, now: sameCount, lastLook: false, focus: Self.inList))
        #expect(RemindersKeys.landsNow(before: before, now: before, lastLook: true, focus: Self.inList))
        #expect(RemindersKeys.landsNow(before: nil, now: newList, lastLook: false, focus: sidebar))
        var search = Self.inList
        search.role = "AXTextField"
        search.subrole = "AXSearchField"
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: search))
        var title = Self.inList
        title.role = "AXTextField"
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: title))
        var editing = Self.inList
        editing.isEditable = true
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: editing))
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: nil))
        // Right after Go To, Reminders leaves focus on its window: still lands.
        var window = Self.inList
        window.role = "AXWindow"
        window.isReminderList = false
        #expect(RemindersKeys.landsNow(before: before, now: newList, lastLook: false, focus: window))
        var windowBehind = window
        windowBehind.hasKeyboard = false
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: windowBehind))
        var dialogWindow = window
        dialogWindow.windowIsStandard = false
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: dialogWindow))
        var windowSheet = window
        windowSheet.hasSheetOrPopover = true
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: windowSheet))
        var windowSearch = window
        windowSearch.role = "AXTextField"
        windowSearch.subrole = "AXSearchField"
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: windowSearch))
        // Without a landing, a key on the window itself still goes to Reminders.
        #expect(RemindersKeys.refusal(window, modifiers: []) == "focus is AXWindow, not the reminder list")
        var otherApp = Self.inList
        otherApp.hasKeyboard = false
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: otherApp))
        var sheet = Self.inList
        sheet.hasSheetOrPopover = true
        #expect(!RemindersKeys.landsNow(before: before, now: newList, lastLook: true, focus: sheet))
    }

    /// After Command-Tab back (or an Undo, or a Go To that didn't land) Reminders leaves focus
    /// on its window, and it stays there until a click (keys.log, 2026-12-14 21:42:09Z and
    /// 21:42:28Z: 4 s and 11 s after "tap on"; David: "if i click a row it works"). With a
    /// reminder selected in the window's list and none being edited, the key is taken and the
    /// list gets the keyboard. Typing can't be taken: a title, notes or search has a text
    /// field focused, never the window.
    @Test func keysActWhenTheWindowHasFocusAndAReminderIsSelected() {
        var window = Self.inList
        window.role = "AXWindow"
        window.isReminderList = false
        window.selectedCount = 0
        window.windowListSelected = 1
        #expect(RemindersKeys.refusal(window, modifiers: []) == nil)
        #expect(RemindersKeys.refusal(window, modifiers: .shift) == nil)
        var none = window
        none.windowListSelected = 0
        #expect(RemindersKeys.refusal(none, modifiers: []) == "focus is AXWindow, not the reminder list")
        var editing = window
        editing.windowListEditing = true
        #expect(RemindersKeys.refusal(editing, modifiers: []) == "a reminder is being edited")
        var title = window
        title.role = "AXTextField"
        #expect(RemindersKeys.refusal(title, modifiers: []) == "focus is AXTextField, not the reminder list")
        var search = window
        search.role = "AXTextField"
        search.subrole = "AXSearchField"
        #expect(RemindersKeys.refusal(search, modifiers: []) != nil)
        var notes = window
        notes.role = "AXTextArea"
        notes.isEditable = true
        #expect(RemindersKeys.refusal(notes, modifiers: []) == "focus is editable")
        #expect(RemindersKeys.refusal(window, modifiers: .other) == "a modifier is held")
        var sheet = window
        sheet.hasSheetOrPopover = true
        #expect(RemindersKeys.refusal(sheet, modifiers: []) == "a sheet or popover is up")
        var behind = window
        behind.hasKeyboard = false
        #expect(RemindersKeys.refusal(behind, modifiers: []) == "Reminders doesn't have the keyboard")
    }

    /// Right after Go To, Reminders leaves focus on its window: while the new list lands, a
    /// key there is taken (not lost, not sent to Reminders) and waits for the list; every
    /// other block holds.
    @Test func keysRightAfterGoToWaitForTheNewList() {
        var window = Self.inList
        window.role = "AXWindow"
        window.isReminderList = false
        window.selectedCount = 0
        #expect(RemindersKeys.refusal(window, modifiers: [], landing: true) == nil)
        #expect(RemindersKeys.refusal(window, modifiers: []) == "focus is AXWindow, not the reminder list")
        var behind = window
        behind.hasKeyboard = false
        #expect(RemindersKeys.refusal(behind, modifiers: [], landing: true) == "Reminders doesn't have the keyboard")
        var sheet = window
        sheet.hasSheetOrPopover = true
        #expect(RemindersKeys.refusal(sheet, modifiers: [], landing: true) == "a sheet or popover is up")
        var dialog = window
        dialog.windowIsStandard = false
        #expect(RemindersKeys.refusal(dialog, modifiers: [], landing: true) == "the window isn't a standard window")
        #expect(RemindersKeys.refusal(window, modifiers: .other, landing: true) == "a modifier is held")
        var search = window
        search.role = "AXTextField"
        search.subrole = "AXSearchField"
        #expect(RemindersKeys.refusal(search, modifiers: [], landing: true) == "focus is AXTextField, not the reminder list")
        var sidebar = Self.inList
        sidebar.isReminderList = false
        sidebar.isSidebar = true
        #expect(RemindersKeys.refusal(sidebar, modifiers: [], landing: true) == "focus is the sidebar")

        // The tap: j, k and g t on the window are taken while landing, and pass otherwise.
        var at = Date(timeIntervalSince1970: 1000)
        let calls = Calls()
        var landing = true
        let tap = RemindersKeyTap()
        func takes(_ event: CGEvent) -> Bool {
            tap.takes(type: .keyDown, event: event, ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                      focus: { window }, undoWaiting: { false }, landing: { landing },
                      perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) }, selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in window }, now: { at })
        }
        #expect(takes(Self.key("j")))
        #expect(takes(Self.key("k")))
        #expect(takes(Self.key("g")))
        #expect(takes(Self.key("t")))
        landing = false
        // Not landing, nothing selected: j selects the first reminder (David, 2026-12-14).
        #expect(takes(Self.key("j")))
        #expect(calls.firstSelected == ["j"])
        #expect(calls.actions == [.next, .previous, .goTo("Today")])
        at += 2

        // Only the moves and the g lists wait; any other key on the window goes to Reminders.
        landing = true
        #expect(!takes(Self.key("x")))
        #expect(!takes(Self.key("e")))
        #expect(takes(Self.key("G")))
        #expect(calls.actions == [.next, .previous, .goTo("Today"), .lastReminder])
        #expect(RemindersKeys.waitsForLanding(.prefix("g")))
        #expect(!RemindersKeys.waitsForLanding(.prefix("*")))
        #expect(!RemindersKeys.waitsForLanding(.act(.delete)))
        #expect(RemindersKeys.waitsForLanding(.act(.goToList)))
        #expect(!RemindersKeys.waitsForLanding(.act(.undo)))
    }

    /// While a list lands, a move waits and any other key goes on; at the end the keys run in
    /// order, the ones after a Go To wait for its list, and none runs once focus has left
    /// the list. Never calls `perform` or reads Reminders: focus and run are stand-ins.
    @Test func waitingKeysRunInOrderOnceTheListLands() {
        defer {
            RemindersKeyActions.landingSince = nil
            RemindersKeyActions.keysWhileLanding = []
        }
        RemindersKeyActions.keysWhileLanding = []
        RemindersKeyActions.landingSince = nil
        #expect(!RemindersKeyActions.waitForLanding(.next))
        let first = Date.now
        RemindersKeyActions.landingSince = first
        #expect(!RemindersKeyActions.waitForLanding(.delete))
        #expect(RemindersKeyActions.waitForLanding(.next))
        #expect(RemindersKeyActions.waitForLanding(.goTo("All")))
        #expect(RemindersKeyActions.waitForLanding(.previous))
        #expect(RemindersKeyActions.waitForLanding(.lastReminder))
        #expect(RemindersKeyActions.keysWhileLanding == [.next, .goTo("All"), .previous, .lastReminder])
        // After a key that waits, any key waits too, so x never acts before an earlier j.
        #expect(RemindersKeyActions.waitForLanding(.delete))
        RemindersKeyActions.keysWhileLanding.removeLast()

        // Landed: j runs, then Go To starts the next landing; k and G wait for it.
        var ran: [RemindersKeys.Action] = []
        let second = first.addingTimeInterval(1)
        RemindersKeyActions.finishLanding(first, focus: { Self.inList }, ownPanelIsUp: { false }, run: { action in
            ran.append(action)
            if case .goTo = action { RemindersKeyActions.landingSince = second }
        })
        #expect(ran == [.next, .goTo("All")])
        #expect(RemindersKeyActions.keysWhileLanding == [.previous, .lastReminder])
        #expect(RemindersKeyActions.landingSince == second)

        // Another landing's end changes nothing.
        RemindersKeyActions.finishLanding(first, focus: { Self.inList }, ownPanelIsUp: { false }, run: { ran.append($0) })
        #expect(ran.count == 2)

        // That list is empty or David has gone on: focus is the window, or another app; the
        // keys are dropped, none runs.
        var window = Self.inList
        window.role = "AXWindow"
        RemindersKeyActions.finishLanding(second, focus: { window }, ownPanelIsUp: { false }, run: { ran.append($0) })
        #expect(ran.count == 2)
        #expect(RemindersKeyActions.keysWhileLanding.isEmpty)
        #expect(!RemindersKeyActions.landing)
        RemindersKeyActions.landingSince = first
        RemindersKeyActions.keysWhileLanding = [.next]
        var otherApp = Self.inList
        otherApp.hasKeyboard = false
        RemindersKeyActions.finishLanding(first, focus: { otherApp }, ownPanelIsUp: { false }, run: { ran.append($0) })
        #expect(ran.count == 2)

        // A key that opens one of OpenShelf's panels (b's Due Date prompt): the keys after it
        // are dropped, never typed at Reminders.
        var panelUp = false
        RemindersKeyActions.landingSince = first
        RemindersKeyActions.keysWhileLanding = [.next, .dueDate, .priority("Medium")]
        RemindersKeyActions.finishLanding(first, focus: { Self.inList }, ownPanelIsUp: { panelUp }, run: { action in
            ran.append(action)
            if action == .dueDate { panelUp = true }
        })
        #expect(Array(ran.dropFirst(2)) == [.next, .dueDate])
        ran = Array(ran.prefix(2))

        // A Go To that waited while a typed date's undo waits still runs on the sidebar (g u
        // on an emptied list), as the tap takes it there.
        RemindersKeyActions.dueDateUndo = RemindersKeys.DueDateUndo(reminderID: "id", old: nil,
                                                                    written: DateComponents(day: 1), setAt: .now)
        defer { RemindersKeyActions.dueDateUndo = nil }
        var sidebar = Self.inList
        sidebar.isReminderList = false
        sidebar.isSidebar = true
        RemindersKeyActions.landingSince = first
        RemindersKeyActions.keysWhileLanding = [.goTo("Urgent"), .next]
        RemindersKeyActions.finishLanding(first, focus: { sidebar }, ownPanelIsUp: { false }, run: { ran.append($0) })
        #expect(Array(ran.dropFirst(2)) == [.goTo("Urgent")])
    }

    /// u right after a typed date: when it puts the old date back, and when it doesn't.
    @Test func uUndoesATypedDateRightAfter() {
        let calendar = SnoozeTimeTests.calendar
        let setAt = SnoozeTimeTests.wednesday(10)
        let zone = TimeZone(identifier: "Europe/Paris")!
        let written = DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 20, hour: 14, minute: 0)
        let dateAndTime = DateComponents(timeZone: zone, year: 2026, month: 11, day: 18, hour: 9, minute: 30)
        let dateOnly = DateComponents(year: 2026, month: 11, day: 18)
        func undo(old: DateComponents?) -> RemindersKeys.DueDateUndo {
            RemindersKeys.DueDateUndo(reminderID: "id", old: old, written: written, setAt: setAt)
        }
        func refusal(_ due: DateComponents?, completed: Bool = false, repeats: Bool = false) -> String? {
            RemindersKeys.dueDateUndoRefusal(.init(listName: "Home", completed: completed, repeats: repeats, due: due), written: written, writtenStart: nil)
        }

        // Within the minute u puts the old date back, whatever is selected now: the
        // reminder may have left the list shown. After it, or with nothing typed, u is
        // Reminders' own Undo. (A key that changes something ends the window before u: keyActed.)
        #expect(RemindersKeys.undoesDueDate(undo(old: nil), now: setAt.addingTimeInterval(5)))
        #expect(RemindersKeys.undoesDueDate(undo(old: dateOnly), now: setAt.addingTimeInterval(59)))
        #expect(!RemindersKeys.undoesDueDate(undo(old: nil), now: setAt.addingTimeInterval(60)))
        #expect(!RemindersKeys.undoesDueDate(undo(old: nil), now: setAt.addingTimeInterval(-1)))
        #expect(!RemindersKeys.undoesDueDate(nil, now: setAt))

        // The write back: date to date, none to date (back to none), date-only kept date-only.
        for old in [dateAndTime, dateOnly] {
            #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(old), old: old, calendar: calendar, startBack: .some(nil), oldStart: nil)
                    == .undone(RemindersKeys.describeDue(old, calendar: calendar)))
        }
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(nil), old: nil, calendar: calendar, startBack: .some(nil), oldStart: nil) == .undone("no date"))
        // Date-only must not come back with a time, nor no date with one.
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(DateComponents(year: 2026, month: 11, day: 18, hour: 0, minute: 0)),
                                         old: dateOnly, calendar: calendar, startBack: .some(nil), oldStart: nil) == .mayHaveChanged("Reminders kept another date"))
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: .some(dateOnly), old: nil, calendar: calendar, startBack: .some(nil), oldStart: nil)
                == .mayHaveChanged("Reminders kept another date"))
        #expect(RemindersKeys.undoResult(saveError: nil, readBack: nil, old: dateOnly, calendar: calendar, startBack: .some(nil), oldStart: nil)
                == .mayHaveChanged("The old date couldn't be read back"))
        #expect(RemindersKeys.undoResult(saveError: "EKError 3", readBack: nil, old: dateOnly, calendar: calendar, startBack: .some(nil), oldStart: nil)
                == .notUndone("Reminders didn't take the date (EKError 3)"))

        // The reminder still has the date written: it may be put back.
        #expect(refusal(written) == nil)
        #expect(refusal(DateComponents(timeZone: zone, year: 2026, month: 11, day: 20, hour: 14, minute: 0, second: 0)) == nil)
        // Its date changed elsewhere since: never overwritten.
        #expect(refusal(DateComponents(year: 2026, month: 11, day: 20, hour: 15, minute: 0)) == "Its date changed since; it is left as it is")
        #expect(refusal(DateComponents(year: 2026, month: 11, day: 20)) == "Its date changed since; it is left as it is")
        #expect(refusal(nil) == "Its date changed since; it is left as it is")
        #expect(refusal(written, completed: true) == "This reminder is completed")
        #expect(refusal(written, repeats: true) == "This reminder repeats")
        #expect(RemindersKeys.dueDateUndoRefusal(nil, written: written, writtenStart: nil) == "Reminders' data no longer has this reminder")

        // What the toast says was put back: date to date, date-only, and no date.
        #expect(RemindersKeys.describeDue(DateComponents(timeZone: calendar.timeZone, year: 2026, month: 11, day: 18, hour: 9, minute: 30), calendar: calendar)
                == "Wed, Nov 18 at 9:30 AM")
        #expect(RemindersKeys.describeDue(dateOnly, calendar: calendar) == "Wed, Nov 18")
        #expect(RemindersKeys.describeDue(nil, calendar: calendar) == "no date")
        // A time saved in another zone is shown on David's clock.
        let paris9 = calendar.date(from: DateComponents(timeZone: zone, year: 2026, month: 11, day: 18, hour: 9, minute: 30))!
        #expect(RemindersKeys.describeDue(dateAndTime, calendar: calendar) == RemindersKeys.describeDue(paris9, setsTime: true, calendar: calendar))

        #expect(RemindersKeys.dueDateUndoToast(.undone("Wed, Nov 18")) == ("Due Date undone", "Back to Wed, Nov 18"))
        #expect(RemindersKeys.dueDateUndoToast(.undone("no date")) == ("Due Date undone", "Back to no date"))
        #expect(RemindersKeys.dueDateUndoToast(.notUndone("This reminder is completed")) == ("Due Date not undone", "This reminder is completed"))
        #expect(RemindersKeys.dueDateUndoToast(.mayHaveChanged("Reminders kept another date")) == ("Due Date may have changed", "Reminders kept another date; check the reminder"))
        for result: RemindersKeys.DueDateUndoResult in [.undone("Wed, Nov 18 at 9:30 AM"), .notUndone("x"), .mayHaveChanged("y")] {
            let line = RemindersKeys.logLine(result)
            #expect(!line.contains("Nov") && !line.contains("9:30"), "\(line)")
        }
    }

    /// Return in the prompt hands back what was typed; a preset hands back nothing.
    @Test func thePromptKeepsTheTypedText() {
        let prompt = SnoozePrompt(title: "Due Date", menuPresets: RemindersKeys.duePresets, closesWhenLeft: true)
        prompt.calendar = SnoozeTimeTests.calendar
        prompt.now = { SnoozeTimeTests.wednesday(10) }
        var typed: [String] = []
        prompt.prepare(onChoose: { _ in typed.append(prompt.chosenText) }, onMenuPreset: { _ in typed.append(prompt.chosenText) })
        prompt.promptField.stringValue = "fri 2pm"
        _ = prompt.control(prompt.promptField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        prompt.prepare(onChoose: { _ in typed.append(prompt.chosenText) }, onMenuPreset: { _ in typed.append(prompt.chosenText) })
        prompt.choosePreset(0)
        #expect(typed == ["fri 2pm", ""])
    }

    @Test func controlNAndPAreJAndK() {
        let calls = Calls()
        #expect(takes(Self.key("\u{0E}", flags: .maskControl), focus: Self.inList, calls: calls))
        #expect(takes(Self.key("\u{10}", flags: .maskControl), focus: Self.inList, calls: calls))
        #expect(calls.actions == [.next, .previous])
    }

    @Test func ownPanelGetsEveryKeyAndHelpClosesOnAny() {
        let calls = Calls()
        // The Due Date prompt has the keyboard: its digits and Esc are its own.
        #expect(!takes(Self.key("1"), focus: Self.inList, ownPanel: true, calls: calls))
        #expect(!takes(Self.key("x"), focus: Self.inList, ownPanel: true, calls: calls))
        // Help open: any key closes it; in the list the key is taken and does nothing.
        #expect(takes(Self.key("x"), focus: Self.inList, helpOpen: true, calls: calls))
        // Help open while typing in a title: the key still goes to Reminders.
        var typing = Self.inList
        typing.role = "AXTextField"
        #expect(!takes(Self.key("e"), focus: typing, helpOpen: true, calls: calls))
        #expect(calls.actions.isEmpty)
    }

    @Test func heldKeysDoNotRepeatExceptJAndK() {
        let calls = Calls()
        let held = Self.key("x")
        held.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(takes(Self.key("x"), focus: Self.inList, calls: calls))
        #expect(takes(held, focus: Self.inList, calls: calls))
        #expect(takes(held, focus: Self.inList, calls: calls))
        let heldJ = Self.key("j")
        heldJ.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(takes(heldJ, focus: Self.inList, calls: calls))
        #expect(calls.actions == [.delete, .next])
    }

    // MARK: ⌘J and ⌘K

    static func held(_ text: String, flags: CGEventFlags = []) -> CGEvent {
        let event = key(text, flags: flags)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        return event
    }

    /// `inList` with another role, and what else `change` sets.
    static func at(_ role: String?, _ change: (inout RemindersKeys.Focus) -> Void = { _ in }) -> RemindersKeys.Focus {
        var focus = inList
        focus.role = role
        focus.isReminderList = false
        change(&focus)
        return focus
    }

    /// One tap, its focus and landing set by the test.
    @MainActor final class ListTap {
        let tap = RemindersKeyTap()
        let calls = Calls()
        var focus: RemindersKeys.Focus? = RemindersKeysTests.inList
        var landing = false, helpOpen = false, ownPanel = false, helpClosed = 0
        var notes: [String] = []
        init() { tap.note = { [unowned self] in notes.append($0) } }
        func takes(_ event: CGEvent) -> Bool {
            tap.takes(type: .keyDown, event: event, ownPanelHasKeyboard: ownPanel, helpIsOpen: helpOpen, closeHelp: { self.helpClosed += 1 },
                      focus: { self.focus }, undoWaiting: { false }, landing: { self.landing }, perform: { self.calls.actions.append($0) },
                      escape: { self.calls.escapes.append($0) }, selectFirst: { self.calls.firstSelected.append($0) }, moveFocus: { $0 })
        }
    }

    /// ⌘J and ⌘K, with Caps Lock or fn too; any other modifier leaves the key to Reminders
    /// (⌥⌘K is its Next Week), and plain j and k are as before.
    @Test func commandJAndKMoveThroughTheLists() {
        let tap = ListTap()
        #expect(tap.takes(Self.key("j", flags: .maskCommand)))
        #expect(tap.takes(Self.key("k", flags: .maskCommand)))
        #expect(tap.takes(Self.key("K", flags: [.maskCommand, .maskAlphaShift])))
        #expect(tap.takes(Self.key("j", flags: [.maskCommand, .maskSecondaryFn])))
        #expect(tap.calls.actions == [.nextList, .previousList, .previousList, .nextList])
        for extra: CGEventFlags in [.maskShift, .maskAlternate, .maskControl] {
            for key in ["j", "k"] { #expect(!tap.takes(Self.key(key, flags: [.maskCommand, extra])), "\(key) \(extra)") }
        }
        for key in ["e", "x", "n", "t"] { #expect(!tap.takes(Self.key(key, flags: .maskCommand)), "\(key)") }
        #expect(tap.calls.actions.count == 4)
        #expect(tap.takes(Self.key("j")))
        #expect(tap.takes(Self.key("k")))
        #expect(Array(tap.calls.actions.suffix(2)) == [.next, .previous])
        // After g: the list key, not g j, and the g is over.
        #expect(tap.takes(Self.key("g")))
        #expect(tap.takes(Self.key("j", flags: .maskCommand)))
        #expect(tap.takes(Self.key("s")))
        #expect(Array(tap.calls.actions.suffix(2)) == [.nextList, .flag])
    }

    /// Reminders' own ⌘K sets the due date to This Weekend, so it is let through only where a
    /// text field, a sheet or popover, a dialog or another app was seen; unread is never that.
    @Test func commandKIsLetThroughOnlyWhereItBelongs() {
        let sidebar = Self.at("AXOutline") { $0.isSidebar = true }
        let window = Self.at("AXWindow"), selected = Self.at("AXWindow") { $0.windowListSelected = 1 }
        // The reminder list, an emptied one, the sidebar, the window itself.
        for focus in [Self.inList, Self.at("AXOutline"), sidebar, window, selected, Self.at("AXWindow") { $0.windowListUnread = true }] {
            #expect(RemindersKeys.listKeyPlan(focus) == .act, "\(focus)")
        }
        // Unread, a reminder that still looks edited with the window focused, or a button or
        // another part of the window.
        #expect(RemindersKeys.listKeyPlan(nil) == .drop("focus can't be read"))
        #expect(RemindersKeys.listKeyPlan(Self.at(nil)) == .drop("focus can't be read"))
        let editing = Self.at("AXWindow") { $0.windowListSelected = 1; $0.windowListEditing = true }
        #expect(RemindersKeys.listKeyPlan(editing) == .drop("a reminder is being edited"))
        for role in ["AXButton", "AXGroup", "AXScrollArea", "AXCell"] {
            #expect(RemindersKeys.listKeyPlan(Self.at(role)) == .drop("focus is \(role), not a list or the window"))
        }
        // Typing: a title, notes, a list's name, the search field.
        for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"] {
            #expect(RemindersKeys.listKeyPlan(Self.at(role)) == .pass("focus is a text field"), "\(role)")
        }
        #expect(RemindersKeys.listKeyPlan(Self.at("AXOutline") { $0.isEditable = true }) == .pass("focus is a text field"))
        for role in ["AXPopover", "AXSheet"] { #expect(RemindersKeys.listKeyPlan(Self.at(role)) == .pass("a sheet or popover is up")) }

        // The three reads: each seen lets the key through; each that failed drops it, though
        // the plain keys pass either way.
        func reads(_ keyboard: Bool?, _ subrole: String?, _ sheet: Bool?) -> RemindersKeys.Focus {
            var focus = Self.inList
            focus.setReads(keyboard: keyboard, windowSubrole: subrole, sheetOrPopover: sheet)
            return focus
        }
        let standard = "AXStandardWindow"
        #expect(RemindersKeys.listKeyPlan(reads(true, standard, false)) == .act)
        #expect(RemindersKeys.refusal(reads(true, standard, false), modifiers: []) == nil)
        #expect(RemindersKeys.listKeyPlan(reads(false, standard, false)) == .pass("Reminders doesn't have the keyboard"))
        #expect(RemindersKeys.listKeyPlan(reads(true, standard, true)) == .pass("a sheet or popover is up"))
        #expect(RemindersKeys.listKeyPlan(reads(true, "AXDialog", false)) == .pass("the window isn't a standard window"))
        for unread in [reads(nil, standard, false), reads(true, nil, false), reads(true, standard, nil), reads(nil, nil, nil)] {
            #expect(RemindersKeys.listKeyPlan(unread) == .drop("Reminders can't be read"), "\(unread)")
            #expect(RemindersKeys.refusal(unread, modifiers: []) != nil)
        }

        // The tap: dropped keys are taken and do nothing.
        let tap = ListTap()
        let commandK = Self.key("k", flags: .maskCommand)
        tap.focus = sidebar
        #expect(tap.takes(commandK))
        #expect(tap.calls.actions == [.previousList])
        tap.focus = nil
        #expect(tap.takes(commandK))
        #expect(tap.notes == ["list key taken, nothing done: focus can't be read"])
        tap.focus = reads(true, standard, nil)
        #expect(tap.takes(commandK))
        tap.focus = reads(true, standard, true)
        #expect(!tap.takes(commandK))
        tap.focus = Self.at("AXTextField")
        #expect(!tap.takes(commandK))
        #expect(tap.calls.actions == [.previousList])
        // Right after j selected the first reminder, when other keys pass.
        let fresh = ListTap()
        fresh.focus = Self.sidebarNothingSelected
        #expect(fresh.takes(Self.key("j")))
        #expect(fresh.calls.firstSelected == ["j"])
        #expect(!fresh.takes(Self.key("e")))
        #expect(fresh.takes(commandK))
        #expect(fresh.calls.actions == [.previousList])
    }

    /// The key list open: ⌘K closes it and does no more. An OpenShelf prompt gets its own keys.
    @Test func commandKWithAnOpenShelfPanelUp() {
        let tap = ListTap()
        tap.helpOpen = true
        #expect(tap.takes(Self.key("k", flags: .maskCommand)))
        #expect(tap.helpClosed == 1)
        tap.focus = Self.at("AXTextField")
        #expect(!tap.takes(Self.key("k", flags: .maskCommand)))
        #expect(tap.helpClosed == 2)
        tap.helpOpen = false
        tap.ownPanel = true
        tap.focus = Self.inList
        #expect(!tap.takes(Self.key("k", flags: .maskCommand)))
        #expect(tap.calls.actions.isEmpty)
    }

    /// Held, ⌘J goes on once each list has landed; its repeats never reach Reminders, nor a
    /// title focused meanwhile, and with ⌘ let go first the j does nothing.
    @Test func heldCommandJWaitsForEachList() {
        let tap = ListTap()
        let repeated = Self.held("j", flags: .maskCommand)
        #expect(tap.takes(Self.key("j", flags: .maskCommand)))
        tap.landing = true
        #expect(tap.takes(repeated))
        #expect(tap.takes(repeated))
        #expect(tap.calls.actions == [.nextList])
        tap.landing = false
        #expect(tap.takes(repeated))
        #expect(tap.calls.actions == [.nextList, .nextList])
        #expect(tap.takes(Self.held("j")))
        tap.focus = Self.at("AXTextField")
        #expect(tap.takes(repeated))
        #expect(tap.takes(Self.held("j")))
        #expect(tap.calls.actions == [.nextList, .nextList])
        // A new press is a new key: the title gets it, and its repeats.
        #expect(!tap.takes(Self.key("j", flags: .maskCommand)))
        #expect(!tap.takes(repeated))
        // A fast second press, not a repeat, acts while the first list lands.
        tap.focus = Self.inList
        tap.landing = true
        #expect(tap.takes(Self.key("j", flags: .maskCommand)))
        #expect(tap.calls.actions == [.nextList, .nextList, .nextList])
    }

    /// The sidebar of Check Reminders look 1: tiles, a heading, eight lists, Recently
    /// Deleted, Tags, the buttons; and a group between two lists.
    @Test func listsAreSteppedThroughAndWrap() {
        func row(_ current: Int?, _ step: Int, lists: Set<Int> = Set(2...9), count: Int = 13) -> Int? {
            RemindersKeys.listRow(current: current, step: step, count: count, isList: lists.contains)
        }
        #expect(row(2, 1) == 3)
        #expect(row(3, -1) == 2)
        #expect(row(9, 1) == 2)
        #expect(row(2, -1) == 9)
        // A tile is shown, so no row is selected.
        #expect(row(nil, 1) == 2)
        #expect(row(nil, -1) == 9)
        // From Recently Deleted or a heading.
        #expect(row(10, 1) == 2)
        #expect(row(10, -1) == 9)
        #expect(row(1, 1) == 2)
        #expect(row(1, -1) == 9)
        // Over a group's heading; every list once, then round.
        let grouped: Set<Int> = [2, 4, 5]
        #expect(row(2, 1, lists: grouped) == 4)
        #expect(row(4, -1, lists: grouped) == 2)
        var seen: [Int] = [], at: Int?
        for _ in 0..<4 { at = row(at, 1, lists: grouped); seen.append(at ?? -1) }
        #expect(seen == [2, 4, 5, 2])
        // One list, or none.
        #expect(row(2, 1, lists: [2]) == 2)
        #expect(row(2, -1, lists: [2]) == 2)
        #expect(row(nil, 1, lists: [2]) == 2)
        #expect(row(nil, 1, lists: []) == nil)
        #expect(row(nil, 1, lists: [], count: 0) == nil)
        func move(selected: Int?, _ current: Int?, lists: Set<Int> = Set(2...9)) -> RemindersKeys.ListMove {
            RemindersKeys.listMove(selected: selected, current: current, step: 1, count: 13, isList: lists.contains)
        }
        #expect(move(selected: 1, 3) == .go(4))
        #expect(move(selected: 0, nil) == .go(2))
        #expect(move(selected: 1, 2, lists: [2]) == .onlyList)
        // Unread, a selected row that isn't there, or no lists: never a guess.
        #expect(move(selected: nil, nil) == .refused("the sidebar's selection can't be read", toast: "Reminders' sidebar can't be read"))
        #expect(move(selected: 1, nil) == .refused("the selected row isn't among the sidebar's rows", toast: "Reminders' sidebar can't be read"))
        #expect(move(selected: 0, nil, lists: []) == .refused("no row of 13 in the sidebar reads as a list", toast: "The sidebar shows no lists"))
    }

    /// Pressed again while the list before lands: only the last look counts, since the list
    /// in between may show up first.
    @Test func aSecondListKeyLandsOnlyOnTheLastLook() {
        #expect(RemindersKeys.landingLooks(chained: false) == RemindersKeys.landingChecks)
        #expect(RemindersKeys.landingLooks(chained: true) == [0.8])
    }

    /// In an empty list Reminders leaves focus on its window with nothing selected (keys.log,
    /// 2026-12-23 19:10:30Z): g l and the other g lists are taken there, and ⌘J and ⌘K.
    @Test func gGoesToAListFromAnEmptyOne() {
        let empty = Self.at("AXWindow") { $0.selectedCount = 0 }
        let lists: [(String, RemindersKeys.Action)] = [("l", .goToList), ("t", .goTo("Today")), ("s", .goTo("Scheduled")), ("a", .goTo("All")),
                                                       ("f", .goTo("Flagged")), ("u", .goTo("Urgent")), ("c", .goTo("Completed")), ("A", .goTo("Assigned to Me"))]
        for (key, action) in lists {
            let tap = ListTap()
            tap.focus = empty
            #expect(tap.takes(Self.key("g")), "g \(key)")
            #expect(tap.takes(Self.key(key, flags: key == "A" ? .maskShift : [])), "g \(key)")
            #expect(tap.calls.actions == [action])
        }
        let tap = ListTap()
        tap.focus = empty
        #expect(tap.takes(Self.key("j", flags: .maskCommand)))
        #expect(tap.takes(Self.key("k", flags: .maskCommand)))
        #expect(tap.calls.actions == [.nextList, .previousList])
        // Every other key there still goes to Reminders: l alone moves a reminder to a list.
        for key in ["l", "x", "e", "G", "*", "u"] { #expect(!tap.takes(Self.key(key)), "\(key)") }
        // One that waited for the empty list to land runs too.
        defer {
            RemindersKeyActions.landingSince = nil
            RemindersKeyActions.keysWhileLanding = []
        }
        let since = Date.now
        var ran: [RemindersKeys.Action] = []
        RemindersKeyActions.landingSince = since
        RemindersKeyActions.keysWhileLanding = [.goToList]
        RemindersKeyActions.finishLanding(since, focus: { empty }, ownPanelIsUp: { false }, run: { ran.append($0) })
        #expect(ran == [.goToList])
        // Never from a field, a sheet, a dialog, another app, a reminder being edited or an
        // unread list.
        for refused in [Self.at("AXTextField"), Self.at("AXWindow") { $0.hasSheetOrPopover = true }, Self.at("AXWindow") { $0.windowIsStandard = false },
                        Self.at("AXWindow") { $0.hasKeyboard = false }, Self.at("AXWindow") { $0.windowListUnread = true },
                        Self.at("AXWindow") { $0.windowListSelected = 1; $0.windowListEditing = true }] {
            #expect(RemindersKeys.refusal(refused, modifiers: [], goesToList: true) != nil, "\(refused)")
        }
        #expect(RemindersKeys.refusal(empty, modifiers: .other, goesToList: true) == "a modifier is held")
    }

    /// With a list in the sidebar highlighted, g starts a command (David, 2026-12-23: "yes");
    /// a g within a second of another key there is part of a list's name.
    @Test func gGoesToAListFromTheSidebar() {
        var at = Date(timeIntervalSince1970: 1000), focus = Self.sidebarNothingSelected
        let calls = Calls(), tap = RemindersKeyTap()
        func takes(_ text: String, undoWaiting: Bool = false) -> Bool {
            tap.takes(type: .keyDown, event: Self.key(text), ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                      focus: { focus }, undoWaiting: { undoWaiting }, landing: { false }, perform: { calls.actions.append($0) },
                      escape: { calls.escapes.append($0) }, selectFirst: { calls.firstSelected.append($0) }, moveFocus: { _ in focus }, now: { at })
        }
        // With a reminder selected in the list beside it, or none.
        for selected in [0, 1] {
            focus.windowListSelected = selected
            #expect(takes("g"))
            #expect(takes("l"))
            #expect(takes("g"))
            #expect(takes("t"))
        }
        #expect(calls.actions == [.goToList, .goTo("Today"), .goToList, .goTo("Today")])
        // "dog": the g is typed; after a pause g is a command again.
        #expect(!takes("d"))
        at += 0.3
        #expect(!takes("o"))
        at += 0.3
        #expect(!takes("g"))
        at += 1.1
        #expect(takes("g"))
        #expect(takes("l"))
        // While a typed date can be undone, g is taken at once, as before.
        #expect(!takes("d"))
        #expect(takes("g", undoWaiting: true))
        #expect(takes("u", undoWaiting: true))
        #expect(Array(calls.actions.suffix(2)) == [.goToList, .goTo("Urgent")])
        // In the reminder list there is no name to type: g right after another key is taken.
        at += 2
        focus = Self.inList
        #expect(!takes("w"))
        #expect(takes("g"))
        #expect(takes("l"))
    }

    /// Right after ⌘J, the reminder still selected is in the list just left: x, e and the other
    /// keys on the selection do nothing until the next list shows. After Go To they are as before.
    @Test func keysOnTheSelectionDoNothingUntilTheListShows() {
        defer {
            RemindersKeyActions.landingSince = nil
            RemindersKeyActions.landingByListKey = false
        }
        RemindersKeyActions.landingSince = .now
        RemindersKeyActions.landingByListKey = true
        for action: RemindersKeys.Action in [.delete, .complete, .dueDate, .clearDueDate, .flag, .priority("High"), .moveToList] {
            #expect(RemindersKeyActions.isTooSoon(action), "\(action)")
        }
        for action: RemindersKeys.Action in [.next, .nextList, .previousList, .goTo("Today"), .undo, .search, .newReminder] {
            #expect(!RemindersKeyActions.isTooSoon(action), "\(action)")
        }
        RemindersKeyActions.landingByListKey = false
        #expect(!RemindersKeyActions.isTooSoon(.delete))
        RemindersKeyActions.landingByListKey = true
        RemindersKeyActions.landingSince = nil
        #expect(!RemindersKeyActions.isTooSoon(.delete))
    }

    /// A list key acts at once while a list lands, but never before a key typed earlier; one
    /// that waited runs from an empty list too, where j is refused, and never in a text field.
    @Test func listKeysAndWaitingKeysKeepTheirOrder() {
        defer {
            RemindersKeyActions.landingSince = nil
            RemindersKeyActions.keysWhileLanding = []
        }
        let since = Date.now
        RemindersKeyActions.keysWhileLanding = []
        RemindersKeyActions.landingSince = since
        #expect(!RemindersKeyActions.waitForLanding(.nextList))
        #expect(RemindersKeyActions.waitForLanding(.next))
        #expect(RemindersKeyActions.waitForLanding(.nextList))
        #expect(RemindersKeyActions.keysWhileLanding == [.next, .nextList])
        func ran(_ keys: [RemindersKeys.Action], at focus: RemindersKeys.Focus) -> [RemindersKeys.Action] {
            var ran: [RemindersKeys.Action] = []
            RemindersKeyActions.landingSince = since
            RemindersKeyActions.keysWhileLanding = keys
            RemindersKeyActions.finishLanding(since, focus: { focus }, ownPanelIsUp: { false }, run: { ran.append($0) })
            return ran
        }
        #expect(ran([.next, .nextList], at: Self.inList) == [.next, .nextList])
        #expect(ran([.nextList, .previousList], at: Self.at("AXWindow")) == [.nextList, .previousList])
        #expect(ran([.next, .nextList], at: Self.at("AXWindow")).isEmpty)
        #expect(ran([.previousList], at: Self.at("AXTextField")).isEmpty)
        #expect(ran([.previousList], at: Self.at("AXOutline") { $0.hasSheetOrPopover = true }).isEmpty)
    }

    /// j, k, g g and G that find no row say why in keys.log, with row numbers and no title
    /// (2026-12-14 23:02:43Z: j was taken and nothing moved, with no line).
    @Test func aMoveThatFindsNoRowSaysWhy() {
        #expect(RemindersKeys.noTargetReason(current: 4, step: 1, count: 45) == "no row after row 5 of 45 reads as a reminder")
        #expect(RemindersKeys.noTargetReason(current: 4, step: -1, count: 45) == "no row before row 5 of 45 reads as a reminder")
        #expect(RemindersKeys.noTargetReason(current: nil, step: 1, count: 45) == "no row of 45 reads as a reminder")
        #expect(RemindersKeys.noTargetReason(current: 44, step: 1, count: 45) == "no row after row 45 of 45 reads as a reminder")
        #expect(RemindersKeys.noTargetReason(current: nil, step: 1, count: 0) == "the list has no rows")
    }

    @Test func passedKeysAreLoggedOnceAMinuteWithoutTheKey() {
        var lines: [String] = []
        let tap = RemindersKeyTap()
        tap.note = { lines.append($0) }
        var typing = Self.inList
        typing.role = "AXTextField"
        for letter in ["e", "x", "j", "u"] {
            _ = tap.takes(type: .keyDown, event: Self.key(letter), ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                          focus: { typing }, perform: { _ in }, escape: { _ in }, selectFirst: { _ in Issue.record("no first reminder here") }, moveFocus: { _ in typing })
        }
        #expect(lines.count == 1)
        #expect(lines.allSatisfy { !$0.contains("key e") && !$0.contains("key x") })
    }

    @Test func escapeIsTakenOnlyWithAPlan() {
        let calls = Calls()
        var several = Self.inList
        several.selectedCount = 2
        #expect(takes(Self.key("\u{1b}"), focus: several, calls: calls))
        #expect(!takes(Self.key("\u{1b}"), focus: Self.inList, calls: calls))
        #expect(calls.escapes == [.clearSelection])
    }

    /// b opens Mail's prompt: same field and parser, titled "Due Date", ⌘1 to ⌘4 press
    /// Reminders' own choices, and "snooze" shows nowhere.
    @Test func dueDatePromptIsMailsPromptWithRemindersChoices() {
        let prompt = SnoozePrompt(title: "Due Date", menuPresets: RemindersKeys.duePresets, closesWhenLeft: true)
        prompt.calendar = SnoozeTimeTests.calendar
        prompt.now = { SnoozeTimeTests.wednesday(10) }
        var picked: [String] = []
        var typed: [Date] = []
        let panel = prompt.prepare(onChoose: { typed.append($0) }, onMenuPreset: { picked.append($0) })
        #expect(panel.title == "Due Date")
        #expect(panel.initialFirstResponder === prompt.promptField)
        let buttons = (panel.contentView?.subviews ?? []).compactMap { ($0 as? NSButton)?.title }
        #expect(buttons == ["⌘1  Today", "⌘2  Tomorrow", "⌘3  This Weekend", "⌘4  Next Week"])
        let words = ([panel.title, prompt.promptField.placeholderString ?? "", prompt.understoodText] + buttons).joined(separator: " ")
        #expect(!words.lowercased().contains("snooze"))

        prompt.choosePreset(1)
        #expect(picked == ["Tomorrow"])
        prompt.prepare(onChoose: { typed.append($0) }, onMenuPreset: { picked.append($0) })
        prompt.choosePreset(4)
        #expect(picked == ["Tomorrow"])

        prompt.promptField.stringValue = "fri 2pm"
        prompt.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(prompt.understoodText == "→ Fri, Nov 20 at 2:00 PM")
        #expect(prompt.control(prompt.promptField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(typed.map { SnoozeTime.describe($0, calendar: SnoozeTimeTests.calendar) } == ["Fri, Nov 20 at 2:00 PM"])
        #expect(picked == ["Tomorrow"])
    }

    /// Mail's prompt is unchanged: its title and six timed presets.
    @Test func mailsPromptKeepsItsOwnPresets() {
        let prompt = SnoozePrompt()
        let panel = prompt.prepare { _ in }
        #expect(panel.title == "Snooze until…")
        #expect((panel.contentView?.subviews ?? []).compactMap { $0 as? NSButton }.count == SnoozeTime.presets.count)
    }
}
