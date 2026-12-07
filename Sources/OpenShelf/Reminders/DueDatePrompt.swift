import AppKit

/// The Due Date prompt for the Reminders `b` key: Reminders' own Mark Due Date As choices
/// as buttons, 1 to 4 (or ⌘1 to ⌘4) to pick, Esc to close. Typed times and a repeat need
/// Reminders' Info popover and aren't here yet.
@MainActor
final class DueDatePrompt: NSObject, NSWindowDelegate {
    static let shared = DueDatePrompt()

    private var panel: NSPanel?
    private var onChoose: ((String) -> Void)?

    func show(onChoose: @escaping (String) -> Void) {
        let panel = prepare(onChoose: onChoose)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Builds the prompt and sets what a choice does, without putting it on screen (tests
    /// use this alone).
    @discardableResult
    func prepare(onChoose: @escaping (String) -> Void) -> NSPanel {
        self.onChoose = onChoose
        return panel ?? makePanel()
    }

    func close() {
        onChoose = nil
        panel?.orderOut(nil)
    }

    var promptPanel: NSPanel? { panel }

    /// Picks the preset at `index` (0-based); out of range does nothing.
    func choose(_ index: Int) {
        guard RemindersKeys.duePresets.indices.contains(index) else { return }
        let onChoose = onChoose
        close()
        onChoose?(RemindersKeys.duePresets[index])
    }

    func makePanel() -> NSPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 180), styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Due Date"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.onKey = { [weak self] key in
            if key == RemindersKeys.escape { self?.close() } else if let digit = Int(String(key)) { self?.choose(digit - 1) }
        }
        var rows: [NSView] = []
        for (index, title) in RemindersKeys.duePresets.enumerated() {
            let button = NSButton(title: "\(index + 1)  \(title)", target: self, action: #selector(button(_:)))
            button.tag = index
            button.bezelStyle = .recessed
            button.alignment = .left
            rows.append(button)
        }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        panel.contentView = stack
        self.panel = panel
        return panel
    }

    @objc private func button(_ sender: NSButton) { choose(sender.tag) }

    func windowWillClose(_ notification: Notification) { onChoose = nil }

    /// A click back into Reminders closes the prompt: a choice made later could land on
    /// another selection.
    func windowDidResignKey(_ notification: Notification) { close() }

    /// Takes the keyboard without making OpenShelf the active app;
    /// digits, ⌘ digits and Esc.
    private final class KeyPanel: NSPanel {
        var onKey: (Character) -> Void = { _ in }
        override var canBecomeKey: Bool { true }
        override func keyDown(with event: NSEvent) {
            guard let key = event.charactersIgnoringModifiers?.first else { return super.keyDown(with: event) }
            onKey(key)
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, let key = event.charactersIgnoringModifiers?.first, key.isNumber {
                onKey(key)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        override func cancelOperation(_ sender: Any?) { onKey(RemindersKeys.escape) }
    }
}
