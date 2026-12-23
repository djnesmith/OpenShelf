import Foundation
import Testing
@testable import OpenShelf

/// Unsubscribe and block chooses from what Mail's own menu offers, and always asks first.
@MainActor
struct MailUnsubscribeTests {
    typealias Item = MailMenuTests.FakeItem

    @Test func plansFromMailsMenu() {
        #expect(MailUnsubscribe.plan(offered: [Item("Reply"), Item("Unsubscribe"), Item("Block Sender")]) == .unsubscribeAndBlock)
        #expect(MailUnsubscribe.plan(offered: [Item("Reply"), Item("Block Sender")]) == .blockOnly)
        #expect(MailUnsubscribe.plan(offered: [Item("Unsubscribe", enabled: false), Item("Block Sender")]) == .blockOnly)
        #expect(MailUnsubscribe.plan(offered: [Item("Unsubscribe")]) == .nothing)
        #expect(MailUnsubscribe.plan(offered: [Item("Reply"), Item("Block Sender", enabled: false)]) == .nothing)
        #expect(MailUnsubscribe.plan(offered: []) == .nothing)
    }

    @Test func asksWithTheSender() {
        #expect(MailUnsubscribe.question(for: .unsubscribeAndBlock, sender: "news@shop.example") == "Unsubscribe from news@shop.example and block it?")
        #expect(MailUnsubscribe.question(for: .blockOnly, sender: "a@b.example")?.hasPrefix("Mail offers no unsubscribe") == true)
        #expect(MailUnsubscribe.question(for: .nothing, sender: "a@b.example") == nil)
        #expect(MailUnsubscribe.shortcut.displayString == "⌃⌥U")
    }

    /// After the question, only the same one message may be unsubscribed and blocked.
    @Test func actsOnlyOnTheMessageConfirmed() {
        let a = MailSend.Selected(id: "<a@x>", subject: "News"), b = MailSend.Selected(id: "<b@x>", subject: "Other")
        #expect(MailUnsubscribe.stillSame(asked: [a], now: [a]))
        #expect(!MailUnsubscribe.stillSame(asked: [a], now: [b]))
        #expect(!MailUnsubscribe.stillSame(asked: [a], now: []))
        #expect(!MailUnsubscribe.stillSame(asked: [a, b], now: [a, b]))
        #expect(!MailUnsubscribe.stillSame(asked: [], now: []))
    }

    // MARK: ⇧X, Mail's own button

    typealias Node = MailKeysTests.Node

    final class Button: DialogNode {
        let role = "AXButton", date: Date? = nil, names: [String], children: [DialogNode]
        var title: String? { names.first }
        let works: Bool
        var presses = 0
        init(_ names: [String] = ["Unsubscribe"], works: Bool = true, _ children: [DialogNode] = []) {
            self.names = names
            self.works = works
            self.children = children
        }
        func setDate(_ date: Date) -> Bool { false }
        func press() -> Bool { pressReporting().ok }
        func pressReporting() -> (ok: Bool, detail: String) {
            presses += 1
            return (works, works ? "ok" : "AXError -25204")
        }
    }

    /// The viewer with `extra` above the email, whose own HTML has an Unsubscribe button too.
    static func viewer(_ extra: [DialogNode]) -> Node {
        Node("AXWindow", id: "Mail.messageViewer.window.1", [
            Node("AXToolbar", [Button()]),
            Node("AXSplitGroup", id: "Main Window", [
                Node("AXScrollArea", [Node("AXOutline", [Button()])]),
                Node("AXSplitGroup", id: "Main Window Preview Pane Vertical", [
                    Node("AXScrollArea", [Node("AXTable", [Button()])]),
                    Node("AXScrollArea", id: "_MAIL_MESSAGE_CONTENT", [
                        Node("AXGroup", id: "message_view", extra + [Node("AXWebArea", [Node("AXGroup", [Button()])])]),
                    ]),
                ]),
            ]),
        ])
    }

    /// A node a slow Mail didn't answer for: no role, or no children.
    final class Slow: DialogNode {
        let role: String, title: String? = nil, date: Date? = nil, children: [DialogNode]
        let readChildren: [DialogNode]?
        init(role: String, children: [DialogNode], read: Bool) {
            self.role = role
            self.children = children
            readChildren = read ? children : nil
        }
        func setDate(_ date: Date) -> Bool { false }
        func press() -> Bool { false }
    }

