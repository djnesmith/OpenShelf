import Foundation
import Testing
@testable import OpenShelf

/// Check Reminders' rules for what it may write. Reminders itself is never read here.
struct RemindersCheckTests {
    @Test func ownNamesAreWrittenAndOthersAreLengths() {
        #expect(RemindersCheckText.safeName("Today") == "Today")
        #expect(RemindersCheckText.safeName("Scheduled") == "Scheduled")
        #expect(RemindersCheckText.safeName(" Flagged ") == "Flagged")
        #expect(RemindersCheckText.safeName("Today 3") == "Today 3")
        #expect(RemindersCheckText.safeName("Buy milk") == "‹8 characters›")
        #expect(RemindersCheckText.safeName("Groceries") == "‹9 characters›")
        #expect(RemindersCheckText.safeName("Call mom 2") == "‹10 characters›")
        #expect(RemindersCheckText.safeName("Today ٣") == "‹7 characters›")
        #expect(RemindersCheckText.safeName("") == "‹0 characters›")
        #expect(RemindersCheckText.safeName("   ") == "‹0 characters›")
    }

    /// A sidebar tile is named from the start of its label; a pinned list's name is a length.
    @Test func tilesAreNamedOnlyWhenTheyAreRemindersOwn() {
        #expect(RemindersCheckText.tileName("Today, 5 reminders") == "Today")
        #expect(RemindersCheckText.tileName("Completed") == "Completed")
        #expect(RemindersCheckText.tileName("Assigned to Me, 0") == "Assigned")
        #expect(RemindersCheckText.tileName("Allowance, 3") == "‹12 characters›")
        #expect(RemindersCheckText.tileName("Groceries") == "‹9 characters›")
        #expect(RemindersCheckText.tileName(nil) == "no label")
    }

    @Test func textIsALengthUnlessItIsAStaticOwnName() {
        #expect(RemindersCheckText.text(nil, role: "AXTextField") == "no text value")
        #expect(RemindersCheckText.text("", role: "AXTextField") == "empty")
        #expect(RemindersCheckText.text("Buy milk", role: "AXTextField") == "text 8 characters")
        #expect(RemindersCheckText.text("Buy milk", role: "AXStaticText") == "text 8 characters")
        #expect(RemindersCheckText.text("Today", role: "AXStaticText") == "“Today”")
        // A reminder titled like a smart list, being typed: still a length.
        #expect(RemindersCheckText.text("Today", role: "AXTextField") == "text 5 characters")
    }

    @Test func menuTitlesFromTheNibAreKeptRunTimeItemsAreNot() {
        #expect(RemindersCheckText.menuTitle("Mark as Completed") == "Mark as Completed")
        #expect(RemindersCheckText.menuTitle("Go To") == "Go To")
        #expect(RemindersCheckText.menuTitle("Smart Quotes") == "Smart Quotes")
        #expect(RemindersCheckText.menuTitle("Undo") == "Undo")
        #expect(RemindersCheckText.menuTitle("") == "—")
        // A list under Edit › List or View › Go To, or a window's title.
        #expect(RemindersCheckText.menuTitle("Work Projects") == "‹13 characters›")
    }

    @Test func undoKeepsOnlyRemindersOwnNames() {
        #expect(RemindersCheckText.menuTitle("Undo Delete Reminder") == "Undo Delete Reminder")
        #expect(RemindersCheckText.menuTitle("Redo Completion Change") == "Redo Completion Change")
        #expect(RemindersCheckText.menuTitle("Undo Typing") == "Undo Typing")
        // Reminders' "Remove %@", "Move %@" and "Add “%@”" carry a list's name.
        #expect(RemindersCheckText.menuTitle("Undo Remove Groceries") == "Undo Remove ‹9 characters›")
        #expect(RemindersCheckText.menuTitle("Undo Move Work") == "Undo Move ‹4 characters›")
        #expect(RemindersCheckText.menuTitle("Undo Add “Trip”") == "Undo Add ‹6 characters›")
        #expect(RemindersCheckText.menuTitle("Undo Rename Buy milk") == "Undo ‹15 characters›")
        #expect(RemindersCheckText.menuTitle("Undo Groceries") == "Undo ‹9 characters›")
    }

