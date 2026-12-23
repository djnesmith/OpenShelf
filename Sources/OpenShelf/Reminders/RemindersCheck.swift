import AppKit
import ApplicationServices

/// Reminders, as the Reminders keys would find it.
@MainActor
enum RemindersApp {
    static let bundleID = "com.apple.reminders"

    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }
}

/// A read-only look at Reminders, for building the Reminders keys against its real windows
/// and menus. It only reads Accessibility attributes and writes them to a file; it calls
/// nothing that acts on Reminders (RemindersCheckTests checks this file's calls). No
/// reminder's title or notes are written: text is written as its length, and names as
/// `RemindersCheckText` allows.
@MainActor
enum RemindersCheck {
    static var fileURL: URL {
        OpenShelfFiles.logs.appendingPathComponent("reminders-check.txt")
    }

    /// Seconds between choosing the menu item and the look, to click into Reminders and put
    /// it in the state to capture (a row selected, typing in a title).
    static let delay = 5

    /// The longest one look reads before it stops and writes what it has.
    static let budget: TimeInterval = 10

    private static var deadline = Date.distantFuture
    private static var stopped = false

    /// The menu bar's Check Reminders: waits `delay` seconds, looks, says where it wrote.
    static func runLater() {
        ToastController.shared.show(Toast(systemImage: "checklist", title: "Checking Reminders in \(delay) s",
                                          subtitle: "Click into Reminders now"), for: .seconds(3))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            switch run() {
            case .success(let (url, number)):
                ToastController.shared.show(Toast(systemImage: "checklist", title: "Checked Reminders (look \(number))",
                                                  subtitle: url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")), for: .seconds(5))
            case .failure(let error):
                ToastController.shared.show(Toast(systemImage: "checklist", title: "Couldn't check Reminders", subtitle: error.message), for: .seconds(4))
            }
        }
    }

    enum CheckError: Error, Equatable {
        case notRunning, noAccessibility, cannotWrite

        var message: String {
            switch self {
            case .notRunning: "Reminders isn't running"
            case .noAccessibility: "OpenShelf needs Accessibility to look at Reminders"
            case .cannotWrite: "Couldn't write the check file"
            }
        }
    }

    /// Looks at Reminders now and adds one look to the file. Returns the file and the look's
    /// number in it.
    static func run(now: Date = .now) -> Result<(URL, Int), CheckError> {
        guard let reminders = RemindersApp.running else { return .failure(.notRunning) }
        guard AXIsProcessTrusted() else { return .failure(.noAccessibility) }
        deadline = now.addingTimeInterval(budget)
        stopped = false
        let app = AXUIElementCreateApplication(reminders.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        let version = reminders.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "?"
        var lines = ["Reminders check, \(ISO8601DateFormatter().string(from: now)). Read only. Reminders \(version).",
                     "No reminder titles or notes: text is written as its length; names Reminders doesn't use itself as ‹N characters›; ? = couldn't read."]
        lines.append("Reminders in front: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == RemindersApp.bundleID ? "yes" : "no")")
        lines.append("Reminders has the keyboard: \(hasKeyboard(pid: reminders.processIdentifier))")

        lines.append("")
        lines.append("== Focus")
        if let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) {
            lines.append("Focused element: \(describe(focused))")
            lines.append("  attributes: \(attributeNames(focused))")
            var parent = AXMenuNode.element(focused, kAXParentAttribute)
            var depth = 1
            while let node = parent, depth <= 25 {
                lines.append("  parent \(depth): \(describe(node))")
                if AXMenuNode.string(node, kAXRoleAttribute) == kAXWindowRole { break }
                parent = AXMenuNode.element(node, kAXParentAttribute)
                depth += 1
            }
        } else {
            lines.append("Focused element: none")
        }

        lines.append("")
        lines.append("== Menus (read without opening them)")
        if let bar = AXMenuNode.element(app, kAXMenuBarAttribute) {
            for top in AXMenuNode.childElements(bar).dropFirst() { menu(top, depth: 0, into: &lines) }
        } else {
            lines.append("Menu bar: not readable")
        }

        lines.append("")
        lines.append("== Windows (front first)")
        for (index, window) in windows(app).enumerated() where !isOver(lines) {
            lines.append("Window \(index + 1)\(index == 0 ? " (front)" : ""): \(describe(window))")
            lines.append("  attributes: \(attributeNames(window))")
            walk(window, depth: 0, into: &lines)
        }
        if stopped { lines.append("Stopped: \(Int(budget)) s or \(RemindersCheckText.lineCap) lines reached; the rest was not read.") }
        return write(lines)
    }

    // MARK: Reading

    /// Whether this look must stop: its time or its lines are used up.
    private static func isOver(_ lines: [String]) -> Bool {
        if lines.count >= RemindersCheckText.lineCap || Date() > deadline { stopped = true }
        return stopped
    }

    /// The same question and timeout as MailMenu.hasKeyboardFocus, for Reminders.
    private static func hasKeyboard(pid: pid_t) -> String {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.1)
        guard let focused = AXMenuNode.element(systemWide, kAXFocusedApplicationAttribute) else { return "?" }
        var focusedPid: pid_t = 0
        guard AXUIElementGetPid(focused, &focusedPid) == .success else { return "?" }
        return focusedPid == pid ? "yes" : "no"
    }

