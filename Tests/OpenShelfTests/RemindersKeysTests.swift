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
                                             .goTo("Today"), .goToList, .selectAll, .selectNone] {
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
    }

    func takes(_ event: CGEvent, focus: RemindersKeys.Focus?, ownPanel: Bool = false, helpOpen: Bool = false, calls: Calls) -> Bool {
        RemindersKeyTap().takes(type: .keyDown, event: event, ownPanelHasKeyboard: ownPanel, helpIsOpen: helpOpen, closeHelp: {},
                                focus: { focus }, perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) })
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
                      focus: { focus }, perform: { calls.actions.append($0) }, escape: { calls.escapes.append($0) })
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
                      focus: { focus }, perform: { calls.actions.append($0) }, escape: { _ in })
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
        #expect(RemindersKeys.dueDateUndoTitles == ["Undo Due Date Change", "Undo Time Change"])
        #expect(RemindersKeys.dueDateUndoTitles.allSatisfy { RemindersCheckText.undoActions.contains(String($0.dropFirst("Undo ".count))) })
    }

    @Test func typedDateToastsSayWhatHappened() {
        #expect(RemindersKeys.typedDueDateToast(.set("Fri, Dec 12 at 2:00 PM", focusBack: true)) == ("Due Date: Fri, Dec 12 at 2:00 PM", nil))
        #expect(RemindersKeys.typedDueDateToast(.set("Fri, Dec 12", focusBack: false)).1?.contains("cursor is still in the reminder") == true)
        #expect(RemindersKeys.typedDueDateToast(.notSet("The selection changed")) == ("Due Date not set", "The selection changed"))
        #expect(RemindersKeys.typedDueDateToast(.halfDone("Time not set", undone: true)) == ("Due Date not set", "Time not set; undone"))
        #expect(RemindersKeys.typedDueDateToast(.halfDone("Time not set", undone: false)).0 == "Due Date may have changed")
        #expect(RemindersKeys.typedDueDateToast(.waiting).0 == "Reminders is asking about this reminder")
    }

    /// What is written into the QuickBar, and how what it shows afterwards is read back.
    @Test func quickBarTextAndReadBack() {
        let calendar = SnoozeTimeTests.calendar
        let us = Locale(identifier: "en_US")
        let now = SnoozeTimeTests.wednesday(10)
        let friday2pm = SnoozeTime.parse("fri 2pm", now: now, calendar: calendar)!
        #expect(RemindersKeys.fieldDate(friday2pm, calendar: calendar, locale: us) == "Nov 20, 2026")
        let time = RemindersKeys.fieldTime(friday2pm, calendar: calendar, locale: us)
        #expect(time.hasPrefix("2:00") && time.hasSuffix("PM"))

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
        #expect(RemindersKeys.shownTime(time, calendar: calendar, locale: us) == DateComponents(hour: 14, minute: 0))
        #expect(RemindersKeys.shownTime("9:00 AM", calendar: calendar, locale: us) == DateComponents(hour: 9, minute: 0))
        #expect(RemindersKeys.shownTime("later", calendar: calendar, locale: us) == nil)

        // The row's own due line, out of editing.
        func shows(_ line: String?, setsTime: Bool) -> Bool {
            RemindersKeys.rowShowsDue(line, date: friday2pm, setsTime: setsTime, now: now, calendar: calendar, locale: us)
        }
        #expect(shows("Fri, Nov 20, 2:00 PM", setsTime: true))
        #expect(shows("Nov 20, 2026, 2:00 PM", setsTime: true))
        #expect(shows("Friday, 2:00 PM", setsTime: true))
        #expect(shows("11/20/26", setsTime: false))
        #expect(shows("Friday, 9:00 AM", setsTime: false))
        #expect(!shows("Friday, 3:00 PM", setsTime: true))
        #expect(!shows("Friday", setsTime: true))
        #expect(!shows("Saturday, 2:00 PM", setsTime: true))
        #expect(!shows("Today, 2:00 PM", setsTime: true))
        #expect(!shows(nil, setsTime: false))
        #expect(!shows("", setsTime: false))
        // A weekday stands for a day 1 to 6 days ahead only.
        let nextWeekFriday = calendar.date(byAdding: .day, value: 7, to: friday2pm)!
        #expect(!RemindersKeys.weekdayShown("Friday", is: nextWeekFriday, now: now, calendar: calendar, locale: us))
        #expect(RemindersKeys.weekdayShown("Fri", is: friday2pm, now: now, calendar: calendar, locale: us))

        #expect(RemindersKeys.describeDue(friday2pm, setsTime: true, calendar: calendar) == "Fri, Nov 20 at 2:00 PM")
        #expect(RemindersKeys.describeDue(friday2pm, setsTime: false, calendar: calendar) == "Fri, Nov 20")
    }

    /// Undo is pressed once per write Reminders took, only when Undo names a due date
    /// change now and didn't before.
    @Test func undoOnlyTakesBackOurOwnWrites() {
        #expect(RemindersKeys.undoCount(writes: 2, undoBefore: "Undo Typing", undoNow: "Undo Time Change") == 2)
        #expect(RemindersKeys.undoCount(writes: 1, undoBefore: nil, undoNow: "Undo Due Date Change") == 1)
        #expect(RemindersKeys.undoCount(writes: 0, undoBefore: nil, undoNow: "Undo Due Date Change") == 0)
        #expect(RemindersKeys.undoCount(writes: 1, undoBefore: "Undo Due Date Change", undoNow: "Undo Due Date Change") == 0)
        #expect(RemindersKeys.undoCount(writes: 1, undoBefore: nil, undoNow: "Undo Typing") == 0)
        #expect(RemindersKeys.undoCount(writes: 1, undoBefore: nil, undoNow: nil) == 0)
    }

    /// Every way a run can end, and what David is told.
    @Test func typedDateOutcomes() {
        typealias Run = RemindersKeys.TypedDueDateRun
        func outcome(_ run: Run) -> RemindersKeys.TypedDueDateResult { RemindersKeys.typedDueDateOutcome(run, when: "Fri") }
        #expect(outcome(Run(writes: 1, dialog: true)) == .waiting)
        #expect(outcome(Run(dateBarShown: false)) == .notSet("Reminders' date bar didn't show"))
        #expect(outcome(Run(dateBarShown: false, focusBack: false)) == .notSet("Reminders' date bar didn't show; the cursor is still in the reminder"))
        #expect(outcome(Run(writes: 0)) == .notSet("Reminders didn't take the date"))
        #expect(outcome(Run(writes: 0, outOfTime: true)) == .notSet("Out of time"))
        #expect(outcome(Run(writes: 2, landed: true)) == .set("Fri", focusBack: true))
        #expect(outcome(Run(writes: 2, landed: true, focusBack: false)) == .set("Fri", focusBack: false))
        #expect(outcome(Run(writes: 2, undone: 2)) == .halfDone("Reminders didn't show the date typed", undone: true))
        // A write Reminders took is never reported as "not set".
        #expect(outcome(Run(writes: 1)) == .halfDone("Reminders didn't show the date typed", undone: false))
        #expect(outcome(Run(writes: 1, undoAmbiguous: true)) == .halfDone("Reminders didn't show the date typed; not undone: an earlier date change is on Undo", undone: false))
        #expect(outcome(Run(writes: 1, outOfTime: true)) == .halfDone("Out of time", undone: false))
        #expect(outcome(Run(writes: 1, noTimeField: true, undone: 1)) == .halfDone("Reminders' time field didn't show", undone: true))
        // A reminder that left the list shown (a Today list) can't be read back: undone, and said why.
        #expect(outcome(Run(writes: 2, noTimeField: false, leftList: true, setsTime: true, undone: 2))
                == .halfDone("The reminder left this list, so its date couldn't be checked", undone: true))
        // "Due Date changes should work in any list": left the list, every write landed,
        // and Undo names ours: set, and said where it went.
        #expect(outcome(Run(writes: 2, leftList: true, ourUndo: true, setsTime: true)) == .set("Fri · moved out of this list", focusBack: true))
        #expect(outcome(Run(writes: 1, leftList: true, ourUndo: true)) == .set("Fri · moved out of this list", focusBack: true))
        // The time typed didn't go in: not set, whatever list.
        #expect(!RemindersKeys.movedOut(Run(writes: 1, leftList: true, ourUndo: true, setsTime: true)))
        // Undo doesn't name ours (late, or an earlier change of David's): not called set.
        #expect(!RemindersKeys.movedOut(Run(writes: 1, leftList: true, ourUndo: false)))
        #expect(!RemindersKeys.movedOut(Run(writes: 1, leftList: true, ourUndo: true, undoAmbiguous: true)))
        // Still in the list: only the row decides.
        #expect(!RemindersKeys.movedOut(Run(writes: 1, leftList: false, ourUndo: true)))
    }

    @Test func dueLineShapeHoldsNoValue() {
        #expect(RemindersKeys.dueLineShape("Today, 9:00 AM") == "aaaaa, 9:99 aa")
        #expect(RemindersKeys.dueLineShape("") == "")
    }

    @Test func typedDateLogLinesHoldNoDate() {
        let results: [RemindersKeys.TypedDueDateResult] = [.set("Fri, Nov 20 at 2:00 PM", focusBack: true), .set("Fri, Nov 20", focusBack: false),
                                                           .notSet("The selection changed"), .halfDone("Reminders didn't show the date typed", undone: true), .waiting]
        for result in results {
            let line = RemindersKeys.logLine(result)
            #expect(!line.contains("Nov") && !line.contains("2:00"), "\(line)")
        }
        #expect(RemindersKeys.logLine(.set("x", focusBack: false)) == "set, list doesn't have the keyboard")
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

    @Test func passedKeysAreLoggedOnceAMinuteWithoutTheKey() {
        var lines: [String] = []
        let tap = RemindersKeyTap()
        tap.note = { lines.append($0) }
        var typing = Self.inList
        typing.role = "AXTextField"
        for letter in ["e", "x", "j", "u"] {
            _ = tap.takes(type: .keyDown, event: Self.key(letter), ownPanelHasKeyboard: false, helpIsOpen: false, closeHelp: {},
                          focus: { typing }, perform: { _ in }, escape: { _ in })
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
