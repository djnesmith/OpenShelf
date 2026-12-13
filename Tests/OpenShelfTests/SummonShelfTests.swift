import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import OpenShelf

/// The summon-shelf keys: read once per drag poll, true once per press.
@MainActor
struct SummonKeyTests {
    let combo = KeyCombo.defaultSummonShelf

    /// One poll: whether it fires.
    func press(_ key: inout SummonKey, combo: KeyCombo?, keyDown: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        key.update(combo: combo, keyDown: keyDown, modifiers: modifiers)
    }

    @Test func firesOncePerPress() {
        var key = SummonKey()
        #expect(!press(&key, combo: combo, keyDown: false, modifiers: [.option, .command]))
        #expect(press(&key, combo: combo, keyDown: true, modifiers: [.option, .command]))
        // Held across polls: nothing more.
        #expect(!press(&key, combo: combo, keyDown: true, modifiers: [.option, .command]))
        #expect(!press(&key, combo: combo, keyDown: false, modifiers: [.option, .command]))
        // Pressed again.
        #expect(press(&key, combo: combo, keyDown: true, modifiers: [.option, .command]))
    }

    @Test func needsExactlyTheModifiers() {
        var key = SummonKey()
        #expect(!press(&key, combo: combo, keyDown: true, modifiers: [.option]))
        #expect(!press(&key, combo: combo, keyDown: true, modifiers: [.option, .command, .shift]))
        #expect(!press(&key, combo: combo, keyDown: true, modifiers: []))
        // Caps Lock and Fn don't count.
        #expect(press(&key, combo: combo, keyDown: true, modifiers: [.option, .command, .capsLock, .function]))
    }

    @Test func offNeverFires() {
        var key = SummonKey()
        #expect(!press(&key, combo: nil, keyDown: true, modifiers: [.option, .command]))
    }

    /// The default is ⌥⌘G, not ⌥⌘S (Safari's History › Return to Search Results). No default
    /// wheel trigger is ⌥, ⌘ or ⌥⌘, which a wheel would open on while the keys are held.
    @Test func defaultIsOptionCommandG() {
        #expect(combo == KeyCombo(keyCode: UInt32(kVK_ANSI_G), modifiers: [.option, .command], keyName: "G"))
        #expect(combo.displayString == "⌥⌘G")
        for kind in WheelKind.allCases {
            let trigger = Preferences.defaultTrigger(for: kind).intersection(TriggerKey.relevantFlags)
            #expect(trigger.isEmpty || !combo.modifiers.isSuperset(of: trigger))
        }
        #expect(SummonKey.conflict(combo, openWheel: .defaultOpenWheel) == nil)
    }

    /// OpenShelf's other shortcuts can't be the summon keys.
    @Test func refusesOpenShelfsOwnShortcuts() {
        #expect(SummonKey.conflict(.defaultOpenWheel, openWheel: .defaultOpenWheel) == "OpenShelf uses that for the wheel shortcut.")
        let custom = KeyCombo(keyCode: UInt32(kVK_ANSI_O), modifiers: [.option, .command], keyName: "O")
        #expect(SummonKey.conflict(custom, openWheel: custom) == "OpenShelf uses that for the wheel shortcut.")
        #expect(SummonKey.conflict(.defaultOpenWheel, openWheel: nil) == nil)
        #expect(SummonKey.conflict(SnippetWheel.shortcut, openWheel: nil) == "OpenShelf uses that for the Snippets wheel.")
        #expect(SummonKey.conflict(MailHelpers.moveShortcut, openWheel: nil) == "OpenShelf uses that for Mail's Move.")
        #expect(SummonKey.conflict(MailSend.sendAndArchiveShortcut, openWheel: nil) == "OpenShelf uses that for Mail's Send and Archive.")
        // Same keys under another name still count.
        let renamed = KeyCombo(keyCode: UInt32(kVK_ANSI_I), modifiers: [.control, .option], keyName: "i")
        #expect(SummonKey.conflict(renamed, openWheel: nil) == "OpenShelf uses that for the Snippets wheel.")
    }

    @Test func settingPersists() throws {
        let suite = "OpenShelfTests.summon.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(Preferences(defaults: defaults).summonShelfShortcut == .defaultSummonShelf)
        Preferences(defaults: defaults).summonShelfShortcut = nil
        #expect(Preferences(defaults: defaults).summonShelfShortcut == nil)
        let other = KeyCombo(keyCode: UInt32(kVK_ANSI_X), modifiers: [.option, .command], keyName: "X")
        Preferences(defaults: defaults).summonShelfShortcut = other
        #expect(Preferences(defaults: defaults).summonShelfShortcut == other)
        // Something unreadable means the summon default, not the wheel's.
        #expect(Preferences.decode("garbage", default: .defaultSummonShelf) == .defaultSummonShelf)
        // The wheel shortcut is its own setting.
        #expect(Preferences(defaults: defaults).openWheelShortcut == .defaultOpenWheel)
    }
}

/// The shelf that comes to the pointer, on real shelf windows saving to a temporary file.
@MainActor
struct SummonShelfTests {
    let store = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-summon-\(UUID().uuidString).json")

    init() {
        _ = NSApplication.shared
    }

    func file() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-summon-\(UUID().uuidString).txt")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func frame(of shelf: Shelf) -> CGRect? {
        NSApp.windows.compactMap { $0.windowController as? ShelfWindowController }.first { $0.shelf === shelf }?.frameShown
    }

    func middle() throws -> NSPoint {
        let visible = try #require(NSScreen.main?.visibleFrame)
        return NSPoint(x: visible.midX, y: visible.midY)
    }

    @Test func opensAnEmptyShelfUnderThePointer() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let point = try middle()
        let shelf = manager.summonShelf(near: point)
        #expect(shelf.items.isEmpty)
        #expect(manager.openShelves.count == 1)
        #expect(try #require(frame(of: shelf)).contains(point))
    }

    /// Pressing again moves the empty shelf rather than stacking another.
    @Test func pressingAgainMovesTheEmptyShelf() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let point = try middle()
        manager.summonShelf(near: NSPoint(x: point.x - 200, y: point.y))
        let second = manager.summonShelf(near: NSPoint(x: point.x + 200, y: point.y))
        #expect(manager.openShelves.count == 1)
        #expect(manager.openShelves.first === second)
        #expect(try #require(frame(of: second)).contains(NSPoint(x: point.x + 200, y: point.y)))
    }

    /// Shelves holding files stay where they are, and stay open.
    @Test func shelvesWithFilesStay() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let point = try middle()
        let full = manager.newShelf(with: [try file()], near: NSPoint(x: point.x - 250, y: point.y))
        let before = frame(of: full)
        let summoned = manager.summonShelf(near: NSPoint(x: point.x + 250, y: point.y))
        #expect(manager.openShelves.count == 2)
        #expect(manager.openShelves.contains { $0 === full })
        #expect(frame(of: full) == before)
        #expect(manager.recentShelf === summoned)
    }

    /// With shelves hidden, summoning brings them back, like any new shelf.
    @Test func summoningWhileHiddenShowsThem() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let point = try middle()
        manager.newShelf(with: [try file()], near: point)
        manager.hideAll()
        manager.summonShelf(near: point)
        #expect(!manager.areHidden)
    }
}