    private static func windows(_ app: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        if let front = AXMenuNode.element(app, kAXFocusedWindowAttribute) { result.append(front) }
        if case .value(let all as [AXUIElement]) = read(app, kAXWindowsAttribute) {
            result += all.filter { window in !result.contains { CFEqual($0, window) } }
        }
        return result
    }

    /// An attribute's value, or why there is none: the element doesn't have it, or the read
    /// failed (Reminders busy, a timeout). The two are written differently.
    enum Read {
        case value(CFTypeRef)
        case absent
        case failed
    }

    private static func read(_ element: AXUIElement, _ attribute: String) -> Read {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, attribute as CFString, &value) {
        case .success: return value.map(Read.value) ?? .absent
        case .attributeUnsupported, .noValue: return .absent
        default: return .failed
        }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        if case .value(let found) = read(element, attribute) { return found }
        return nil
    }

    /// A true/false state as a word for the line: `name` when true, "name=?" when it couldn't
    /// be read, nil when false or not there.
    private static func state(_ element: AXUIElement, _ attribute: String, _ name: String) -> String? {
        switch read(element, attribute) {
        case .value(let found): (found as? Bool) == true ? name : nil
        case .absent: nil
        case .failed: "\(name)=?"
        }
    }

    private static func enabledState(_ element: AXUIElement) -> String? {
        switch read(element, kAXEnabledAttribute) {
        case .value(let found): (found as? Bool) == false ? "disabled" : nil
        case .absent: nil
        case .failed: "enabled=?"
        }
    }

    private static func count(_ element: AXUIElement, _ attribute: String) -> String {
        switch read(element, attribute) {
        case .value(let found): (found as? [AnyObject]).map { String($0.count) } ?? "?"
        case .absent: "none"
        case .failed: "?"
        }
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> String {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success else { return "?" }
        return settable.boolValue ? "yes" : "no"
    }

    /// The element's actions through `RemindersCheckText.actions`; nil when it has none.
    private static func actionNames(_ element: AXUIElement) -> String? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let names = names as? [String], !names.isEmpty else { return nil }
        return RemindersCheckText.actions(names)
    }

    private static func attributeNames(_ element: AXUIElement) -> String {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success, let names = names as? [String] else { return "?" }
        return names.sorted().joined(separator: ", ")
    }

    /// One element on one line: role, subrole, identifier, its states, and for text only
    /// its length or Reminders' own name. Labels go through `RemindersCheckText.safeName`.
    static func describe(_ element: AXUIElement) -> String {
        let role = AXMenuNode.string(element, kAXRoleAttribute) ?? "?"
        var parts = [role]
        if let subrole = AXMenuNode.string(element, kAXSubroleAttribute) { parts.append(subrole) }
        if let identifier = AXMenuNode.string(element, kAXIdentifierAttribute) {
            parts.append("id=\(RemindersCheckText.identifier(identifier))")
        }
        parts += [state(element, kAXFocusedAttribute, "focused"), state(element, "AXEditable", "editable"),
                  state(element, kAXSelectedAttribute, "selected"), enabledState(element)].compactMap { $0 }
        if RemindersCheckText.textRoles.contains(role) {
            switch read(element, kAXValueAttribute) {
            case .value(let found): parts.append(RemindersCheckText.text(found as? String, role: role))
            case .absent: parts.append("no text value")
            case .failed: parts.append("text ?")
            }
            if let range = value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(range) == AXValueGetTypeID() {
                var cfRange = CFRange()
                if AXValueGetValue(range as! AXValue, .cfRange, &cfRange) {
                    parts.append("selection at \(cfRange.location), \(cfRange.length) long")
                }
            }
            parts.append("value settable=\(isSettable(element, kAXValueAttribute))")
        } else if RemindersCheckText.labelRoles.contains(role) {
            let label = AXMenuNode.string(element, kAXTitleAttribute).flatMap { $0.isEmpty ? nil : $0 }
                ?? AXMenuNode.string(element, kAXDescriptionAttribute)
            if let label { parts.append("“\(RemindersCheckText.safeName(label))”") }
            if let number = value(element, kAXValueAttribute) as? NSNumber { parts.append("value=\(number)") }
        } else if role == "AXDateTimeArea" || role == "AXDateField" {
            if let date = value(element, kAXValueAttribute) as? Date {
                parts.append("value=\(ISO8601DateFormatter().string(from: date))")
            } else {
                parts.append("no date value")
            }
            parts.append("settable=\(isSettable(element, kAXValueAttribute))")
        }
        if let actions = actionNames(element) { parts.append("actions \(actions)") }
        if let document = value(element, kAXDocumentAttribute) ?? value(element, kAXURLAttribute) {
            let text = (document as? String) ?? (document as? URL)?.absoluteString ?? ""
            parts.append("document or URL: scheme \(URL(string: text)?.scheme ?? "none"), \(text.count) characters")
        }
        return parts.joined(separator: " ")
    }

    /// The first text a row shows, through `safeName`: a smart list's name, or a length.
    private static func rowLabel(_ row: AXUIElement) -> String {
        func text(_ node: AXUIElement, depth: Int) -> String? {
            let role = AXMenuNode.string(node, kAXRoleAttribute) ?? ""
            if ["AXStaticText", "AXTextField"].contains(role), let found = value(node, kAXValueAttribute) as? String, !found.isEmpty { return found }
            guard depth < 5 else { return nil }
            for child in AXMenuNode.childElements(node).prefix(20) { if let found = text(child, depth: depth + 1) { return found } }
            return nil
        }
        return text(row, depth: 0).map(RemindersCheckText.safeName) ?? "no text"
    }

    private static func walk(_ element: AXUIElement, depth: Int, into lines: inout [String]) {
        guard depth < 14 else { return }
        let indent = String(repeating: "  ", count: depth + 1)
        for child in AXMenuNode.childElements(element) {
            guard !isOver(lines) else { return }
            let role = AXMenuNode.string(child, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" {
                lines.append(indent + "AXWebArea (not read)")
                continue
            }
            lines.append(indent + describe(child))
            switch read(child, kAXRowsAttribute) {
            case .value(let rows as [AXUIElement]): list(child, rows: rows, depth: depth + 1, into: &lines)
            case .failed: lines.append(indent + "  rows ?")
            default: walk(child, depth: depth + 1, into: &lines)
            }
        }
    }

    /// A table, outline or other element with rows: how it shows its selection, then its
    /// rows (the first ones and every selected one), each with its insides.
    private static func list(_ element: AXUIElement, rows: [AXUIElement], depth: Int, into lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth + 1)
        var selectedText = "?"
        var selectedIndexes: [Int] = []
        if case .value(let found) = read(element, kAXSelectedRowsAttribute), let selected = found as? [AXUIElement] {
            // Indexes only for a small selection: each is a search through every row.
            if selected.count <= 50 {
                selectedIndexes = rows.indices.filter { index in selected.contains { CFEqual($0, rows[index]) } }
                selectedText = "\(selected.count) at \(selectedIndexes)"
            } else {
                selectedText = "\(selected.count)"
            }
        } else if case .absent = read(element, kAXSelectedRowsAttribute) {
            selectedText = "none"
        }
        lines.append(indent + "rows \(rows.count); selected rows \(selectedText); "
            + "selected children \(count(element, kAXSelectedChildrenAttribute)); "
            + "selected cells \(count(element, kAXSelectedCellsAttribute)); "
            + "selected rows settable=\(isSettable(element, kAXSelectedRowsAttribute))")
        lines.append(indent + "attributes: \(attributeNames(element))")
        for index in RemindersCheckText.rowsToRead(count: rows.count, selected: selectedIndexes) {
            guard !isOver(lines) else { return }
            let row = rows[index]
            lines.append(indent + "row \(index): \(describe(row)) label \(rowLabel(row))")
            if selectedIndexes.contains(index) { lines.append(indent + "  attributes: \(attributeNames(row))") }
            insides(row, depth: depth + 2, into: &lines)
        }
        // Anything in it that isn't a row (headers, an empty-list placeholder), for a list
        // small enough to compare.
        let children = AXMenuNode.childElements(element)
        guard children.count <= 300 else { return }
        let others = children.filter { child in !rows.contains { CFEqual($0, child) } }
        for other in others.prefix(10) where !isOver(lines) { lines.append(indent + "not a row: \(describe(other))") }
    }

    private static func insides(_ element: AXUIElement, depth: Int, into lines: inout [String]) {
        guard depth < 20 else { return }
        for child in AXMenuNode.childElements(element) {
            guard !isOver(lines) else { return }
            let indent = String(repeating: "  ", count: depth + 1)
            lines.append(indent + describe(child))
            // The sidebar's Today, Scheduled … tiles: whether one shows that it is selected.
            if AXMenuNode.string(element, kAXRoleAttribute) == "AXGrid" { lines.append(indent + "  " + tile(child)) }
            insides(child, depth: depth + 1, into: &lines)
        }
    }

    /// A sidebar tile: which one, everything that could say it is the one shown, and its attributes.
    private static func tile(_ element: AXUIElement) -> String {
        let label = AXMenuNode.string(element, kAXTitleAttribute).flatMap { $0.isEmpty ? nil : $0 }
            ?? AXMenuNode.string(element, kAXDescriptionAttribute)
        func shown(_ attribute: String) -> String {
            switch read(element, attribute) {
            case .value(let found as NSNumber): "\(found)"
            case .value(let found as String): RemindersCheckText.safeName(found)
            case .value: "another type"
            case .absent: "none"
            case .failed: "?"
            }
        }
        return "tile \(RemindersCheckText.tileName(label)): selected=\(shown(kAXSelectedAttribute)) value=\(shown(kAXValueAttribute)); attributes: \(attributeNames(element))"
    }

    /// A menu bar item or item, and its submenu's items, as they are now; never opened.
    private static func menu(_ item: AXUIElement, depth: Int, into lines: inout [String]) {
        guard depth < 4, !isOver(lines) else { return }
        let title = AXMenuNode.string(item, kAXTitleAttribute) ?? ""
        var parts = [RemindersCheckText.menuTitle(title)]
        if let enabled = enabledState(item) { parts.append("(\(enabled))") }
        if let char = AXMenuNode.string(item, kAXMenuItemCmdCharAttribute), !char.isEmpty {
            parts.append("[\(MailCheck.readable(char: char, modifiers: value(item, kAXMenuItemCmdModifiersAttribute) as? Int))]")
        }
        let submenus = AXMenuNode.childElements(item)
        let items = submenus.flatMap(AXMenuNode.childElements)
        if !submenus.isEmpty { parts.append("— \(items.count) items") }
        lines.append(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
        for child in items { menu(child, depth: depth + 1, into: &lines) }
    }

    // MARK: Writing

    private static func write(_ lines: [String]) -> Result<(URL, Int), CheckError> {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let old = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            let kept = RemindersCheckText.keep(old)
            let number = RemindersCheckText.looks(in: kept) + 1
            let look = "===== Look \(number)\n" + lines.joined(separator: "\n") + "\n\n"
            try (kept + look).write(to: fileURL, atomically: true, encoding: .utf8)
            return .success((fileURL, number))
        } catch {
            return .failure(.cannotWrite)
        }
    }
}

