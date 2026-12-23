import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Unsubscribe and block in one step (MAIL-PLAN slice G), through Mail's own right-click
/// menu on the selected message ("Unsubscribe", "Block Sender": Mail 16's
/// `MessageViewerContextMenu.loctable`). Mail does the unsubscribing, so OpenShelf opens no
/// link and reads no header. It asks first, every time.
@MainActor
enum MailUnsubscribe {
    static let shortcut = KeyCombo(keyCode: UInt32(kVK_ANSI_U), modifiers: [.control, .option], keyName: "U")
    static let unsubscribeTitle = "Unsubscribe"
    static let blockTitle = "Block Sender"

    /// What the step will do with the items Mail's menu offers.
    enum Plan: Equatable {
        case unsubscribeAndBlock
        /// Mail offers no Unsubscribe for this message (no list header): block only.
        case blockOnly
        /// Neither item: nothing to do.
        case nothing
    }

    static func plan(offered items: [MenuNode]) -> Plan {
        let unsubscribe = MailMenu.findAnywhere(unsubscribeTitle, in: items)?.isEnabled == true
        let block = MailMenu.findAnywhere(blockTitle, in: items)?.isEnabled == true
        switch (unsubscribe, block) {
        case (true, true): return .unsubscribeAndBlock
        case (false, true): return .blockOnly
        default: return .nothing
        }
    }

    /// Whether the message confirmed is still the one selected: exactly one, the same Message-ID.
    static func stillSame(asked: [MailSend.Selected], now: [MailSend.Selected]) -> Bool {
        asked.count == 1 && now == asked
    }

    /// The confirm question for `plan` and the sender's address.
    static func question(for plan: Plan, sender: String) -> String? {
        switch plan {
        case .unsubscribeAndBlock: "Unsubscribe from \(sender) and block it?"
        case .blockOnly: "Mail offers no unsubscribe for this message. Block \(sender)?"
        case .nothing: nil
        }
    }

    /// The one selected message's sender, its right-click menu, a confirm, then Mail's items.
    static func run(scripting: MailScripting = AppleScriptMail()) {
        Task { @MainActor in await runChecked(scripting: scripting) }
    }

    /// Mail answers on the scripts' queue; every step checks Mail again after its answer.
    private static func runChecked(scripting: MailScripting) async {
        guard let mail = MailMenu.running, let row = selectedRow(pid: mail.processIdentifier) else {
            tell("Nothing done", "Select one message in Mail's list first")
            return
        }
        let sender = await scripting.selectedSenders().first ?? "this sender"
        // The message asked about; after the question it must still be the one selected.
        let asked = await scripting.selectedMessages()
        // The row is read again after Mail's answers, which took time.
        guard selectedRow(pid: mail.processIdentifier).map({ CFEqual($0, row) }) == true, let items = openMenu(on: row) else {
            tell("Nothing done", "Mail's message menu didn't open")
            return
        }
        let plan = plan(offered: items)
        cancelMenu(on: row)
        guard let question = question(for: plan, sender: sender) else {
            tell("Nothing done", "Mail offers neither Unsubscribe nor Block Sender here")
            return
        }
        let alert = NSAlert()
        alert.messageText = question
        alert.addButton(withTitle: plan == .blockOnly ? "Block" : "Unsubscribe and Block")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard stillSame(asked: asked, now: await scripting.selectedMessages()) else {
            tell("Nothing done", "A different message is selected now")
            return
        }
        mail.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            for title in plan == .unsubscribeAndBlock ? [unsubscribeTitle, blockTitle] : [blockTitle] {
                guard stillSame(asked: asked, now: await scripting.selectedMessages()) else {
                    tell("Stopped", "A different message is selected now")
                    return
                }
                guard let row = selectedRow(pid: mail.processIdentifier), let items = openMenu(on: row),
                      let item = MailMenu.findAnywhere(title, in: items), item.isEnabled, item.press() else {
                    if let row = selectedRow(pid: mail.processIdentifier) { cancelMenu(on: row) }
                    tell("Stopped", "Mail's “\(title)” wasn't there")
                    return
                }
                // Mail may ask about the unsubscribe itself; give it time before the next item.
                try? await Task.sleep(for: .milliseconds(600))
            }
            tell(plan == .blockOnly ? "Blocked" : "Unsubscribed and blocked", sender)
        }
    }

    /// The selected row of Mail's message list, when exactly one is selected.
    static func selectedRow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        guard var list = AXMenuNode.element(app, kAXFocusedUIElementAttribute) else { return nil }
        while let role = AXMenuNode.string(list, kAXRoleAttribute), !["AXTable", "AXOutline"].contains(role) {
            guard let parent = AXMenuNode.element(list, kAXParentAttribute) else { return nil }
            list = parent
        }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(list, kAXSelectedRowsAttribute as CFString, &selected) == .success,
              let rows = selected as? [AXUIElement], rows.count == 1 else { return nil }
        return rows[0]
    }

    /// Opens the row's right-click menu and returns its items, or nil if none appears.
    private static func openMenu(on row: AXUIElement) -> [MenuNode]? {
        guard AXUIElementPerformAction(row, kAXShowMenuAction as CFString) == .success else { return nil }
        for _ in 0..<10 {
            if let menu = AXMenuNode.childElements(row).first(where: { AXMenuNode.string($0, kAXRoleAttribute) == kAXMenuRole }) {
                return AXMenuNode.childElements(menu).map(AXMenuNode.init)
            }
            usleep(50_000)
        }
        return nil
    }

    /// Closes the row's menu without choosing anything.
    private static func cancelMenu(on row: AXUIElement) {
        for menu in AXMenuNode.childElements(row) where AXMenuNode.string(menu, kAXRoleAttribute) == kAXMenuRole {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        }
    }

    private static func tell(_ title: String, _ subtitle: String) {
        ToastController.shared.show(Toast(systemImage: "hand.raised", title: title, subtitle: subtitle), for: .seconds(4))
    }
}