    @Test func identifiersThatCouldBeWordsAreLengths() {
        #expect(RemindersCheckText.identifier("TTRMReminderCell") == "TTRMReminderCell")
        #expect(RemindersCheckText.identifier("reminders.list.row") == "reminders.list.row")
        #expect(RemindersCheckText.identifier("_NS:12") == "_NS:12")
        #expect(RemindersCheckText.identifier("x-apple-reminderkit://REMCDReminder/1A2B") == "x-apple-reminderkit://REMCDReminder/1A2B")
        for word in ["Milk", "milk", "iPhone", "McDonalds", "2026Taxes", "e-mail", "Q4", "ÉcoleNotes", "Buy milk", ""] {
            #expect(RemindersCheckText.identifier(word) == "‹\(word.count) characters›")
        }
    }

    @Test func rowsReadAreTheFirstThirtyAndEverySelectedOne() {
        #expect(RemindersCheckText.rowsToRead(count: 3, selected: [1]) == [0, 1, 2])
        #expect(RemindersCheckText.rowsToRead(count: 100, selected: [50, 2, 99, 120]) == Array(0..<30) + [50, 99])
        #expect(RemindersCheckText.rowsToRead(count: 0, selected: [0]) == [])
        #expect(RemindersCheckText.rowsToRead(count: -1, selected: [0]) == [])
    }

    /// Actions are listed so a look shows how a popover closes; a custom action's name can
    /// carry a reminder's words, so it is only counted.
    @Test func standardActionsAreWrittenCustomOnesCounted() {
        #expect(RemindersCheckText.actions(["AXPress", "AXCancel", "AXShowMenu"]) == "AXPress, AXCancel, AXShowMenu")
        #expect(RemindersCheckText.actions(["AXPress", "Name:Buy milk\nTarget:0x0\nSelector:(null)", "AXRaise"]) == "AXPress, AXRaise, 1 custom")
        #expect(RemindersCheckText.actions(["Buy milk"]) == "1 custom")
        #expect(RemindersCheckText.actions(["AX Press"]) == "1 custom")
    }

    @Test func looksAreAddedUntilTheFileIsBig() {
        #expect(RemindersCheckText.looks(in: "") == 0)
        #expect(RemindersCheckText.looks(in: "===== Look 1\na\n\n===== Look 2\nb\n") == 2)
        #expect(RemindersCheckText.keep("small") == "small")
        #expect(RemindersCheckText.keep(String(repeating: "x", count: 2_000_001)) == "")
    }

    /// RemindersCheck.swift (this file only) reads: every Accessibility call it makes is a
    /// read on an allowed list, the helpers it calls are the reading ones, and nothing that
    /// sends keys or events, opens a URL, scripts, or shows, hides or quits an app appears.
    /// Comment lines are skipped.
    @Test func checkSourceOnlyReads() throws {
        let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/OpenShelf/Reminders/RemindersCheck.swift")
        let code = try String(contentsOf: source, encoding: .utf8)
            .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        func calls(_ pattern: String) -> Set<String> {
            let regex = try! NSRegularExpression(pattern: pattern)
            return Set(regex.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { match in
                Range(match.range(at: 1), in: code).map { String(code[$0]) }
            })
        }
        let axReads: Set<String> = ["CopyAttributeValue", "CopyAttributeNames", "CopyActionNames", "IsAttributeSettable", "GetPid",
                                    "SetMessagingTimeout", "CreateApplication", "CreateSystemWide", "GetTypeID"]
        #expect(calls(#"AXUIElement(\w+)\("#).subtracting(axReads).isEmpty, "an Accessibility call that isn't a read")
        #expect(calls(#"AXMenuNode\.(\w+)"#).subtracting(["element", "string", "childElements"]).isEmpty)
        #expect(calls(#"MailCheck\.(\w+)"#).subtracting(["readable"]).isEmpty)
        #expect(calls(#"NSWorkspace\.shared\.(\w+)"#).subtracting(["frontmostApplication"]).isEmpty)
        for forbidden in ["PostKeyboardEvent", "PerformAction", "SetAttributeValue", ".press(", "CGEvent", "NSAppleScript",
                          "NSAppleEventDescriptor", "AESend", "SBApplication", "osascript", "activate(", "hide(", "unhide(",
                          "terminate(", "forceTerminate", "Process(", "openApplication", ".open(", "EKEventStore", "removeItem"] {
            #expect(!code.contains(forbidden), "RemindersCheck.swift contains \(forbidden)")
        }
        #expect(code.contains("AXUIElementCopyAttributeValue"))
    }
}