/// What Check Reminders may write, as pure rules (tested).
enum RemindersCheckText {
    /// Reminders' smart lists and the few control names a row may carry: written as they are.
    static let ownNames: Set<String> = [
        "Today", "Scheduled", "All", "Flagged", "Completed", "Assigned", "Urgent", "Assigned to Me",
        "My Lists", "iCloud", "On My Mac", "Reminders", "Incomplete", "Complete", "Info", "Show Info",
        "Flag", "Unflag", "Add Date", "Add Location", "Add Tags", "Add Image", "Done", "Cancel",
    ]

    /// Reminders 7.0's menu bar titles: those in its MainMenu.nib, and the ones it swaps in
    /// by state (Hide Sidebar, Mark as Incomplete), with RemindersUICore's run-time titles
    /// the Reminders keys press (Show Reminder Info, Remove Urgent Alarm, Assigned to Me). A
    /// run-time item (a list under View › Go To
    /// or Edit › List, a window) is not here, so it goes through `safeName`.
    static let menuTitles: Set<String> = [
        "Reminders", "About Reminders", "Settings…", "Services", "Hide Reminders", "Hide Others", "Show All", "Quit Reminders",
        "File", "New Reminder", "New List", "New Group", "New Section", "New Section with Selection", "Edit Sections…",
        "Move to Section", "Auto-Categorize", "Pin List", "Unpin List", "Share List", "Manage Shared List", "Convert to Smart List",
        "Create Smart List", "View Templates", "Save as Template…", "Show Info", "Show Reminder Info", "Close", "Print…",
        "Edit", "Undo", "Redo", "Cut", "Copy", "Paste", "Delete", "Select All", "Mark as Completed", "Mark as Incomplete", "Mark Due Date As",
        "None", "Today", "Tomorrow", "This Weekend", "Next Week", "Mark All Overdue to Today", "Mark as Urgent",
        "Remove Urgent Alarm", "Remove Urgent Alarms",
        "Indent Reminder", "Outdent Reminder", "Assign", "Flag", "Unflag", "Priority", "Low", "Medium", "High", "List", "Tags",
        "Add Tag…", "Search", "Font", "Bold", "Italic", "Underline", "Bullets and Numbering", "Bulleted List", "Dashed List",
        "Numbered List", "Spelling and Grammar", "Show Spelling and Grammar", "Check Document Now", "Check Spelling While Typing",
        "Check Grammar With Spelling", "Correct Spelling Automatically", "Substitutions", "Show Substitutions", "Smart Copy/Paste",
        "Smart Quotes", "Smart Dashes", "Smart Links", "Data Detectors", "Text Replacement", "Transformations", "Make Upper Case",
        "Make Lower Case", "Capitalize", "Speech", "Start Speaking", "Stop Speaking",
        "View", "as List", "as Columns", "Sort By", "Go To", "Show Smart List", "Scheduled", "All", "Flagged", "Assigned",
        "Completed", "Urgent", "Assigned to Me", "Group by Time", "Show Completed", "Hide Completed", "Show All Subtasks", "Hide All Subtasks",
        "Show Sidebar", "Hide Sidebar", "Enter Full Screen", "Exit Full Screen",
        "Window", "Minimize", "Zoom", "Bring All to Front", "Help", "Reminders Help", "Using Tags", "Creating Smart Lists",
    ]