/// ⇧X: unsubscribe with the button Mail shows above a mailing list's message. Mail does the
/// unsubscribing; OpenShelf sends nothing and blocks nobody.
extension MailUnsubscribe {
    /// OpenShelf asks "Unsubscribe from <sender>?" first. False: Mail's button is pressed at once.
    nonisolated static let asksFirst = true
    nonisolated static let bannerHelp = "unsubscribe with Mail's button" + (asksFirst ? " (asks first)" : "")

    /// What Mail's viewer shows. Anything unread is `unread`, never a guess.
    enum Banner {
        case button(DialogNode)
        case none
        /// More than one email or button: which one is meant can't be told.
        case conversation
        case unread
        /// Mail or its viewer isn't in front any more, or a sheet is up.
        case unavailable
    }

    /// A selected message, read in one script so the sender is that message's.
    struct Picked: Equatable, Sendable {
        var id: String
        var sender: String
    }

    enum Selection: Equatable, Sendable {
        case messages([Picked])
        /// Mail's script failed: what to tell David.
        case failed(String)
    }

    enum BannerResult: Equatable {
        case pressed(sender: String)
        case cancelled
        case nothing(String)
        /// Mail answered the press with an error. It may still have acted, so no second try.
        case unsure(String)
    }

    /// An email's own page can hold an Unsubscribe button, so it is never entered; the lists
    /// and the toolbar hold none of Mail's.
    private static let notEntered: Set<String> = ["AXWebArea", "AXTable", "AXOutline", "AXToolbar"]

