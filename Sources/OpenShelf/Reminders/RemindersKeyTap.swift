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
    /// The key held down is a ⌘J or ⌘K that was taken.
    private var heldListKey = false
    /// When a key last went to Reminders, and when j or k last selected the first reminder
    /// (`RemindersKeys.typeSelectPause`).
    private var lastPassedAt = Date.distantPast
    private var selectedFirstAt = Date.distantPast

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
               undoWaiting: @MainActor () -> Bool = { RemindersKeyActions.dueDateUndoWaiting },
               landing: @MainActor () -> Bool = { RemindersKeyActions.landing },
               perform: @escaping @MainActor (RemindersKeys.Action) -> Void = { action in DispatchQueue.main.async { MainActor.assumeIsolated { RemindersKeyActions.perform(action) } } },
               escape: @escaping @MainActor (RemindersKeys.EscapePlan) -> Void = { plan in DispatchQueue.main.async { MainActor.assumeIsolated { RemindersKeyActions.escape(plan) } } },
               selectFirst: @escaping @MainActor (String) -> Void = { key in DispatchQueue.main.async { MainActor.assumeIsolated { RemindersKeyActions.selectFirstReminder(key) } } },
               moveFocus: @MainActor (RemindersKeys.Focus?) -> RemindersKeys.Focus? = RemindersKeyActions.withSidebarList,
               now: @MainActor () -> Date = { .now }) -> Bool {
        let taken = decide(type: type, event: event, ownPanelHasKeyboard: ownPanelHasKeyboard, helpIsOpen: helpIsOpen, closeHelp: closeHelp,
                           focus: focus, undoWaiting: undoWaiting, landing: landing, perform: perform, escape: escape,
                           selectFirst: selectFirst, moveFocus: moveFocus, now: now)
        if type == .keyDown, !taken { lastPassedAt = now() }
        return taken
    }

    private func decide(type: CGEventType, event: CGEvent, ownPanelHasKeyboard: Bool, helpIsOpen: Bool,
                        closeHelp: @MainActor () -> Void, focus: @MainActor () -> RemindersKeys.Focus?,
                        undoWaiting: @MainActor () -> Bool, landing: @MainActor () -> Bool,
                        perform: @escaping @MainActor (RemindersKeys.Action) -> Void,
                        escape: @escaping @MainActor (RemindersKeys.EscapePlan) -> Void,
                        selectFirst: @escaping @MainActor (String) -> Void,
                        moveFocus: @MainActor (RemindersKeys.Focus?) -> RemindersKeys.Focus?, now: @MainActor () -> Date) -> Bool {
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
        if !isRepeat {
            heldKey = nil
            heldListKey = false
        }
        let commandOnly = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]) == .maskCommand
        if let action = RemindersKeys.commandAction(key, commandOnly: commandOnly) {
            pending = nil
            return takesListKey(action, isRepeat: isRepeat, ownPanelHasKeyboard: ownPanelHasKeyboard, helpIsOpen: helpIsOpen,
                                closeHelp: closeHelp, focus: focus, landing: landing(), perform: perform)
        }
        // ⌘ let go first: the j or k still held does nothing.
        if isRepeat, heldListKey { return true }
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
            // In the search field the Esc still goes to Reminders, which clears the search.
            return plan != .leaveSearch
        }
        let outcome = RemindersKeys.outcome(for: key, pending: pending)
        pending = nil
        guard outcome != .pass else { return false }
        let isMove = outcome == .act(.next) || outcome == .act(.previous)
        if !isMove, now().timeIntervalSince(selectedFirstAt) < RemindersKeys.typeSelectPause {
            passed("right after j or k selected the first reminder (a list's name being typed?)")
            return false
        }
        let offList = RemindersKeys.takenOffTheList(outcome) && undoWaiting()
        let current = focus()
        if outcome == .prefix("g"), !offList, current?.isSidebar == true, now().timeIntervalSince(lastPassedAt) < RemindersKeys.typeSelectPause {
            passed("g right after another key (a list's name being typed?)")
            return false
        }
        if let refusal = RemindersKeys.refusal(current, modifiers: modifiers, undoWaiting: offList,
                                                     landing: landing() && RemindersKeys.waitsForLanding(outcome),
                                                     goesToList: RemindersKeys.goesToList(outcome)) {
            if isMove, let moving = moveFocus(current), RemindersKeys.selectsFirstReminder(moving, modifiers: modifiers, key: key) {
                // The sidebar's type-to-select: a j or k right after another key is part of a name.
                if moving.isSidebar, now().timeIntervalSince(lastPassedAt) < RemindersKeys.typeSelectPause {
                    passed("j or k right after another key (a list's name being typed?)")
                    return false
                }
                heldKey = key
                selectedFirstAt = now()
                selectFirst(String(key))
                return true
            }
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
            // A held key: its repeats are taken and do nothing, except j and k (⌘J and ⌘K above).
            if isRepeat, !RemindersKeys.repeats(action) { return true }
            heldKey = key
            perform(action)
            return true
        }
    }

    /// ⌘J and ⌘K, by `RemindersKeys.listKeyPlan`. Held, they go on once each list has landed.
    private func takesListKey(_ action: RemindersKeys.Action, isRepeat: Bool, ownPanelHasKeyboard: Bool, helpIsOpen: Bool,
                              closeHelp: @MainActor () -> Void, focus: @MainActor () -> RemindersKeys.Focus?, landing: Bool,
                              perform: @MainActor (RemindersKeys.Action) -> Void) -> Bool {
        // Repeats of a taken key stay taken, wherever focus went.
        let heldTaken = isRepeat && heldListKey
        if ownPanelHasKeyboard, !helpIsOpen { return heldTaken }
        if heldTaken, landing { return true }
        if helpIsOpen { closeHelp() }
        switch RemindersKeys.listKeyPlan(focus()) {
        case .pass(let reason):
            passed(reason)
            return heldTaken
        case .drop(let reason):
            note("list key taken, nothing done: \(reason)")
        case .act:
            if !helpIsOpen { perform(action) }
        }
        heldListKey = true
        return true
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

    /// The last typed due date, for u and z: one level. Set by tests too.
    static var dueDateUndo: RemindersKeys.DueDateUndo?
    /// Keys that changed something: a typed date keeps its undo only if none came while it
    /// was being written.
    private(set) static var changingKeys = 0
    /// A typed date is being written: u waits for it rather than press Reminders' Undo.
    private static var settingDueDate = false
    /// Since when Go To or g l waits for its new list (`goToList`); set by tests too.
    static var landingSince: Date?
    /// Keys that wait for a landing list: run in order once it has. Set by tests too.
    static var keysWhileLanding: [RemindersKeys.Action] = []
    /// A list is landing: until `finishLanding`, which the landing's task always runs once it
    /// has landed or after its last look (0.8 s after Go To or g l).
    static var landing: Bool { landingSince != nil }
    /// The list landing now came from ⌘J or ⌘K; set by tests too.
    static var landingByListKey = false

    /// A key on the selected reminders, typed before ⌘J's or ⌘K's list shows: the reminder
    /// still selected is in the list just left, so it does nothing.
    static func isTooSoon(_ action: RemindersKeys.Action) -> Bool {
        landing && landingByListKey && RemindersKeys.needsSelection(action)
    }

    /// ⇧B's clear, for u: one level. Set by tests too.
    static var clearUndo: RemindersKeys.ClearUndo?

    /// u or z now undoes a typed date or ⇧B's clear (within its window), or waits for a
    /// typed date being written: then it is taken on any outline (a list the change emptied).
    static var dueDateUndoWaiting: Bool {
        settingDueDate || RemindersKeys.undoesDueDate(dueDateUndo, now: .now) || RemindersKeys.clearUndoLive(clearUndo, now: .now)
    }

    /// A key OpenShelf acts on: one that changes something ends a typed due date's undo
    /// window (`endsDueDateUndo`); moving and looking keep it.
    /// Also ends ⇧B's clear for u, at once; true when a u waiting for it was dropped.
    @discardableResult
    static func keyActed(_ action: RemindersKeys.Action) -> Bool {
        guard RemindersKeys.endsDueDateUndo(action) else { return false }
        let dropped = clearUndo?.undoWaiting == true
        dueDateUndo = nil
        clearUndo = nil
        changingKeys += 1
        return dropped
    }

    static func app() -> AXUIElement? {
        guard let reminders = RemindersApp.running else { return nil }
        let app = AXUIElementCreateApplication(reminders.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.1)
        return app
    }

    /// Whether Reminders has the keyboard; nil when it can't be read.
    static func hasKeyboard(pid: pid_t) -> Bool? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.1)
        guard let focused = AXMenuNode.element(systemWide, kAXFocusedApplicationAttribute) else { return nil }
        var focusedPid: pid_t = 0
        guard AXUIElementGetPid(focused, &focusedPid) == .success else { return nil }
        return focusedPid == pid
    }

    /// The rows of `outline`, or nil with why in keys.log under `name` (a key, never a title).
    static func readRows(_ outline: AXUIElement, _ name: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(outline, kAXRowsAttribute as CFString, &value)
        guard result == .success, let rows = value as? [AXUIElement] else {
            KeysLog.note("reminders: \(name): not moved, the rows can't be read (AXError \(result.rawValue))")
            return nil
        }
        return rows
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
    /// typing in a field other than the search field, nothing more is read.
    static func readFocus() -> RemindersKeys.Focus? {
        guard let reminders = RemindersApp.running, let app = app(),
              let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return nil }
        let role = AXMenuNode.string(focused, kAXRoleAttribute)
        var focus = RemindersKeys.Focus(hasKeyboard: true, role: role, isEditable: false, isReminderList: false,
                                        windowIsStandard: true, hasSheetOrPopover: false)
        focus.subrole = AXMenuNode.string(focused, kAXSubroleAttribute)
        let isSearch = RemindersKeys.isSearchField(focus)
        if let role, MailKeys.textRoles.contains(role), !isSearch { return focus }
        let window = AXMenuNode.element(app, kAXFocusedWindowAttribute)
        // The search field: the sheet walk waits for leaveSearch, off the typing path.
        focus.setReads(keyboard: hasKeyboard(pid: reminders.processIdentifier),
                       windowSubrole: window.flatMap { AXMenuNode.string($0, kAXSubroleAttribute) },
                       sheetOrPopover: isSearch ? false : MailKeyTap.sheetOrPopover(app))
        guard role == "AXOutline" || role == "AXWindow" else { return focus }
        // The window itself (after Go To, or Command-Tab back): its reminder list's selection.
        guard role == "AXOutline" else {
            if let window, let list = reminderList(in: window, depth: 0) {
                guard let selected = selectedRows(list) else {
                    focus.windowListUnread = true
                    return focus
                }
                focus.windowListSelected = selected.count
                // Only a row selected alone can be edited. A row whose parts can't be read counts
                // as edited, so an unread look passes the key to Reminders.
                focus.windowListEditing = selected.count == 1
                    && (AXMenuNode.childElements(selected[0]).isEmpty || element(withID: quickBarDateID, in: selected[0], depth: 0) != nil)
            }
            return focus
        }
        var editable: CFTypeRef?
        AXUIElementCopyAttributeValue(focused, "AXEditable" as CFString, &editable)
        let kind = outlineKind(focused)
        focus.isEditable = (editable as? Bool) ?? false
        focus.isReminderList = kind == .reminders
        focus.isSidebar = kind == .sidebar
        focus.selectedCount = selectedRows(focused)?.count ?? 0
        return focus
    }

    /// `focus`, and with the sidebar focused its window's reminder list's selection: read
    /// only for j and k, not on every key.
    static func withSidebarList(_ focus: RemindersKeys.Focus?) -> RemindersKeys.Focus? {
        guard var focus, focus.isSidebar, let app = app(),
              let window = AXMenuNode.element(app, kAXFocusedWindowAttribute) else { return focus }
        if let list = reminderList(in: window, depth: 0) {
            if let selected = selectedRows(list) { focus.windowListSelected = selected.count } else { focus.windowListUnread = true }
        }
        return focus
    }

    /// The reminders outline, when the key rule still holds now: checked again when an
    /// action runs, since the key went first and focus may have moved meanwhile. When the
    /// window itself has the keyboard (after Command-Tab back), the outline is given it here,
    /// for every caller: a key's action, b's write, the Due Date menu and the list pickers.
    static func listIfStillAllowed() -> AXUIElement? {
        guard RemindersKeys.refusal(readFocus(), modifiers: []) == nil, let app = app(),
              let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else {
            KeysLog.note("reminders: action dropped, the reminder list no longer has the keyboard")
            return nil
        }
        guard AXMenuNode.string(focused, kAXRoleAttribute) == "AXWindow" else { return focused }
        // The window had the keyboard (`RemindersKeys.refusal`): its reminder list gets it.
        guard let list = reminderList(in: focused, depth: 0) else {
            KeysLog.note("reminders: action dropped, the window's reminder list can't be read")
            return nil
        }
        let result = AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        KeysLog.note("reminders: the window had the keyboard; the reminder list gets it: \(result == .success ? "done" : "AXError \(result.rawValue)")")
        return list
    }

    /// Whether a g list may go on: the rule the tap took it by, checked again now. An empty
    /// list has no reminder list, so none is asked for.
    static func mayGoToList() -> Bool {
        guard let refusal = RemindersKeys.refusal(readFocus(), modifiers: [], goesToList: true) else { return true }
        KeysLog.note("reminders: go to a list: dropped, \(refusal)")
        return false
    }

    /// j or k with no reminder selected (`RemindersKeys.selectsFirstReminder`, checked again
    /// now): the reminder list gets the keyboard and its first reminder, as landing on a list.
    static func selectFirstReminder(_ key: String) {
        guard RemindersKeys.selectsFirstReminder(withSidebarList(readFocus()), modifiers: [], key: Character(key)) else {
            return KeysLog.note("reminders: \(key): dropped, focus moved or a reminder is selected now")
        }
        guard let app = app(), let window = AXMenuNode.element(app, kAXFocusedWindowAttribute) else {
            return KeysLog.note("reminders: \(key): not done, Reminders' window can't be read")
        }
        guard let list = reminderList(in: window, depth: 0) else {
            KeysLog.note("reminders: \(key): nothing to select, no reminder list found (an empty list, or it can't be read)")
            return say("Nothing to select", "No reminder list found")
        }
        landOn(list, by: key)
    }

    static func perform(_ action: RemindersKeys.Action) {
        if isTooSoon(action) {
            KeysLog.note("reminders: \(action): not done, the next list is still loading")
            return say("Nothing done", "The list was still loading", image: "list.bullet")
        }
        if waitForLanding(action) { return }
        if keyActed(action) {
            KeysLog.note("reminders: clear due date: u during the watch: dropped, another key came")
            say("Undo not pressed", "Another key came before Reminders' Undo showed the clear", image: "calendar")
        }
        if action == .nextList || action == .previousList { return moveList(by: action == .nextList ? 1 : -1) }
        switch RemindersKeys.offListRoute(action, undoWaiting: dueDateUndoWaiting) {
        case .undoTypedDate: return undo()
        case .goTo(let name): goTo(name); return
        case .needsList: break
        }
        if action == .showKeys {
            MailKeyHelp.reminders.show()
            return
        }
        if RemindersKeys.goesToList(.act(action)) {
            guard mayGoToList() else { return }
            if case .goTo(let name) = action { goTo(name) } else { askSidebarList() }
            return
        }
        guard let list = listIfStillAllowed() else { return }
        if RemindersKeys.needsSelection(action) {
            guard let selected = selectedRows(list) else {
                KeysLog.note("reminders: \(action): not done, the selection can't be read")
                return say("Nothing done", "Reminders' list can't be read")
            }
            if selected.isEmpty {
                KeysLog.note("reminders: \(action): not done, nothing selected")
                return say("Nothing selected", "Select a reminder first")
            }
        }
        switch action {
        case .next: move(list, by: 1)
        case .previous: move(list, by: -1)
        case .firstReminder: selectEnd(list, last: false)
        case .lastReminder: selectEnd(list, last: true)
        case .complete: press(RemindersKeys.complete)
        case .delete: delete(list)
        case .dueDate: askDueDate(list)
        case .clearDueDate: clearDueDate()
        case .newReminder: press(RemindersKeys.newReminder)
        case .undo: undo()
        case .showKeys, .nextList, .previousList, .goTo, .goToList: break
        case .flag: pressFirst(RemindersKeys.flagToggle)
        case .urgent: pressFirst(RemindersKeys.urgentToggle)
        case .info: press(RemindersKeys.info)
        case .addTag: press(RemindersKeys.addTag)
        case .indent: press(RemindersKeys.indent)
        case .outdent: press(RemindersKeys.outdent)
        case .search: press(RemindersKeys.search)
        case .priority(let name): press(RemindersKeys.priorityMenu + [name])
        case .moveToList: askList(list)
        case .selectAll: press(RemindersKeys.selectAll)
        case .selectNone: AXUIElementSetAttributeValue(list, kAXSelectedRowsAttribute as CFString, [] as CFArray)
        }
    }

    static func move(_ list: AXUIElement, by step: Int) {
        let name = step > 0 ? "j" : "k"
        guard let rows = readRows(list, name) else { return }
        let current = selectedRows(list)?.first.flatMap { row in rows.firstIndex { CFEqual($0, row) } }
        guard let target = RemindersKeys.targetRow(current: current, step: step, count: rows.count, isReminder: { isReminderRow(rows[$0]) }) else {
            return KeysLog.note("reminders: \(name): not moved, \(RemindersKeys.noTargetReason(current: current, step: step, count: rows.count))")
        }
        let result = AXUIElementSetAttributeValue(list, kAXSelectedRowsAttribute as CFString, [rows[target]] as CFArray)
        AXUIElementPerformAction(rows[target], "AXScrollToVisible" as CFString)
        KeysLog.note("reminders: \(step > 0 ? "j" : "k"): row \(target + 1) of \(rows.count), \(result == .success ? "selected" : "AXError \(result.rawValue)")")
    }

    /// The reminder list gets the keyboard and, with nothing selected, its first reminder
    /// (g g's row). Only the selection and focus change, as j and k do.
    static func landOn(_ list: AXUIElement, by name: String = "landing") {
        let focused = AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        if focused != .success { KeysLog.note("reminders: landed on a list: it didn't take the keyboard (AXError \(focused.rawValue))") }
        let selected = selectedRows(list)?.count
        if selected == nil { KeysLog.note("reminders: landed on a list: its selection can't be read; left as it is") }
        guard RemindersKeys.selectsFirstOnLanding(selected: selected) else { return }
        selectEnd(list, last: false, name: name)
        KeysLog.note("reminders: landed on a list: first reminder \((selectedRows(list) ?? []).isEmpty ? "not selected" : "selected")")
    }

    /// The reminder list shown now in Reminders' front window, and what tells it apart.
    static func listShownNow() -> (list: AXUIElement, shown: RemindersKeys.ListShown)? {
        guard let app = app(), let window = AXMenuNode.element(app, kAXFocusedWindowAttribute),
              let list = reminderList(in: window, depth: 0), let rows = rows(list) else { return nil }
        let first = rows.first(where: isReminderRow).flatMap(titleField).flatMap { AXMenuNode.string($0, kAXValueAttribute) }
        return (list, RemindersKeys.ListShown(rows: rows.count, firstTitle: first))
    }

    /// Go To or g l: `press` switches the list; Reminders shows the new one a moment later.
    /// It is looked for at each of `landingChecks` and landed on once it differs from the
    /// list before (or at the last look), unless David has moved on (`landsNow`). An empty
    /// list has no reminder list: nothing is selected and keys.log says so.
    /// `byListKey`: ⌘J or ⌘K. Pressed while the list before still lands, its landing takes
    /// that one's place.
    static func goToList(byListKey: Bool = false, _ press: () -> Bool) {
        let chained = byListKey && landing
        let before = listShownNow()?.shown
        guard press() else { return }
        let since = Date.now
        landingSince = since
        landingByListKey = byListKey
        Task { @MainActor in
            // The keys that waited run once it has landed, or failed to: then each is
            // refused as it would be without the wait (keys.log says why).
            defer { finishLanding(since) }
            var waited: TimeInterval = 0
            for check in RemindersKeys.landingLooks(chained: chained) {
                try? await Task.sleep(for: .milliseconds(Int((check - waited) * 1000)))
                guard landingSince == since else { return }
                waited = check
                guard let (list, shown) = listShownNow() else { continue }
                let last = check == RemindersKeys.landingChecks.last
                guard RemindersKeys.landsNow(before: before, now: shown, lastLook: last, focus: readFocus()) else { continue }
                return landOn(list)
            }
            KeysLog.note("reminders: landed on a list: not landed (no reminders shown, or focus moved on)")
        }
    }

    /// Typed while a list lands, a move or a g list waits for it (true); so does any key
    /// after one that waits, to keep the order typed. Any other key goes on as usual (false).
    static func waitForLanding(_ action: RemindersKeys.Action) -> Bool {
        guard landing, RemindersKeys.waitsForLanding(.act(action)) || !keysWhileLanding.isEmpty else { return false }
        keysWhileLanding.append(action)
        KeysLog.note("reminders: landed on a list: a key waits for it")
        return true
    }

    /// The end of a landing: the keys that waited run in order, each checked first as the
    /// tap checks a key, against focus now. Once one is refused (an empty list, another app,
    /// a sheet, a title, or a key before it opened one of OpenShelf's panels: the Due Date
    /// prompt, the list picker, the key list) it and every key after it are dropped. A Go To
    /// among them starts a new landing: the keys after it wait for that.
    static func finishLanding(_ since: Date, focus: @MainActor () -> RemindersKeys.Focus? = readFocus,
                              ownPanelIsUp: @MainActor () -> Bool = { NSApp.keyWindow != nil || MailKeyHelp.reminders.isOpen },
                              run: @MainActor (RemindersKeys.Action) -> Void = perform) {
        guard landingSince == since else { return }
        landingSince = nil
        let waiting = keysWhileLanding
        keysWhileLanding = []
        guard !waiting.isEmpty else { return }
        KeysLog.note("reminders: landed on a list: \(waiting.count) waiting key(s)")
        for (index, action) in waiting.enumerated() {
            if landing {
                keysWhileLanding += waiting[index...]
                return KeysLog.note("reminders: landed on a list: \(waiting.count - index) key(s) wait for the next list")
            }
            let offList = RemindersKeys.takenOffTheList(.act(action)) && dueDateUndoWaiting
            if let refusal = ownPanelIsUp() ? "an OpenShelf panel is up" : waitingRefusal(action, focus: focus(), offList: offList) {
                return KeysLog.note("reminders: landed on a list: \(waiting.count - index) waiting key(s) dropped, \(refusal)")
            }
            run(action)
        }
    }

    /// Why a key that waited isn't run now: the rule the tap has for it.
    private static func waitingRefusal(_ action: RemindersKeys.Action, focus: RemindersKeys.Focus?, offList: Bool) -> String? {
        guard action == .nextList || action == .previousList else {
            return RemindersKeys.refusal(focus, modifiers: [], undoWaiting: offList, goesToList: RemindersKeys.goesToList(.act(action)))
        }
        switch RemindersKeys.listKeyPlan(focus) {
        case .act: return nil
        case .pass(let reason), .drop(let reason): return reason
        }
    }

    /// g g and G: the first or last reminder.
    static func selectEnd(_ list: AXUIElement, last: Bool, name: String? = nil) {
        let name = name ?? (last ? "G" : "g g")
        guard let rows = readRows(list, name) else { return }
        guard let target = RemindersKeys.targetRow(current: nil, step: last ? -1 : 1, count: rows.count, isReminder: { isReminderRow(rows[$0]) }) else {
            return KeysLog.note("reminders: \(name): not moved, \(RemindersKeys.noTargetReason(current: nil, step: last ? -1 : 1, count: rows.count))")
        }
        let result = AXUIElementSetAttributeValue(list, kAXSelectedRowsAttribute as CFString, [rows[target]] as CFArray)
        AXUIElementPerformAction(rows[target], "AXScrollToVisible" as CFString)
        if result != .success { KeysLog.note("reminders: \(name): not selected, AXError \(result.rawValue)") }
    }

    static func escape(_ plan: RemindersKeys.EscapePlan) {
        guard let app = app(), let focused = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else {
            return KeysLog.note("reminders: Esc: nothing done, focus can't be read")
        }
        switch plan {
        case .pass:
            return
        case .clearSelection:
            guard outlineKind(focused) == .reminders else { return KeysLog.note("reminders: Esc: nothing done, focus moved off the reminder list") }
            AXUIElementSetAttributeValue(focused, kAXSelectedRowsAttribute as CFString, [] as CFArray)
        case .focusList:
            guard let window = AXMenuNode.element(app, kAXFocusedWindowAttribute), let list = reminderList(in: window, depth: 0) else {
                return KeysLog.note("reminders: Esc: no reminder list to go to")
            }
            landOn(list)
        case .leaveSearch:
            leaveSearch()
        }
    }

    /// After Reminders' own Esc has cleared the search, the reminder list gets the keyboard
    /// (which list it then shows, the one before the search, is not yet seen). Checked every
    /// 25 ms for up to 500 ms: the Esc rule must still hold and the field must read empty,
    /// so a field with text (a key typed after the Esc) is never left. keys.log says what
    /// happened, never the text.
    private static func leaveSearch() {
        func note(_ text: String) { KeysLog.note("reminders: Esc in search: \(text)") }
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(25))
                guard let app = app(), let focus = readFocus(),
                      let field = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return note("focus can't be read") }
                guard RemindersKeys.escapePlan(focus, modifiers: []) == .leaveSearch, !MailKeyTap.hasSheetOrPopover(app) else {
                    return note("focus already left the field")
                }
                guard AXMenuNode.string(field, kAXValueAttribute) == "" else { continue }
                guard let window = AXMenuNode.element(app, kAXFocusedWindowAttribute), let list = reminderList(in: window, depth: 0) else {
                    return note("no reminder list to go to")
                }
                landOn(list)
                return note(readFocus()?.isReminderList == true ? "reminder list has the keyboard" : "focus didn't move")
            }
            note("the field never read empty; focus left there")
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

    /// Edit's Undo title when it is on; nil when it is off or missing.
    static func enabledUndoTitle() -> String? {
        guard let edit = menuBar()?.first(where: { $0.title == "Edit" }),
              let index = MailKeys.undoIndex(in: edit.children.map(\.title)), edit.children[index].isEnabled else { return nil }
        return edit.children[index].title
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
        guard !deleting else { return KeysLog.note("reminders: x: not done, a delete is still being checked") }
        guard let app = app(), let rowsBefore = rows(list), let selected = selectedRows(list) else {
            KeysLog.note("reminders: x: not deleted, Reminders' list can't be read")
            return say("Not deleted", "Reminders' list can't be read")
        }
        guard !selected.isEmpty else {
            KeysLog.note("reminders: x: not deleted, nothing selected")
            return say("Nothing selected", "Select a reminder first")
        }
        guard selected.allSatisfy(isReminderRow) else {
            KeysLog.note("reminders: x: not deleted, a selected row isn't a reminder")
            return say("Not deleted", "Select only reminders")
        }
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
        guard let selected = selectedRows(list) else {
            KeysLog.note("reminders: b: not opened, the selection can't be read")
            return say("Due Date not opened", "Reminders' list can't be read", image: "calendar")
        }
        guard !selected.isEmpty else {
            KeysLog.note("reminders: b: not opened, nothing selected")
            return say("Nothing selected", "Select a reminder first", image: "calendar")
        }
        // A typed date is for the one reminder selected now: its row and its title, kept in
        // memory only, to check it is still the same reminder before anything is written.
        let rowAtOpen = selected.count == 1 ? selected[0] : nil
        let titleAtOpen = rowAtOpen.flatMap(titleField).flatMap { AXMenuNode.string($0, kAXValueAttribute) }
        dueDatePrompt.show(onChoose: { date in setTypedDueDate(date, typed: dueDatePrompt.chosenText, row: rowAtOpen, title: titleAtOpen) },
                           onMenuPreset: { setDueDate($0) })
    }

    /// A typed date, written through EventKit (David's pick, 2026-12-07, via orc: "Apple's
    /// Reminders data interface ... one direct write, exact read-back, works in any list").
    /// Only the selected reminder's dueDateComponents and startDateComponents are read and
    /// written: the start always (EventKit adds one left out), set to the new due date when it
    /// has one (`RemindersKeys.startWritten`).
    /// Order: the same row and title as when the prompt opened; the row not being edited;
    /// Reminders access; the one open reminder with that title (`RemindersKeys.matchSelected`);
    /// write; read back from a fresh store; on a mismatch the old date is put back and read
    /// back too. Reminders' own Undo doesn't see this write; u does (`undo`). keys.log gets
    /// steps, never a title or a date.
    static func setTypedDueDate(_ date: Date, typed: String, row rowAtOpen: AXUIElement?, title titleAtOpen: String?) {
        RemindersApp.running?.activate()
        settingDueDate = true
        let keysAtStart = changingKeys
        Task { @MainActor in
            defer { settingDueDate = false }
            try? await Task.sleep(for: .milliseconds(250))
            let setsTime = RemindersKeys.typedTime(typed)
            let result = await writeTypedDueDate(date, setsTime: setsTime, rowAtOpen: rowAtOpen, titleAtOpen: titleAtOpen)
            // A key that changed something while it was written ends its undo window at once.
            if changingKeys != keysAtStart { dueDateUndo = nil }
            KeysLog.note("reminders: typed due date: \(RemindersKeys.logLine(result))")
            let (title, subtitle) = RemindersKeys.typedDueDateToast(result)
            say(title, subtitle, image: "calendar")
        }
    }

    private static func writeTypedDueDate(_ date: Date, setsTime: Bool, rowAtOpen: AXUIElement?, titleAtOpen: String?) async -> RemindersKeys.TypedDueDateResult {
        func step(_ text: String) { KeysLog.note("reminders: typed due date: \(text)") }
        // The same reminder as when the prompt opened, selected alone and not being edited:
        // checked now, and again after the access prompt (which can take a while).
        func stillSelected() -> RemindersKeys.TypedDueDateResult? {
            selectionRefusal(row: rowAtOpen, title: titleAtOpen).map { .notSet($0) }
        }
        if let refused = stillSelected() { return refused }
        if let refusal = await RemindersDueDate.access() { return .notSet(refusal) }
        if let refused = stillSelected() { return refused }
        guard let row = rowAtOpen, let titleAtOpen else { return .notSet("Select a reminder first") }
        let lines = rowLines(in: row)
        let shown = listShown()

        let found = await RemindersDueDate.reminders(titled: titleAtOpen)
        let names = RemindersDueDate.listNames
        step("reminders with that title: \(found.count); list shown is \(shown.map { names.contains($0) ? "a list" : "not a list" } ?? "a smart list or unread"); row lines \(lines.count)")
        let candidates = found.map(RemindersDueDate.candidate)
        let match = RemindersKeys.matchSelected(candidates, listShown: shown, listNames: names, rowLines: lines, now: .now, calendar: .current)
        let reminder = found.first
        let old = reminder?.dueDateComponents
        let wanted = RemindersKeys.newDue(date, setsTime: setsTime, old: old, calendar: .current)
        let when = RemindersKeys.describeDue(date, setsTime: setsTime, calendar: .current) + (setsTime || old?.hour == nil ? "" : " (its time kept)")
        switch match {
        case .refused(RemindersKeys.rowDiffers): return RemindersKeys.rowDiffersResult(candidates[0], wanted: wanted, when: when)
        case .refused(let reason): return .notSet(reason)
        case .found: break
        }
        guard let reminder else { return .notSet("Reminders' data has no reminder with this title") }
        if let already = RemindersKeys.alreadyHas(candidates[0], wanted: wanted, when: when) { return already }
        let oldStart = reminder.startDateComponents
        // Always written, so EventKit adds no start date of its own; read back with the due date.
        let newStart = RemindersKeys.startWritten(oldStart, newDue: wanted)
        let moves = !RemindersKeys.startMatches(newStart, oldStart)

        if let error = RemindersDueDate.save(reminder, due: wanted, start: newStart) {
            step("save: \(error)")
            return .notSet("Reminders didn't take the date (\(error))")
        }
        // Read back from Reminders' data by a new store: nil when it can't be read.
        let readBack = RemindersDueDate.freshDates(of: reminder)
        let differs = RemindersKeys.readBackDiffers(readBack, due: wanted, start: newStart)
        step("saved\(moves ? " with its start date" : ""); read back \(differs.map { "differs: \($0)" } ?? "matches")")
        if differs == nil {
            dueDateUndo = RemindersKeys.DueDateUndo(reminderID: reminder.calendarItemIdentifier, old: old, written: wanted, setAt: .now,
                                                   oldStart: oldStart, writtenStart: newStart)
            return .set(when)
        }

        // A mismatch: the old dates go back, read back the same way.
        let what = readBack == nil ? "The new date couldn't be read back" : "Reminders kept another date"
        if let error = RemindersDueDate.save(reminder, due: old, start: oldStart) {
            step("restore: \(error)")
            return .mayHaveChanged(what)
        }
        let backRead = RemindersDueDate.freshDates(of: reminder)
        let backDiffers = RemindersKeys.readBackDiffers(backRead, due: old, start: oldStart)
        let back = backDiffers == nil
        if let backDiffers { step("restore read back differs: \(backDiffers)") }
        step("restored; read back \(back ? "matches" : "differs")")
        return back ? .restored(what) : .mayHaveChanged(what)
    }

    /// Why `row` is not the one reminder selected now, with `title`, out of editing; nil
    /// when it is.
    private static func selectionRefusal(row rowAtOpen: AXUIElement?, title titleAtOpen: String?) -> String? {
        guard let list = listIfStillAllowed(), let selected = selectedRows(list) else { return "Reminders' list can't be read" }
        let row = rowAtOpen.flatMap { row in selected.count == 1 && CFEqual(selected[0], row) ? row : nil }
        let title = row.flatMap(titleField).flatMap { AXMenuNode.string($0, kAXValueAttribute) }
        let sameReminder = row != nil && titleAtOpen != nil && title == titleAtOpen
        if let refusal = RemindersKeys.typedDueDateRefusal(selected: selected.count, sameRow: sameReminder) { return refusal }
        guard let row, isReminderRow(row) else { return "Select a reminder first" }
        // A row being edited shows the QuickBar in place of its due line (looks 9 and 10).
        if element(withID: quickBarDateID, in: row, depth: 0) != nil { return "Finish editing the reminder first" }
        return nil
    }

    /// u right after a typed due date: the old date put back through EventKit, only if the
    /// reminder still has the date OpenShelf wrote; read back from a fresh store. Alarms are
    /// never touched, by the set or by this.
    private static func undoTypedDueDate(_ undo: RemindersKeys.DueDateUndo) {
        Task { @MainActor in
            let result = await restoreDueDate(undo)
            KeysLog.note("reminders: typed due date: \(RemindersKeys.logLine(result))")
            let (title, subtitle) = RemindersKeys.dueDateUndoToast(result)
            say(title, subtitle, image: "calendar")
        }
    }

    private static func restoreDueDate(_ undo: RemindersKeys.DueDateUndo) async -> RemindersKeys.DueDateUndoResult {
        if let refusal = await RemindersDueDate.access() { return .notUndone(refusal) }
        let reminder = RemindersDueDate.reminder(id: undo.reminderID)
        let now = reminder.map(RemindersDueDate.candidate)
        if let refusal = RemindersKeys.dueDateUndoRefusal(now, written: undo.written, writtenStart: undo.writtenStart) {
            return .notUndone(refusal)
        }
        guard let reminder else { return .notUndone("Reminders' data no longer has this reminder") }
        let error = RemindersDueDate.save(reminder, due: undo.old, start: undo.oldStart)
        let read = error == nil ? RemindersDueDate.freshDates(of: reminder) : nil
        return RemindersKeys.undoResult(saveError: error, readBack: read.map(\.due), old: undo.old, calendar: .current,
                                        startBack: read.map(\.start), oldStart: undo.oldStart)
    }

    /// ⇧B: Reminders' own Edit › Mark Due Date As › None, which Reminders' own Undo (u)
    /// reverses. Edit's Undo is watched every 100 ms for up to `clearCheckLimit`: the
    /// toast says "Type u to undo" once it shows the clear (`clearCheck`). A u pressed
    /// meanwhile waits and presses Undo then, never before; any u for the clear presses
    /// Undo only while it reads the clear's title (`pressClearUndo`).
    private static func clearDueDate() {
        let before = enabledUndoTitle()
        guard press(RemindersKeys.dueDateMenu + [RemindersKeys.clearDue]) else { return }
        let keys = changingKeys
        clearUndo = RemindersKeys.ClearUndo(before: before, at: .now, keys: keys)
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .milliseconds(100))
                // Ended by u, a key that changes something, or a newer ⇧B.
                guard var clear = clearUndo, clear.keys == keys else { return }
                let waited = Date.now.timeIntervalSince(clear.at)
                let after = enabledUndoTitle()
                let check = RemindersKeys.clearCheck(before: clear.before, after: after, waited: waited)
                if check == .wait { continue }
                let item = after == nil ? "off" : after == clear.before ? "on, same title" : "on, new title"
                KeysLog.note("reminders: clear due date: Undo item \(item) after \(Int(waited * 1000)) ms; hint \(check == .undoable ? "shown" : "not shown")")
                clear.shown = check == .undoable
                clearUndo = clear.shown ? clear : nil
                switch RemindersKeys.clearOutcome(check, undoRequested: clear.undoWaiting) {
                case .toast(let hint):
                    say("Due Date cleared", hint ? "Type u to undo" : nil, image: "calendar")
                case .pressUndo:
                    pressClearUndo()
                case .undoNotPressed:
                    KeysLog.note("reminders: clear due date: u during the watch: Undo not pressed")
                    say("Undo not pressed", "Reminders' Undo didn't show the clear", image: "calendar")
                }
                return
            }
        }
    }

    /// u for ⇧B's clear: Reminders' Undo, only while it reads the clear's title and the key
    /// rule still holds (on any outline, as for a typed date). One level: done either way.
    private static func pressClearUndo() {
        clearUndo = nil
        guard RemindersKeys.refusal(readFocus(), modifiers: [], undoWaiting: true) == nil else {
            KeysLog.note("reminders: clear due date: Undo not pressed, Reminders' list no longer has the keyboard")
            return say("Undo not pressed", "Reminders' list no longer has the keyboard", image: "calendar")
        }
        if let refusal = RemindersKeys.clearUndoRefusal(undoTitle: enabledUndoTitle()) {
            KeysLog.note("reminders: clear due date: Undo not pressed, \(refusal)")
            return say("Undo not pressed", refusal, image: "calendar")
        }
        press(["Edit", RemindersKeys.clearUndoTitle])
    }

    /// The selected sidebar row's list name (TTRMAccountsLists cells); nil for a smart
    /// list (Today, Scheduled, All, Flagged, a custom smart list) or when unread.
    private static func listShown() -> String? {
        guard let (sidebar, _) = sidebarRows(), let selected = selectedRows(sidebar), selected.count == 1 else { return nil }
        return sidebarName(selected[0])
    }

    /// The QuickBar's Date field: present only while the row is being edited.
    private static let quickBarDateID = "RemindersList.QuickBar.ID.Date"

    /// The row's lines under its title: the static texts of its TTRMRemindersListCellView
    /// (look 10: the due line, e.g. "Today"), shown only out of editing; none for a
    /// reminder with no date. Notes may be among them.
    static func rowLines(in row: AXUIElement) -> [String] {
        guard let cell = element(withID: "TTRMRemindersListCellView", in: row, depth: 0) else { return [] }
        return AXMenuNode.childElements(cell).filter { AXMenuNode.string($0, kAXRoleAttribute) == kAXStaticTextRole }
            .compactMap { AXMenuNode.string($0, kAXValueAttribute) }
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
            guard let app = app(), let list = listIfStillAllowed() else { return }
            guard let selected = selectedRows(list) else {
                KeysLog.note("reminders: due date choice: not set, the selection can't be read")
                return say("Due Date not set", "Reminders' list can't be read", image: "calendar")
            }
            guard !selected.isEmpty else {
                KeysLog.note("reminders: due date choice: not set, nothing selected")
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
            guard mayGoToList() else { return say("Didn't go to the list", "Reminders' window no longer has the keyboard", image: "list.bullet") }
            guard let (sidebar, rows) = sidebarRows(),
                  let row = rows.first(where: { sidebarName($0) == name }) else {
                return say("Didn't go to the list", "It's no longer in the sidebar", image: "list.bullet")
            }
            goToList {
                let result = AXUIElementSetAttributeValue(sidebar, kAXSelectedRowsAttribute as CFString, [row] as CFArray)
                AXUIElementPerformAction(row, "AXScrollToVisible" as CFString)
                KeysLog.note("reminders: g l: sidebar row \(result == .success ? "selected" : "AXError \(result.rawValue)")")
                return result == .success
            }
        }
    }

    /// ⌘J and ⌘K: the next or previous list's row is selected in the sidebar, as g l does, and
    /// its first reminder. A press while the list before still lands goes on from that one.
    /// Never on a guess: with the sidebar or its selection unread nothing moves.
    static func moveList(by step: Int) {
        let name = step > 0 ? "⌘J" : "⌘K"
        func notMoved(_ reason: String, _ toast: String) {
            KeysLog.note("reminders: \(name): not moved, \(reason)")
            say("Can't change lists", toast, image: "list.bullet")
        }
        guard RemindersKeys.listKeyPlan(readFocus()) == .act else {
            return KeysLog.note("reminders: \(name): dropped, focus moved")
        }
        guard let (sidebar, rows) = sidebarRows() else {
            return notMoved("no sidebar found (hidden, or it can't be read)", "Reminders' sidebar is hidden or can't be read")
        }
        let selected = selectedRows(sidebar)
        let current = selected?.first.flatMap { row in rows.firstIndex { CFEqual($0, row) } }
        let target: Int
        switch RemindersKeys.listMove(selected: selected?.count, current: current, step: step, count: rows.count,
                                      isList: { cellIdentifier(rows[$0]) == RemindersKeys.listCell }) {
        case .go(let row): target = row
        case .onlyList: return KeysLog.note("reminders: \(name): not moved, it is the only list")
        case .refused(let reason, let toast): return notMoved(reason, toast)
        }
        goToList(byListKey: true) {
            let result = AXUIElementSetAttributeValue(sidebar, kAXSelectedRowsAttribute as CFString, [rows[target]] as CFArray)
            // Read back: Reminders can answer late, or answer yes and keep the row it had.
            let took = selectedRows(sidebar)?.contains { CFEqual($0, rows[target]) } == true
            guard took else {
                notMoved("sidebar row \(target + 1) of \(rows.count) not selected (AXError \(result.rawValue))", "Reminders didn't change lists")
                return false
            }
            AXUIElementPerformAction(rows[target], "AXScrollToVisible" as CFString)
            KeysLog.note("reminders: \(name): sidebar row \(target + 1) of \(rows.count), selected")
            return true
        }
    }

    /// g t, g a and the rest: View › Go To's item, then that list's first reminder.
    static func goTo(_ name: String) {
        goToList { press(RemindersKeys.goToMenu + [name]) }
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

    /// u and z: right after a typed due date, its old date back (`undoTypedDueDate`);
    /// otherwise Edit's first item that is "Undo" or starts with "Undo ", when it is on.
    static func undo() {
        let plan = RemindersKeys.undoPlan(settingDueDate: settingDueDate, clear: clearUndo, typed: dueDateUndo, now: .now)
        if case .waitForTypedDate = plan { return say("Due Date is still being set", "Type u again when it is done", image: "calendar") }
        if case .afterClear = plan {
            clearUndo?.undoWaiting = true
            return KeysLog.note("reminders: clear due date: u during the watch: waits for it")
        }
        if case .clearUndo = plan { return pressClearUndo() }
        clearUndo = nil
        dueDateUndo = nil
        if case .typedDate(let last) = plan { return undoTypedDueDate(last) }
        if case .remindersUndo(windowOver: true) = plan {
            KeysLog.note("reminders: typed due date: undo window over: time is up")
            // Reminders' own Undo only from its reminder list, as without a typed date.
            guard listIfStillAllowed() != nil else { return }
        }
        guard let bar = menuBar(), let edit = bar.first(where: { $0.title == "Edit" }) else {
            return KeysLog.note("reminders: u: not done, Reminders' Edit menu can't be read")
        }
        let titles = edit.children.map(\.title)
        guard let index = MailKeys.undoIndex(in: titles) else { return KeysLog.note("reminders: u: not done, no Undo item in Edit") }
        press(["Edit", titles[index]])
    }
}