    /// What Reminders puts after "Undo " and "Redo ": its fixed undo names (RemindersUICore
    /// Localizable.strings, the `…_UNDO_ACTION` keys without a name in them).
    static let undoActions: Set<String> = [
        "Add Attachments", "Add Image", "Add List", "Add Reminder", "Add Siri Suggested Reminder", "Add Tag", "Apply Suggestion",
        "Assignee Change", "Assignment Change", "Change List Type", "Change List", "Change Reminder", "Change Repeat",
        "Change Section", "Change Template", "Choose Person", "Completion Change", "Date Filter Change", "Delete Group",
        "Delete List", "Delete Reminder", "Delete Section", "Delete", "Due Date Change", "Edit Reminder", "Edit Sections",
        "Filter Change", "Filter Operator Change", "Flagged Change", "Flagged Filter Change", "List Filter Change",
        "Location Change", "Location Filter Change", "Location Proximity Change", "Location Radius Change",
        "Mark All Overdue to Today", "Mark as Urgent", "Move Reminder", "Move Reminders", "Move Section", "Notes Change",
        "Person Change", "Pin List", "Priorities Filter Change", "Priority Change", "Recover Reminder", "Remove Attachments",
        "Remove End Repeat", "Rename Group", "Rename List", "Rename Reminder", "Rename Template", "Tag Change", "Tags Change",
        "Tags Filter Change", "Time Change", "Time Filter Change", "Title Change", "Toggle Filter", "Unpin List",
        "Update End Repeat Date", "Update End Repeat Occurrences Count", "Update End Repeat", "URL Change", "Typing",
    ]