    /// The button found, or why not.
    static func look(_ window: DialogNode) -> String {
        switch MailUnsubscribe.banner(in: window) {
        case .button: "button"
        case .none: "none"
        case .conversation: "conversation"
        case .unread: "unread"
        case .unavailable: "unavailable"
        }
    }

    @Test func findsMailsButtonNeverTheEmailsOwn() {
        let button = Button()
        #expect(Self.look(Self.viewer([])) == "none")
        guard case .button(let found) = MailUnsubscribe.banner(in: Self.viewer([Node("AXGroup", [button, Button(["Ignore"])])])) else {
            Issue.record("no button")
            return
        }
        #expect(found as? Button === button)
        // Named by its description (its title empty), or by the text inside it.
        #expect(Self.look(Self.viewer([Button(["", "Unsubscribe"])])) == "button")
        #expect(Self.look(Self.viewer([Button([], [Node("AXStaticText", text: "Unsubscribe")])])) == "button")
        for other in ["Ignore", "Unsubscribe from all", "unsubscribe", ""] {
            #expect(Self.look(Self.viewer([Button([other])])) == "none", "\(other)")
        }
        // A conversation: two buttons, or one with another email beside it.
        #expect(Self.look(Self.viewer([button, Button()])) == "conversation")
        #expect(Self.look(Self.viewer([button, Node("AXGroup", id: "message_view")])) == "conversation")
        #expect(Self.look(Self.viewer([button, Node("AXSheet", [Button()])])) == "unavailable")
    }

    /// Mail too slow to answer is never taken for an email without a button of its own, or
    /// for a single button.
    @Test func anythingUnreadPressesNothing() {
        #expect(Self.look(Self.viewer([Slow(role: "", children: [Button()], read: true)])) == "unread")
        #expect(Self.look(Self.viewer([Button(), Slow(role: "", children: [], read: true)])) == "unread")
        #expect(Self.look(Self.viewer([Button(), Slow(role: "AXGroup", children: [Button()], read: false)])) == "unread")
        #expect(Self.look(Slow(role: "AXWindow", children: [], read: false)) == "unread")
    }

    /// Check Mail writes where the button is, and no name but "Unsubscribe".
    @Test func checkMailWritesNoNames() {
        let text = MailUnsubscribe.checkLines(Self.viewer([
            Node("AXGroup", id: "banner", [Button()]), Button(["Ann Smith"]), Node("AXStaticText", text: "Ann Smith"),
            Node("AXGroup", id: "ann@x.example"), Slow(role: "AXGroup", children: [], read: false),
        ])).joined(separator: "\n")
        #expect(text.contains("AXGroup id=banner\n") && text.contains("AXButton “Unsubscribe”") && text.contains("AXButton ‹9 characters›"))
        #expect(text.contains("id=‹13 characters›") && text.contains("(not read)"))
        #expect(!text.contains("Ann") && !text.contains("ann@"))
        #expect(MailUnsubscribe.checkLines(Self.viewer([Button()]))[0] == "Unsubscribe button outside the emails: one, ⇧X would ask")
        let long = MailUnsubscribe.checkLines(Self.viewer((0..<400).map { _ in Node("AXGroup") }))
        #expect(long.last == "  stopped at 300 lines")
    }

    static let news = MailUnsubscribe.Picked(id: "<a@x>", sender: "news@shop.example")
    static let other = MailUnsubscribe.Picked(id: "<b@x>", sender: "b@y.example")

