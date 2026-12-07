import AppKit
import ApplicationServices

/// The Reminders single keys' key tap: on only while the setting is on and Reminders is in
/// front. Takes a key only by RemindersKeys' rules; anything else goes to Reminders.
@MainActor
final class RemindersKeyTap {
    static let shared = RemindersKeyTap()
    static let enabledKey = "RemindersSingleKeys"

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Where the tap says why, in keys.log; replaced in tests. Reasons only, never a key.
    var note: @MainActor (String) -> Void = { KeysLog.note("reminders: " + $0) }
    private var lastNote: (line: String, at: Date)?
    /// A g or * waiting for its second key.
    private var pending: Character?
    private var pendingSince = Date.distantPast
    /// The last key taken: its repeats are taken too, even once focus has moved (a held c
    /// would otherwise type into the new reminder's title).
    private var heldKey: Character?

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    func update(front bundleID: String?) {
        if Self.isEnabled, bundleID == RemindersApp.bundleID { install() } else { remove() }
    }

    private func install() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            nonisolated(unsafe) let event = event
            let takes = MainActor.assumeIsolated { RemindersKeyTap.shared.takes(type: type, event: event) }
            return takes ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            note("tap not created: macOS refused it (Accessibility)")
            ToastController.shared.show(Toast(systemImage: "keyboard", title: "Reminders keys are off", subtitle: "macOS didn't allow the key tap (Accessibility)"), for: .seconds(4))
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        note("tap on: Reminders in front")
    }

    func remove() {
        if tap != nil { note("tap off: Reminders not in front") }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        MailKeyHelp.reminders.close()
        RemindersKeyActions.dueDatePrompt.close()
        RemindersKeyActions.listPicker.close()
        pending = nil
    }

    /// A reason, logged once a minute while it stays the same: typing in a title passes
    /// keys for the same reason over and over.
    func passed(_ reason: String, now: Date = .now) {
        if let lastNote, lastNote.line == reason, now.timeIntervalSince(lastNote.at) < 60 { return }
        lastNote = (reason, now)
        note("key passed: \(reason)")
    }

    /// Whether the tap takes this key from Reminders; false whenever in doubt. The closures
    /// are for tests: `perform` and `escape` run after the tap returns, so the key is gone
    /// before Reminders' menu is used.
    func takes(type: CGEventType, event: CGEvent, ownPanelHasKeyboard: Bool = NSApp.keyWindow != nil,
               helpIsOpen: Bool = MailKeyHelp.reminders.isOpen, closeHelp: @MainActor () -> Void = { MailKeyHelp.reminders.close() },
               focus: @MainActor () -> RemindersKeys.Focus? = RemindersKeyActions.readFocus,
               perform: @escaping @MainActor (RemindersKeys.Action) -> Void = { action in DispatchQueue.main.async { MainActor.assumeIsolated { RemindersKeyActions.perform(action) } } },
               escape: @escaping @MainActor (RemindersKeys.EscapePlan) -> Void = { plan in DispatchQueue.main.async { MainActor.assumeIsolated { RemindersKeyActions.escape(plan) } } }) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            note("tap turned off by macOS; back on")
            return false
        }
        guard type == .keyDown, var key = MailKeyTap.character(of: event) else { return false }
        let flags = event.flags
        var modifiers: MailKeys.Modifiers = []
        let controlOnly = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn, .maskAlphaShift]) == .maskControl
        if let alias = MailKeys.controlAlias(key, controlOnly: controlOnly) {
            // ⌃N after g is j, not g j.
            key = alias
            pending = nil
        } else {
            if flags.contains(.maskShift) { modifiers.insert(.shift) }
            // Caps Lock counts as a modifier: it would make b into ⇧B.
            if !flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn, .maskAlphaShift]).isEmpty { modifiers.insert(.other) }
        }
        // A held key that was taken stays taken, wherever focus went after its first press
        // (a held b would type into the Due Date prompt, a held c into the new title).
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if !isRepeat { heldKey = nil }
        if isRepeat, key == heldKey, !(RemindersKeys.single[key].map(RemindersKeys.repeats) ?? false) { return true }
        // One of OpenShelf's own panels (the Due Date prompt) has the keyboard: every key is
        // typed there.
        if ownPanelHasKeyboard, !helpIsOpen { return false }
        // The help panel never has the keyboard: any key closes it, and is taken (doing
        // nothing else) only where a Reminders key would be; typing still goes to Reminders.
        if helpIsOpen {
            closeHelp()
            return RemindersKeys.refusal(focus(), modifiers: modifiers) == nil
        }
        if Date().timeIntervalSince(pendingSince) > RemindersKeys.prefixTimeout { pending = nil }
        if key == RemindersKeys.escape {
            pending = nil
            guard !isRepeat else { return false }
            let plan = RemindersKeys.escapePlan(focus(), modifiers: modifiers)
            guard plan != .pass else { return false }
            escape(plan)
            return true
        }
        let outcome = RemindersKeys.outcome(for: key, pending: pending)
        pending = nil
        guard outcome != .pass else { return false }
        if let refusal = RemindersKeys.refusal(focus(), modifiers: modifiers) {
            passed(refusal)
            return false
        }
        switch outcome {
        case .pass:
            return false
        case .prefix(let prefix):
            // A held g is one g.
            guard !isRepeat else { return true }
            pending = prefix
            pendingSince = Date()
            heldKey = key
            return true
        case .act(let action):
            // A held key: its repeats are taken and do nothing, except j and k.
            if isRepeat, !RemindersKeys.repeats(action) { return true }
            heldKey = key
            perform(action)
            return true
        }
    }
}