    /// Reminders' undo names that carry a list's name ("Remove %@", "Move %@", "Add “%@”"):
    /// the word before the name is kept, the name is written as its length.
    static let undoNameVerbs = ["Remove", "Move", "Add"]

    /// Action names: the standard ones (AXPress, AXCancel, AXShowMenu …) as they are;
    /// anything else, such as a custom action that can carry a reminder's words, only counted.
    static func actions(_ names: [String]) -> String {
        let standard = names.filter { $0.range(of: #"^AX[A-Za-z]+$"#, options: .regularExpression) != nil }
        let others = names.count - standard.count
        return (standard + (others > 0 ? ["\(others) custom"] : [])).joined(separator: ", ")
    }

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXStaticText", "AXComboBox", "AXSearchField"]
    static let labelRoles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle", "AXImage"]

    /// The most lines one look writes.
    static let lineCap = 3000

    /// A name as it may be written: Reminders' own names as they are, anything else (a list
    /// someone made, a reminder's title) as its length only.
    static func safeName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if ownNames.contains(trimmed) || menuTitles.contains(trimmed) { return trimmed }
        // A count after a smart list's name ("Today 3") is kept with the name.
        let withoutCount = trimmed.replacingOccurrences(of: #"[\s,]*[0-9]+$"#, with: "", options: .regularExpression)
        if withoutCount != trimmed, ownNames.contains(withoutCount) { return trimmed }
        return "‹\(trimmed.count) characters›"
    }

    /// Text in a field or a label: only a static text that is one of Reminders' own names
    /// (a smart list in the sidebar) is written; everything else is its length.
    static func text(_ text: String?, role: String) -> String {
        guard let text else { return "no text value" }
        if text.isEmpty { return "empty" }
        if role == "AXStaticText", !safeName(text).hasPrefix("‹") { return "“\(safeName(text))”" }
        return "text \(text.count) characters"
    }

    /// Which smart list a tile is, from the start of its label ("Today, 5 reminders"); else
    /// `safeName`.
    static func tileName(_ label: String?) -> String {
        guard let label else { return "no label" }
        let tiles = ["Today", "Scheduled", "All", "Flagged", "Completed", "Assigned", "Urgent"]
        return tiles.first { label == $0 || label.hasPrefix($0 + ",") || label.hasPrefix($0 + " ") } ?? safeName(label)
    }

    /// A menu item's title: the menu bar's own titles as they are; Undo and Redo as
    /// `undoTitle`; anything else (a list, a window) through `safeName`. A separator has none.
    static func menuTitle(_ title: String) -> String {
        if title.isEmpty { return "—" }
        if title.hasPrefix("Undo ") || title.hasPrefix("Redo ") { return undoTitle(title) }
        if menuTitles.contains(title) { return title }
        return safeName(title)
    }

    /// Undo's title says what it undoes ("Undo Delete Reminder"). Kept only when what follows
    /// is one of Reminders' fixed undo names; a name-carrying one keeps its verb; anything
    /// else is a length.
    static func undoTitle(_ title: String) -> String {
        guard let space = title.firstIndex(of: " ") else { return menuTitles.contains(title) ? title : safeName(title) }
        let head = String(title[..<space])
        let rest = String(title[title.index(after: space)...])
        guard ["Undo", "Redo"].contains(head) else { return safeName(title) }
        if undoActions.contains(rest) { return title }
        if let verb = undoNameVerbs.first(where: { rest.hasPrefix($0 + " ") }) {
            return "\(head) \(verb) ‹\(rest.count - verb.count - 1) characters›"
        }
        return "\(head) ‹\(rest.count) characters›"
    }

    /// An identifier as it may be written: one that looks like code (Reminders' own prefixes,
    /// or a dot, underscore or "://" in it) as it is; anything else as its length.
    static func identifier(_ id: String) -> String {
        guard !id.isEmpty, id.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return "‹\(id.count) characters›" }
        let codePrefixes = ["TTR", "REM", "NS", "_NS", "x-apple-reminderkit:"]
        if codePrefixes.contains(where: id.hasPrefix) || id.contains(".") || id.contains("_") || id.contains("://") { return id }
        return "‹\(id.count) characters›"
    }

    /// The rows a look reads: the first 30 and every selected one, in order.
    static func rowsToRead(count: Int, selected: [Int]) -> [Int] {
        let count = max(count, 0)
        return Array(Set(Array(0..<min(count, 30)) + selected.filter { $0 >= 0 && $0 < count })).sorted()
    }

    /// The file keeps every look until it passes 2 MB, then starts again.
    static func keep(_ old: String) -> String {
        old.utf8.count > 2_000_000 ? "" : old
    }

    static func looks(in text: String) -> Int {
        text.components(separatedBy: "\n").filter { $0.hasPrefix("===== Look ") }.count
    }
}