    @Test func pressesOnceAfterTheQuestion() async {
        let button = Button()
        var selected = MailUnsubscribe.Selection.messages([Self.news])
        var questions: [String] = [], settled = 0
        func run(asksFirst: Bool = true, _ answer: Bool) async -> MailUnsubscribe.BannerResult {
            await MailUnsubscribe.pressBanner(asksFirst: asksFirst, selection: { selected }, find: { .button(button) },
                                              ask: { questions.append($0); return answer }, settle: { settled += 1 })
        }
        #expect(await run(false) == .cancelled)
        #expect(button.presses == 0)
        #expect(await run(true) == .pressed(sender: "news@shop.example"))
        #expect(button.presses == 1 && settled == 1)
        #expect(questions == ["Unsubscribe from news@shop.example?", "Unsubscribe from news@shop.example?"])
        // With the question off it still waits for the pane before the press.
        #expect(await run(asksFirst: false, false) == .pressed(sender: "news@shop.example"))
        #expect(button.presses == 2 && settled == 2 && questions.count == 2)
        // None or several selected, no sender or id, or a script that failed: no question.
        for (now, reason) in [(MailUnsubscribe.Selection.messages([]), "No message is selected"),
                              (.messages([Self.news, Self.other]), "Several emails are selected, or a conversation"),
                              (.messages([.init(id: "<a@x>", sender: "")]), "Mail didn't say who sent this"),
                              (.messages([.init(id: "", sender: "a@b.example")]), "Mail didn't say who sent this"),
                              (.failed("Mail's script failed"), "Mail's script failed")] {
            selected = now
            #expect(await run(true) == .nothing(reason))
        }
        #expect(button.presses == 2 && questions.count == 2)
    }

    @Test func readsTheSelectionWithItsSenders() {
        #expect(MailUnsubscribe.selection(.init(text: "<a@x>\tnews@shop.example\n")) == .messages([Self.news]))
        #expect(MailUnsubscribe.selection(.init(text: "<a@x>\tnews@shop.example\n<b@x>\tb@y.example\n")) == .messages([Self.news, Self.other]))
        #expect(MailUnsubscribe.selection(.init(text: "")) == .messages([]))
        #expect(MailUnsubscribe.selection(.init(text: "<a@x>\t\n")) == .messages([.init(id: "<a@x>", sender: "")]))
        guard case .failed(let problem) = MailUnsubscribe.selection(.init(error: -1743)) else {
            Issue.record("a failed script passed")
            return
        }
        #expect(problem.contains("Allow OpenShelf to control Mail"))
    }

    /// Every step in order, with what each look finds and each script answers.
    @Test func pressesNothingWhenMailChangedMeanwhile() async {
        var steps: [String] = []
        func run(_ looks: [MailUnsubscribe.Banner], _ selections: [[MailUnsubscribe.Picked]] = [[Self.news], [Self.news]]) async -> MailUnsubscribe.BannerResult {
            steps = []
            return await MailUnsubscribe.pressBanner(
                asksFirst: true,
                selection: { defer { steps.append("select") }; return .messages(selections[steps.filter { $0 == "select" }.count]) },
                find: { defer { steps.append("find") }; return looks[steps.filter { $0 == "find" }.count] },
                ask: { _ in steps.append("ask"); return true }, settle: { steps.append("settle") })
        }
        let button = Button(), found = MailUnsubscribe.Banner.button(button)
        for banner in [MailUnsubscribe.Banner.none, .conversation, .unread, .unavailable] {
            let reason = MailUnsubscribe.BannerResult.nothing(MailUnsubscribe.refusal(banner) ?? "?")
            #expect(await run([banner]) == reason)
            #expect(steps == ["find"])
            // Before the question: Mail left while its script ran.
            #expect(await run([found, banner]) == reason)
            #expect(steps == ["find", "select", "find"])
            #expect(await run([found, found, banner]) == reason)
        }
        #expect(await run([found, found, found], [[Self.news], [Self.other]]) == .nothing("A different message is selected now"))
        #expect(await run([found, found, found], [[Self.news], [Self.news, Self.other]]) == .nothing("A different message is selected now"))
        #expect(button.presses == 0)
        // The pane settles first, and the look at the selection is the last thing before the press.
        #expect(await run([found, found, found]) == .pressed(sender: "news@shop.example"))
        #expect(steps == ["find", "select", "find", "ask", "settle", "find", "select"])
        #expect(button.presses == 1)
        // An error from Mail is never tried again.
        let failing = Button(works: false), broken = MailUnsubscribe.Banner.button(failing)
        #expect(await run([broken, broken, broken]) == .unsure("AXError -25204"))
        #expect(failing.presses == 1)
    }
}