    /// Mail's Unsubscribe button in its viewer `window`.
    static func banner(in window: DialogNode) -> Banner {
        var buttons: [DialogNode] = [], emails = 0, stopped: Banner?
        func walk(_ node: DialogNode, depth: Int) {
            guard depth < 14, let children = node.readChildren else { return stopped = .unread }
            for child in children where stopped == nil {
                let role = child.role
                if role.isEmpty { return stopped = .unread }
                if role == "AXSheet" { return stopped = .unavailable }
                if notEntered.contains(role) { continue }
                if child.identifier == "message_view" { emails += 1 }
                if role == "AXButton" {
                    if isUnsubscribe(child) { buttons.append(child) }
                } else {
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(window, depth: 0)
        if let stopped { return stopped }
        guard let button = buttons.first else { return .none }
        return buttons.count == 1 && emails < 2 ? .button(button) : .conversation
    }

    private static func isUnsubscribe(_ button: DialogNode) -> Bool {
        button.names.contains(unsubscribeTitle) || button.children.contains { $0.staticText == unsubscribeTitle }
    }

    /// Asks about the one selected message, then presses Mail's button once. The button is
    /// found before the last look at the selection, and nothing waits between that look and
    /// the press, so a message chosen meanwhile is never the one unsubscribed. `settle`
    /// waits first: right after j the pane can still show the message before.
    static func pressBanner(asksFirst: Bool = asksFirst, selection: () async -> Selection, find: () -> Banner,
                            ask: (String) -> Bool, settle: () async -> Void) async -> BannerResult {
        if let refusal = refusal(find()) { return .nothing(refusal) }
        let asked = await selection()
        guard case .messages(let picked) = asked else { return .nothing(refusal(asked)) }
        guard picked.count == 1, !picked[0].id.isEmpty, !picked[0].sender.isEmpty else { return .nothing(refusal(asked)) }
        if asksFirst {
            // Mail can take seconds to answer: no question over another app or message.
            if let refusal = refusal(find()) { return .nothing(refusal) }
            guard ask("Unsubscribe from \(picked[0].sender)?") else { return .cancelled }
        }
        await settle()
        let now = find()
        guard case .button(let button) = now else { return .nothing(refusal(now) ?? "") }
        guard await selection() == asked else { return .nothing("A different message is selected now") }
        let press = button.pressReporting()
        return press.ok ? .pressed(sender: picked[0].sender) : .unsure(press.detail)
    }

    /// Why nothing can be pressed; nil with one button.
    static func refusal(_ banner: Banner) -> String? {
        switch banner {
        case .button: nil
        case .none: "Mail shows no Unsubscribe button here"
        case .conversation: "This is a conversation; ⇧X works on a single email"
        case .unread: "Mail's window couldn't be read; try again"
        case .unavailable: "Mail's message list isn't in front"
        }
    }

    /// Why `selection` isn't one message to ask about.
    static func refusal(_ selection: Selection) -> String {
        switch selection {
        case .failed(let problem): problem
        case .messages(let picked) where picked.isEmpty: "No message is selected"
        case .messages(let picked) where picked.count > 1: "Several emails are selected, or a conversation"
        case .messages: "Mail didn't say who sent this"
        }
    }

    static func selection(_ outcome: MailScript.Outcome) -> Selection {
        if let problem = MailScript.problem(outcome) { return .failed("\(problem.title). \(problem.subtitle)") }
        return .messages((outcome.text ?? "").split(separator: "\n").map { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return Picked(id: String(parts[0]), sender: parts.count == 2 ? String(parts[1]) : "")
        })
    }

    private static var bannerIsRunning = false

    static func runBanner() {
        guard !bannerIsRunning, let mail = MailMenu.running else { return }
        let app = AXUIElementCreateApplication(mail.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        let viewer = AXMenuNode.element(app, kAXFocusedWindowAttribute)
        func find() -> Banner {
            guard mail.isActive, let viewer, let front = AXMenuNode.element(app, kAXFocusedWindowAttribute), CFEqual(front, viewer) else { return .unavailable }
            AXUIElementSetMessagingTimeout(viewer, 1)
            let node = AXDialogNode(element: viewer)
            return MailKeys.isMainViewer(node) ? banner(in: node) : .unavailable
        }
        bannerIsRunning = true
        Task { @MainActor in
            defer { bannerIsRunning = false }
            let result = await pressBanner(selection: { selection(await MailScript.run("selected with senders", MailScripts.selectedWithSenders)) }, find: find, ask: { question in
                let alert = NSAlert()
                alert.messageText = question
                alert.addButton(withTitle: unsubscribeTitle)
                alert.addButton(withTitle: "Cancel")
                NSApp.activate()
                defer { mail.activate() }
                return alert.runModal() == .alertFirstButtonReturn
            }, settle: { try? await Task.sleep(for: .milliseconds(500)) })
            // Never the sender or the subject.
            switch result {
            case .pressed(let sender):
                KeysLog.note("⇧X: Mail's Unsubscribe pressed")
                tell("Asked Mail to unsubscribe", sender)
            case .cancelled:
                KeysLog.note("⇧X: cancelled")
            case .nothing(let reason):
                KeysLog.note("⇧X: nothing done, \(reason)")
                tell("Nothing done", reason)
            case .unsure(let detail):
                KeysLog.note("⇧X: Mail's Unsubscribe pressed, answer \(detail)")
                tell("Asked Mail to unsubscribe", "Mail hasn't confirmed the press; look at the message")
            }
        }
    }

    /// Check Mail's lines on where the button is: roles and identifiers around the emails. A
    /// name or text is written only when it is "Unsubscribe", else a name's length, since
    /// the names there can be people's; an identifier with an @ or a long one is a length too.
    static func checkLines(_ window: DialogNode) -> [String] {
        var lines: [String] = []
        func length(_ text: String) -> String { "‹\(text.count) characters›" }
        func walk(_ node: DialogNode, depth: Int) {
            let indent = String(repeating: "  ", count: depth + 1)
            guard depth < 14, let children = node.readChildren else { return lines.append(indent + "(not read)") }
            for child in children where lines.count < 300 {
                let role = child.role
                let id = child.identifier.map { ["id=" + ($0.contains("@") || $0.count > 60 ? length($0) : $0)] } ?? []
                let names = child.names.filter { !$0.isEmpty }.map { $0 == unsubscribeTitle ? "“\($0)”" : length($0) }
                let text = child.staticText == unsubscribeTitle ? ["text “\(unsubscribeTitle)”"] : []
                lines.append(indent + ([role.isEmpty ? "?" : role] + id + names + text).joined(separator: " "))
                if !role.isEmpty, !notEntered.contains(role) { walk(child, depth: depth + 1) }
            }
        }
        walk(window, depth: 0)
        if lines.count >= 300 { lines.append("  stopped at 300 lines") }
        let found = switch banner(in: window) {
        case .button: "one, ⇧X would ask"
        case let other: refusal(other) ?? ""
        }
        return ["Unsubscribe button outside the emails: \(found)"] + lines
    }
}

extension MailScripting {
    /// The selected messages' senders, through Mail's AppleScript.
    func selectedSenders() async -> [String] {
        let source = MailScripts.selectedSenders
        guard let text = await MailScript.run("selected senders", source).text else { return [] }
        return text.split(separator: "\n").map(String.init)
    }
}