/// What a Reminders single key does, through Reminders' own menu items and its reminder
/// list's selection. Nothing here answers a Reminders dialog.
@MainActor
enum RemindersKeyActions {
    /// b's prompt: Mail's snooze prompt titled "Due Date", with Reminders' own choices.
    static let dueDatePrompt = SnoozePrompt(title: "Due Date", menuPresets: RemindersKeys.duePresets, closesWhenLeft: true)
    /// v, l and g l: Mail's mailbox picker, for lists.
    static let listPicker = MailboxPicker(title: "List", placeholder: "Type part of a list name", noMatch: "No list matches", closesWhenLeft: true)

    /// A delete is being checked: another x does nothing until it is done.
    private(set) static var deleting = false

    static func app() -> AXUIElement? {
        guard let reminders = RemindersApp.running else { return nil }
        let app = AXUIElementCreateApplication(reminders.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.1)
        return app
    }

    static func hasKeyboard(pid: pid_t) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.1)
        guard let focused = AXMenuNode.element(systemWide, kAXFocusedApplicationAttribute) else { return false }
        var focusedPid: pid_t = 0
        return AXUIElementGetPid(focused, &focusedPid) == .success && focusedPid == pid
    }

    /// The outline's rows; nil when they can't be read.
    static func rows(_ outline: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(outline, kAXRowsAttribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    /// The first `count` rows only: a large list isn't read whole on every key.
    static func firstRows(_ outline: AXUIElement, count: Int) -> [AXUIElement] {
        var values: CFArray?
        guard AXUIElementCopyAttributeValues(outline, kAXRowsAttribute as CFString, 0, count, &values) == .success else { return [] }
        return (values as? [AXUIElement]) ?? []
    }

    /// The selected rows; nil when they can't be read.
    static func selectedRows(_ outline: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(outline, kAXSelectedRowsAttribute as CFString, &value) == .success else { return nil }
        return (value as? [AXUIElement]) ?? []
    }

    /// The identifier of the cell view in a row (TTRMRemindersListCellView in the reminder
    /// list, TTRMAccountsLists… in the sidebar), 3 levels deep at most.
    static func cellIdentifier(_ row: AXUIElement) -> String? {
        func find(_ node: AXUIElement, depth: Int) -> String? {
            if let id = AXMenuNode.string(node, kAXIdentifierAttribute), id.hasPrefix("TTRM") { return id }
            guard depth < 3 else { return nil }
            for child in AXMenuNode.childElements(node) { if let found = find(child, depth: depth + 1) { return found } }
            return nil
        }
        return find(row, depth: 0)
    }

    /// A reminder's row holds a TTRMRemindersListCellView with a title text field (Check
    /// Reminders looks 1 and 3); header rows hold static text only, and the empty
    /// new-reminder row's title is empty.
    static func isReminderRow(_ row: AXUIElement) -> Bool {
        func cell(_ node: AXUIElement, depth: Int) -> AXUIElement? {
            if AXMenuNode.string(node, kAXIdentifierAttribute) == "TTRMRemindersListCellView" { return node }
            guard depth < 3 else { return nil }
            for child in AXMenuNode.childElements(node) { if let found = cell(child, depth: depth + 1) { return found } }
            return nil
        }
        guard let view = cell(row, depth: 0) else { return false }
        return AXMenuNode.childElements(view).contains { child in
            guard AXMenuNode.string(child, kAXRoleAttribute) == kAXTextFieldRole else { return false }
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXValueAttribute as CFString, &value)
            return !((value as? String) ?? "").isEmpty
        }
    }

    /// Which outline this is, from the first rows' cell views: the reminder list (even the
    /// empty new-reminder row has its cell), the sidebar, or neither (an empty list).
    enum OutlineKind { case reminders, sidebar, unknown }

    static func outlineKind(_ outline: AXUIElement) -> OutlineKind {
        for row in firstRows(outline, count: 60) {
            switch cellIdentifier(row) {
            case "TTRMRemindersListCellView"?: return .reminders
            case let id? where id.hasPrefix("TTRMAccountsLists"): return .sidebar
            default: continue
            }
        }
        return .unknown
    }

    /// Reminders as the key rule needs it; nil when it can't be read. Reads the role first:
    /// anywhere but an outline (typing in a field), nothing more is read.
    static func readFocus() -> RemindersKeys.Focus? {
        guard let reminders = RemindersApp.running, let app = app(),
              let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return nil }
        let role = AXMenuNode.string(focused, kAXRoleAttribute)
        var focus = RemindersKeys.Focus(hasKeyboard: true, role: role, isEditable: false, isReminderList: false,
                                        windowIsStandard: true, hasSheetOrPopover: false)
        guard role == "AXOutline" else { return focus }
        var editable: CFTypeRef?
        AXUIElementCopyAttributeValue(focused, "AXEditable" as CFString, &editable)
        let window = AXMenuNode.element(app, kAXFocusedWindowAttribute)
        let kind = outlineKind(focused)
        focus.hasKeyboard = hasKeyboard(pid: reminders.processIdentifier)
        focus.isEditable = (editable as? Bool) ?? false
        focus.isReminderList = kind == .reminders
        focus.isSidebar = kind == .sidebar
        focus.windowIsStandard = window.flatMap { AXMenuNode.string($0, kAXSubroleAttribute) } == kAXStandardWindowSubrole
        focus.hasSheetOrPopover = MailKeyTap.hasSheetOrPopover(app)
        focus.selectedCount = selectedRows(focused)?.count ?? 0
        return focus
    }

    /// The reminders outline, when the key rule still holds now: checked again when an
    /// action runs, since the key went first and focus may have moved meanwhile.
    static func listIfStillAllowed() -> AXUIElement? {
        guard RemindersKeys.refusal(readFocus(), modifiers: []) == nil, let app = app(),
              let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else {
            KeysLog.note("reminders: action dropped, the reminder list no longer has the keyboard")
            return nil
        }
        return focused
    }

    static func perform(_ action: RemindersKeys.Action) {
        if action == .showKeys {
            MailKeyHelp.reminders.show()
            return
        }
        guard let list = listIfStillAllowed() else { return }
        if RemindersKeys.needsSelection(action), (selectedRows(list) ?? []).isEmpty {
            return say("Nothing selected", "Select a reminder first")
        }
        switch action {
        case .next: move(list, by: 1)
        case .previous: move(list, by: -1)
        case .firstReminder: selectEnd(list, last: false)
        case .lastReminder: selectEnd(list, last: true)
        case .complete: press(RemindersKeys.complete)
        case .delete: delete(list)
        case .dueDate: askDueDate(list)
        case .clearDueDate: press(RemindersKeys.dueDateMenu + [RemindersKeys.clearDue])
        case .newReminder: press(RemindersKeys.newReminder)
        case .undo: undo()
        case .showKeys: break
        case .flag: pressFirst(RemindersKeys.flagToggle)
        case .urgent: pressFirst(RemindersKeys.urgentToggle)
        case .info: press(RemindersKeys.info)
        case .addTag: press(RemindersKeys.addTag)
        case .indent: press(RemindersKeys.indent)
        case .outdent: press(RemindersKeys.outdent)
        case .search: press(RemindersKeys.search)
        case .priority(let name): press(RemindersKeys.priorityMenu + [name])
        case .goTo(let name): press(RemindersKeys.goToMenu + [name])
        case .moveToList: askList(list)
        case .goToList: askSidebarList()
        case .selectAll: press(RemindersKeys.selectAll)
        case .selectNone: AXUIElementSetAttributeValue(list, kAXSelectedRowsAttribute as CFString, [] as CFArray)
        }
    }

    static func move(_ list: AXUIElement, by step: Int) {
        guard let rows = rows(list) else { return }
        let current = selectedRows(list)?.first.flatMap { row in rows.firstIndex { CFEqual($0, row) } }
        guard let target = RemindersKeys.targetRow(current: current, step: step, count: rows.count, isReminder: { isReminderRow(rows[$0]) }) else { return }
        let result = AXUIElementSetAttributeValue(list, kAXSelectedRowsAttribute as CFString, [rows[target]] as CFArray)
        AXUIElementPerformAction(rows[target], "AXScrollToVisible" as CFString)
        KeysLog.note("reminders: \(step > 0 ? "j" : "k"): row \(target + 1) of \(rows.count), \(result == .success ? "selected" : "AXError \(result.rawValue)")")
    }

    /// g g and G: the first or last reminder.
    static func selectEnd(_ list: AXUIElement, last: Bool) {
        guard let rows = rows(list),
              let target = RemindersKeys.targetRow(current: nil, step: last ? -1 : 1, count: rows.count, isReminder: { isReminderRow(rows[$0]) }) else { return }
        AXUIElementSetAttributeValue(list, kAXSelectedRowsAttribute as CFString, [rows[target]] as CFArray)
        AXUIElementPerformAction(rows[target], "AXScrollToVisible" as CFString)
    }

    static func escape(_ plan: RemindersKeys.EscapePlan) {
        guard let app = app(), let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return }
        switch plan {
        case .pass:
            return
        case .clearSelection:
            guard outlineKind(focused) == .reminders else { return }
            AXUIElementSetAttributeValue(focused, kAXSelectedRowsAttribute as CFString, [] as CFArray)
        case .focusList:
            guard let window = AXMenuNode.element(app, kAXFocusedWindowAttribute), let list = reminderList(in: window, depth: 0) else { return }
            AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// The reminders outline anywhere in `window` (the sidebar's outline is skipped).
    static func reminderList(in element: AXUIElement, depth: Int) -> AXUIElement? {
        outline(.reminders, in: element, depth: depth)
    }

    /// The outline of `kind` anywhere in `element`.
    static func outline(_ kind: OutlineKind, in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth < 8 else { return nil }
        for child in AXMenuNode.childElements(element) {
            if AXMenuNode.string(child, kAXRoleAttribute) == "AXOutline" {
                if outlineKind(child) == kind { return child }
                continue
            }
            if let found = outline(kind, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    static func menuBar() -> [MenuNode]? {
        guard let app = app() else { return nil }
        AXUIElementSetMessagingTimeout(app, 1)
        guard let bar = AXMenuNode.element(app, kAXMenuBarAttribute) else { return nil }
        return AXMenuNode.childElements(bar).map(AXMenuNode.init)
    }

    /// Reminders' menu item at `path` when it is there and on; else a toast says why.
    static func enabledItem(_ path: [String], label: String? = nil) -> MenuNode? {
        let name = label ?? path.joined(separator: " › ")
        guard let bar = menuBar() else { return notPressed(name, "Reminders' menus can't be read") }
        guard let item = MailMenu.find(path, in: bar) else { return notPressed(name, "no \(name) in Reminders' menu") }
        guard item.isEnabled else { return notPressed(name, "\(label == nil ? path.last ?? name : name) is off here") }
        return item
    }

    /// Presses Reminders' menu item at `path`, once. `label` stands for the path in logs
    /// and toasts when its last title is a list's name.
    @discardableResult
    static func press(_ path: [String], label: String? = nil) -> Bool {
        guard let item = enabledItem(path, label: label) else { return false }
        let name = label ?? path.joined(separator: " › ")
        guard item.press() else {
            _ = notPressed(name, "\(label == nil ? path.last ?? name : name) didn't respond")
            return false
        }
        KeysLog.note("reminders: menu \(name): pressed")
        return true
    }

    /// Presses the first of `paths` that Reminders' menu has (a toggle shows one title or
    /// the other).
    @discardableResult
    static func pressFirst(_ paths: [[String]]) -> Bool {
        guard let bar = menuBar() else { return notPressed(paths[0].joined(separator: " › "), "Reminders' menus can't be read") != nil }
        return press(firstPresent(paths, in: bar))
    }

    /// The first of `paths` that `bar` has; the first path when none is there (its press then
    /// says it's missing).
    static func firstPresent(_ paths: [[String]], in bar: [MenuNode]) -> [String] {
        paths.first { MailMenu.find($0, in: bar) != nil } ?? paths[0]
    }

    private static func notPressed(_ name: String, _ reason: String) -> MenuNode? {
        KeysLog.note("reminders: menu \(name): not pressed, \(reason)")
        ToastController.shared.show(Toast(systemImage: "keyboard", title: "Reminders key did nothing", subtitle: reason), for: .seconds(3))
        return nil
    }

    /// A dialog of Reminders' own is up: a sheet or popover, a window that isn't standard,
    /// or a window other than `window` in front.
    static func dialogUp(app: AXUIElement, window: AXUIElement?) -> Bool {
        if MailKeyTap.hasSheetOrPopover(app) { return true }
        guard let front = AXMenuNode.element(app, kAXFocusedWindowAttribute) else { return true }
        if AXMenuNode.string(front, kAXSubroleAttribute) != kAXStandardWindowSubrole { return true }
        return window.map { !CFEqual($0, front) } ?? false
    }

    static func undoTitle() -> String? {
        guard let edit = menuBar()?.first(where: { $0.title == "Edit" }) else { return nil }
        let titles = edit.children.map(\.title)
        return MailKeys.undoIndex(in: titles).map { titles[$0] }
    }

    private static func say(_ title: String, _ subtitle: String? = nil, image: String = "keyboard") {
        ToastController.shared.show(Toast(systemImage: image, title: title, subtitle: subtitle), for: .seconds(3))
    }

    /// x: Edit › Delete once, on what the list has selected, and only reminders (never a
    /// header or the new-reminder row). Reminders' own dialogs (repeating reminders,
    /// subtasks) are left for David; "Deleted" is said only when the selected rows left and
    /// no dialog is up. The press's own answer isn't trusted: a dialog it opens can make it
    /// answer an error.
    static func delete(_ list: AXUIElement) {
        guard !deleting else { return }
        guard let app = app(), let rowsBefore = rows(list), let selected = selectedRows(list) else {
            return say("Not deleted", "Reminders' list can't be read")
        }
        guard !selected.isEmpty else { return say("Nothing selected", "Select a reminder first") }
        guard selected.allSatisfy(isReminderRow) else { return say("Not deleted", "Select only reminders") }
        guard let item = enabledItem(RemindersKeys.delete) else { return }
        let window = AXMenuNode.element(app, kAXFocusedWindowAttribute)
        deleting = true
        _ = item.press()
        KeysLog.note("reminders: menu Edit › Delete: pressed on \(selected.count) selected")
        Task { @MainActor in
            defer { deleting = false }
            var result = RemindersKeys.DeleteResult.notYet
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(250))
                let dialog = dialogUp(app: app, window: window)
                let rowsNow = dialog ? nil : rows(list)
                let gone = rowsNow.map { now in !selected.contains { old in now.contains { CFEqual($0, old) } } }
                result = RemindersKeys.deleteResult(rowsBefore: rowsBefore.count, selectedBefore: selected.count, rowsAfter: rowsNow?.count,
                                                    selectedGone: gone, dialogUp: dialog, undoTitle: dialog ? nil : undoTitle())
                if result != .notYet { break }
            }
            KeysLog.note("reminders: x on \(selected.count) selected: \(result)")
            if let toast = RemindersKeys.deleteToast(result) { say(toast, image: "trash") }
        }
    }

    /// b: the prompt opens only with a reminder selected; the choice is pressed only if the
    /// rule still holds then.
    static func askDueDate(_ list: AXUIElement) {
        guard let selected = selectedRows(list), !selected.isEmpty else { return say("Nothing selected", "Select a reminder first", image: "calendar") }
        // A typed date is for the one reminder selected now: its row and its title, kept in
        // memory only, to check it is still the same reminder before anything is written.
        let rowAtOpen = selected.count == 1 ? selected[0] : nil
        let titleAtOpen = rowAtOpen.flatMap(titleField).flatMap { AXMenuNode.string($0, kAXValueAttribute) }
        dueDatePrompt.show(onChoose: { date in setTypedDueDate(date, typed: dueDatePrompt.chosenText, row: rowAtOpen, title: titleAtOpen) },
                           onMenuPreset: { setDueDate($0) })
    }

    /// A typed date, through the reminder's QuickBar (Check Reminders look 9), with David's
    /// OK (2026-12-07, via orc): only the selected reminder's Date and Time fields are set,
    /// and focus is moved only to show the QuickBar and to give the list the keyboard back.
    /// Order: the same row and title are checked; the cursor goes into the title so the
    /// QuickBar shows; Time (when typed and the reminder shows one) then Date, or Date then
    /// Time for a reminder with no time yet, are set and confirmed, stopping at
    /// a Reminders dialog or at `typedDueDateCap`; the list gets the keyboard back; the row's
    /// own due line is read; on a mismatch Edit › Undo is pressed once per write Reminders
    /// took, only while it reads "Undo Due Date Change" or "Undo Time Change" and didn't
    /// before. keys.log gets steps and times, never a value.
    static func setTypedDueDate(_ date: Date, typed: String, row rowAtOpen: AXUIElement?, title titleAtOpen: String?) {
        RemindersApp.running?.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            let setsTime = RemindersKeys.typedTime(typed)
            let result = await writeTypedDueDate(date, setsTime: setsTime, rowAtOpen: rowAtOpen, titleAtOpen: titleAtOpen)
            KeysLog.note("reminders: typed due date: \(RemindersKeys.logLine(result))")
            let (title, subtitle) = RemindersKeys.typedDueDateToast(result)
            say(title, subtitle, image: "calendar")
        }
    }

    private static func writeTypedDueDate(_ date: Date, setsTime: Bool, rowAtOpen: AXUIElement?, titleAtOpen: String?) async -> RemindersKeys.TypedDueDateResult {
        let clock = ContinuousClock()
        let started = clock.now
        func step(_ name: String) { KeysLog.note("reminders: typed due date: \(name) at \(Int((clock.now - started) / .milliseconds(1))) ms") }
        func inTime() -> Bool { clock.now - started < RemindersKeys.typedDueDateCap }
        guard let app = app(), let list = listIfStillAllowed(), let selected = selectedRows(list) else { return .notSet("Reminders' list can't be read") }
        let row = rowAtOpen.flatMap { row in selected.count == 1 && CFEqual(selected[0], row) ? row : nil }
        let title = row.flatMap(titleField)
        let sameReminder = row != nil && title.flatMap { AXMenuNode.string($0, kAXValueAttribute) } == titleAtOpen && titleAtOpen != nil
        if let refusal = RemindersKeys.typedDueDateRefusal(selected: selected.count, sameRow: sameReminder) { return .notSet(refusal) }
        guard let row, let title, isReminderRow(row) else { return .notSet("Select a reminder first") }
        AXUIElementSetMessagingTimeout(row, 0.1)
        AXUIElementSetMessagingTimeout(title, 0.1)
        let window = AXMenuNode.element(app, kAXFocusedWindowAttribute)
        let undoBefore = undoTitle()
        step("Undo before: \(undoBefore.map(RemindersCheckText.menuTitle) ?? "unread")")
        var run = RemindersKeys.TypedDueDateRun(setsTime: setsTime, undoAmbiguous: undoBefore.map(RemindersKeys.dueDateUndoTitles.contains) == true)

        // The cursor goes into the title: from here until the list has the keyboard back,
        // David's typing would go there.
        let focused = AXUIElementSetAttributeValue(title, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        step("title focused (\(focused == .success ? "ok" : "AXError \(focused.rawValue)"))")
        var dateField: AXUIElement?
        while dateField == nil, clock.now - started < .milliseconds(500) {
            try? await Task.sleep(for: .milliseconds(50))
            dateField = element(withID: RemindersKeys.quickBarDateID, in: row, depth: 0)
        }
        run.dateBarShown = dateField != nil
        if let dateField {
            AXUIElementSetMessagingTimeout(dateField, 0.1)
            step("date field found")
            // A reminder that already has a time shows a Time field (look 9). The time goes in
            // first, on the day the reminder already has: a new date can take the row out of
            // view (a Today list) or rebuild it, and with it the Time field (David's runs on
            // 2026-12-07, on a reminder due today).
            let timeBefore = setsTime ? timeField(in: row) : nil
            if let timeBefore, inTime() {
                AXUIElementSetMessagingTimeout(timeBefore, 0.1)
                if setAndConfirm(timeBefore, RemindersKeys.fieldTime(date, calendar: .current), name: "time") { run.writes += 1 }
                step("time first: \(run.writes == 1 ? "set" : "not set")")
                run.dialog = dialogUp(app: app, window: window)
            }
            let timeDone = timeBefore != nil && run.writes == 1
            if !run.dialog, timeBefore == nil || timeDone, inTime() {
                let before = run.writes
                if setAndConfirm(dateField, RemindersKeys.fieldDate(date, calendar: .current), name: "date") { run.writes += 1 }
                step("date \(run.writes > before ? "set" : "not set")")
                run.dialog = dialogUp(app: app, window: window)
            }
            let editing = editingCell(app)
            step("after the date: row readable \(AXMenuNode.string(row, kAXRoleAttribute) != nil ? "yes" : "no"), cell being edited \(editing == nil ? "not found" : "found"), focus on \(focusShape(app))")
            // A reminder with no date shows no Time field until it has one, and the date
            // saves late (David's run on 4eb9af0: Undo still read "Undo Add Reminder" 800 ms
            // after the date was confirmed). Looked for up to the cap, in the cell being
            // edited and in the row.
            if setsTime, timeBefore == nil, run.writes == 1, !run.dialog {
                // Look 10 (2026-12-07): once a date is set, QuickBar.ID.Time is there but
                // empty, with no text field in it, until the reminder has a time. Focus on it
                // opens its text field; read back before anything is written.
                var box: AXUIElement?
                while box == nil, inTime() {
                    box = editingCell(app).flatMap(timeBox) ?? timeBox(in: row)
                    if box == nil { try? await Task.sleep(for: .milliseconds(50)) }
                }
                var field = box.flatMap(textField)
                if let box, field == nil, inTime() {
                    AXUIElementSetMessagingTimeout(box, 0.1)
                    let focus = AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    while field == nil, inTime() {
                        try? await Task.sleep(for: .milliseconds(50))
                        field = textField(in: box)
                    }
                    step("time box: focus \(code(focus)), text field \(field == nil ? "didn't open" : "open")")
                }
                run.noTimeField = field == nil
                if let field, inTime() {
                    AXUIElementSetMessagingTimeout(field, 0.1)
                    if setAndConfirm(field, RemindersKeys.fieldTime(date, calendar: .current), name: "time") { run.writes += 1 }
                }
                step(field == nil ? "no time field" : "time \(run.writes == 2 ? "set" : "not set")")
                run.dialog = dialogUp(app: app, window: window)
            }
            run.outOfTime = !inTime()
        }
        // A Reminders dialog is David's: nothing more is done, not even giving the list focus.
        if run.dialog {
            step("a Reminders dialog is up")
            return RemindersKeys.typedDueDateOutcome(run, when: "")
        }
        run.focusBack = giveListTheKeyboard(list)
        step(run.focusBack ? "list has the keyboard" : "list doesn't have the keyboard")
        guard run.writes > 0 else { return RemindersKeys.typedDueDateOutcome(run, when: "") }
        // Reminders' own rendering of the due date, out of editing: not the text written.
        // The save and the redraw land late (David's run on 4eb9af0: no due line 340 ms
        // after the list had the keyboard, yet the date stuck), so the row is read again
        // every 100 ms for up to `typedDueDateReadBack`, found again by its title (in memory
        // only) each time.
        let readUntil = clock.now + RemindersKeys.typedDueDateReadBack
        var matches: [AXUIElement]?
        var line: String?
        var undoNow: String?
        repeat {
            try? await Task.sleep(for: .milliseconds(100))
            matches = rows(list).map { $0.filter { titleField(in: $0).flatMap { AXMenuNode.string($0, kAXValueAttribute) } == titleAtOpen } }
            line = matches?.count == 1 ? dueLine(in: matches![0]) : nil
            run.landed = RemindersKeys.rowShowsDue(line, date: date, setsTime: setsTime, now: .now, calendar: .current)
            undoNow = undoTitle()
            run.leftList = matches?.isEmpty == true
            run.ourUndo = RemindersKeys.undoCount(writes: run.writes, undoBefore: undoBefore, undoNow: undoNow) > 0
            // Left the list and Undo names ours: nothing more will show.
            if RemindersKeys.movedOut(run) { break }
        } while !run.landed && clock.now < readUntil
        step("rows with that title: \(matches.map { "\($0.count)" } ?? "unread")\(matches?.count == 1 ? ", " + cellShape(matches![0]) : "")")
        step("row shows \(run.landed ? "the date asked" : "another date or none") (due line \(line.map { "shaped \"\(RemindersKeys.dueLineShape($0))\"" } ?? "none")); Undo now: \(undoNow.map(RemindersCheckText.menuTitle) ?? "unread")")
        if !run.landed, !RemindersKeys.movedOut(run) {
            var allowed = RemindersKeys.undoCount(writes: run.writes, undoBefore: undoBefore, undoNow: undoNow)
            while allowed > 0, let undo = undoTitle(), RemindersKeys.dueDateUndoTitles.contains(undo), press(["Edit", undo]) {
                run.undone += 1
                allowed -= 1
                try? await Task.sleep(for: .milliseconds(150))
            }
            step("undone \(run.undone)")
        }
        let when = RemindersKeys.describeDue(date, setsTime: setsTime, calendar: .current) + (setsTime ? "" : " (its time, if any, kept)")
        return RemindersKeys.typedDueDateOutcome(run, when: when)
    }

    /// The focused element's role and identifier, for keys.log: no value.
    private static func focusShape(_ app: AXUIElement) -> String {
        guard let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return "nothing" }
        let role = AXMenuNode.string(focused, kAXRoleAttribute) ?? "unknown"
        return AXMenuNode.string(focused, kAXIdentifierAttribute).map { "\(role) id=\($0)" } ?? role
    }

    /// A row's cell view for keys.log, with no value: its role and the roles of its
    /// children ("AXGroup: AXUnknown, AXTextField, AXButton, AXStaticText").
    private static func cellShape(_ row: AXUIElement) -> String {
        guard let cell = element(withID: "TTRMRemindersListCellView", in: row, depth: 0) else { return "no cell view" }
        let roles = AXMenuNode.childElements(cell).map { AXMenuNode.string($0, kAXRoleAttribute) ?? "unknown" }
        return "\(AXMenuNode.string(cell, kAXRoleAttribute) ?? "unknown"): \(roles.joined(separator: ", "))"
    }

    /// The QuickBar's Time text field: the text field inside RemindersList.QuickBar.ID.Time
    /// (look 9), or nil when the reminder has no time yet (look 10: the box is empty).
    private static func timeField(in cell: AXUIElement) -> AXUIElement? {
        timeBox(in: cell).flatMap(textField)
    }

    /// RemindersList.QuickBar.ID.Time, with or without a text field in it.
    private static func timeBox(in cell: AXUIElement) -> AXUIElement? {
        element(withID: RemindersKeys.quickBarTimeID, in: cell, depth: 0)
    }

    private static func textField(in box: AXUIElement) -> AXUIElement? {
        AXMenuNode.childElements(box).first { AXMenuNode.string($0, kAXRoleAttribute) == kAXTextFieldRole }
    }

    /// The TTRMRemindersListCellView holding the app's focused element (the reminder being
    /// edited), 8 levels up at most.
    static func editingCell(_ app: AXUIElement) -> AXUIElement? {
        var node = AXMenuNode.element(app, kAXFocusedUIElementAttribute)
        for _ in 0..<8 {
            guard let current = node else { return nil }
            if AXMenuNode.string(current, kAXIdentifierAttribute) == "TTRMRemindersListCellView" { return current }
            node = AXMenuNode.element(current, kAXParentAttribute)
        }
        return nil
    }

    /// The row's due line: the static text of its TTRMRemindersListCellView (looks 7 and 9),
    /// read only out of editing.
    static func dueLine(in row: AXUIElement) -> String? {
        guard let cell = element(withID: "TTRMRemindersListCellView", in: row, depth: 0) else { return nil }
        return AXMenuNode.childElements(cell).first { AXMenuNode.string($0, kAXRoleAttribute) == kAXStaticTextRole }
            .flatMap { AXMenuNode.string($0, kAXValueAttribute) }
    }

    /// Sets a QuickBar field's text and confirms it, as typing and Return would: the field
    /// gets focus first, so the edit goes through its field editor. A text field saves only
    /// when an edit ends; a value set on a field that isn't being edited changes what it
    /// shows and nothing else (2026-12-07, David's first run: "date set", but Undo never
    /// named a due date change and the row showed no date). Each call's answer goes to
    /// keys.log as a code, never the text.
    private static func setAndConfirm(_ field: AXUIElement, _ text: String, name: String) -> Bool {
        let focus = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let value = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString)
        let kept = AXMenuNode.string(field, kAXValueAttribute) == text
        let confirm = AXUIElementPerformAction(field, kAXConfirmAction as CFString)
        KeysLog.note("reminders: typed due date: \(name): focus \(code(focus)), value \(code(value)) (field shows it: \(kept ? "yes" : "no")), confirm \(code(confirm))")
        return value == .success && confirm == .success
    }

    private static func code(_ error: AXError) -> String { error == .success ? "ok" : "AXError \(error.rawValue)" }

    /// Focus back on the reminder list; true when it has the keyboard again.
    private static func giveListTheKeyboard(_ list: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard let app = app(), let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(focused, list)
    }

    /// The reminder's title: the first text field of its TTRMRemindersListCellView (looks 1,
    /// 3 and 9: id _NS:31).
    static func titleField(in row: AXUIElement) -> AXUIElement? {
        guard let cell = element(withID: "TTRMRemindersListCellView", in: row, depth: 0) else { return nil }
        return AXMenuNode.childElements(cell).first { AXMenuNode.string($0, kAXRoleAttribute) == kAXTextFieldRole }
    }

    /// The element with Accessibility identifier `id` in `element`, 5 levels deep at most.
    static func element(withID id: String, in element: AXUIElement, depth: Int) -> AXUIElement? {
        if AXMenuNode.string(element, kAXIdentifierAttribute) == id { return element }
        guard depth < 5 else { return nil }
        for child in AXMenuNode.childElements(element) {
            if let found = self.element(withID: id, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    /// After a choice in the prompt: Reminders gets the front back, then Edit › Mark Due
    /// Date As › that choice, if the key rule holds and a reminder is still selected. A
    /// dialog after it (a repeating reminder) is David's: no toast then.
    static func setDueDate(_ title: String) {
        RemindersApp.running?.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard let app = app(), let list = listIfStillAllowed(), let selected = selectedRows(list), !selected.isEmpty else {
                return say("Due Date not set", "Select a reminder first", image: "calendar")
            }
            let window = AXMenuNode.element(app, kAXFocusedWindowAttribute)
            guard let item = enabledItem(RemindersKeys.dueDateMenu + [title]) else { return }
            _ = item.press()
            KeysLog.note("reminders: menu Edit › Mark Due Date As › \(title): pressed")
            try? await Task.sleep(for: .milliseconds(300))
            if !dialogUp(app: app, window: window) { say("Due Date: \(title)", image: "calendar") }
        }
    }

    /// Opens the list picker on `names`; the chosen name comes back after Reminders has the
    /// front again.
    /// `titles` are every title read, so a list whose name shows twice (two accounts, or a
    /// header) is refused rather than guessed.
    static func pickList(_ titles: [String], then act: @escaping (String) -> Void) {
        let names = RemindersKeys.listNames(titles)
        let rows = names.map(RemindersKeys.pickerRow)
        listPicker.show(mailboxes: rows, recent: []) { chosen in
            guard let index = rows.firstIndex(of: chosen) else { return }
            guard !RemindersKeys.isRepeated(names[index], in: titles) else {
                return say("Not done", "Two lists have that name: use Reminders' own menu", image: "list.bullet")
            }
            RemindersApp.running?.activate()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                act(names[index])
            }
        }
    }

    /// v and l: a picker of Edit › List's lists; the chosen one is pressed only if the rule
    /// still holds and a reminder is still selected. List names are never logged.
    static func askList(_ list: AXUIElement) {
        guard let bar = menuBar(), let menu = MailMenu.find(RemindersKeys.listMenu, in: bar), menu.isEnabled else {
            return say("Can't move", "Edit › List is off here", image: "list.bullet")
        }
        let titles = menu.children.map(\.title)
        guard !RemindersKeys.listNames(menu.children.filter(\.isEnabled).map(\.title)).isEmpty else {
            return say("Can't move", "Edit › List has no lists", image: "list.bullet")
        }
        pickList(titles) { name in
            guard let list = listIfStillAllowed(), let selected = selectedRows(list), !selected.isEmpty else {
                return say("Not moved", "Select a reminder first", image: "list.bullet")
            }
            press(RemindersKeys.listMenu + [name], label: "Edit › List › the chosen list")
        }
    }

    /// g l: a picker of the sidebar's lists; the chosen row is selected in the sidebar.
    static func askSidebarList() {
        guard let shown = sidebarRows() else {
            return say("Can't go to a list", "Reminders' sidebar can't be read", image: "list.bullet")
        }
        let titles = shown.rows.compactMap(sidebarName)
        guard !RemindersKeys.listNames(titles).isEmpty else { return say("Can't go to a list", "The sidebar shows no lists", image: "list.bullet") }
        pickList(titles) { name in
            guard listIfStillAllowed() != nil, let (sidebar, rows) = sidebarRows(),
                  let row = rows.first(where: { sidebarName($0) == name }) else {
                return say("Didn't go to the list", "It's no longer in the sidebar", image: "list.bullet")
            }
            let result = AXUIElementSetAttributeValue(sidebar, kAXSelectedRowsAttribute as CFString, [row] as CFArray)
            AXUIElementPerformAction(row, "AXScrollToVisible" as CFString)
            KeysLog.note("reminders: g l: sidebar row \(result == .success ? "selected" : "AXError \(result.rawValue)")")
        }
    }

    /// The sidebar's outline in Reminders' front window, and its rows.
    static func sidebarRows() -> (sidebar: AXUIElement, rows: [AXUIElement])? {
        guard let app = app(), let window = AXMenuNode.element(app, kAXFocusedWindowAttribute),
              let sidebar = outline(.sidebar, in: window, depth: 0), let rows = rows(sidebar) else { return nil }
        return (sidebar, rows)
    }

    /// A sidebar row's list name: the text field in its TTRMAccountsListsTableCellView
    /// (Check Reminders look 1); nil for any other row.
    static func sidebarName(_ row: AXUIElement) -> String? {
        guard cellIdentifier(row)?.hasPrefix("TTRMAccountsLists") == true else { return nil }
        func field(_ node: AXUIElement, depth: Int) -> String? {
            if AXMenuNode.string(node, kAXRoleAttribute) == kAXTextFieldRole { return AXMenuNode.string(node, kAXValueAttribute) }
            guard depth < 3 else { return nil }
            for child in AXMenuNode.childElements(node) { if let found = field(child, depth: depth + 1) { return found } }
            return nil
        }
        return field(row, depth: 0)
    }

    /// u and z: Edit's first item that is "Undo" or starts with "Undo ", when it is on.
    static func undo() {
        guard let bar = menuBar(), let edit = bar.first(where: { $0.title == "Edit" }) else { return }
        let titles = edit.children.map(\.title)
        guard let index = MailKeys.undoIndex(in: titles) else { return }
        press(["Edit", titles[index]])
    }
}
