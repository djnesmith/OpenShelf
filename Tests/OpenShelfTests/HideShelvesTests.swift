import AppKit
import Foundation
import Testing
@testable import OpenShelf

/// Hide Shelves / Show Shelves, on real shelf windows, saving to a temporary
/// file rather than the user's shelves.
///
/// From David NeSmith's 45756ef; the docked, background-arrival and
/// selection cases were added when it was ported.
@MainActor
struct HideShelvesTests {
    let store = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-shelves-\(UUID().uuidString).json")

    init() {
        _ = NSApplication.shared
    }

    func files(_ count: Int) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-hide-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (1...count).map { number in
            let url = folder.appendingPathComponent("File \(number).txt")
            try "x".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    func controller(for shelf: Shelf) -> ShelfWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ShelfWindowController }.first { $0.shelf === shelf }
    }

    /// A point just inside the right edge of the main display, where a new
    /// shelf docks.
    func nearRightEdge() throws -> NSPoint {
        let visible = try #require(NSScreen.main?.visibleFrame)
        return NSPoint(x: visible.maxX - 20, y: visible.midY)
    }

    /// Runs `body` with hiding at the screen edge switched on, as by default.
    func withEdgeHiding(_ body: () async throws -> Void) async rethrows {
        let preferences = Preferences.shared
        let was = preferences.hidesDockedShelves
        if !was { preferences.hidesDockedShelves = true }
        defer { if !was { preferences.hidesDockedShelves = false } }
        try await body()
    }

    @Test func restoredShelvesKeepTheirSavedView() throws {
        let urls = try files(2)
        let snapshot = ShelfSnapshot(
            items: urls.map { ShelfSnapshot.Item(path: $0.path, bookmark: nil) },
            frame: CGRect(x: 100, y: 100, width: 140, height: 160), dockedEdge: nil, isExpanded: false, viewMode: .grid
        )
        try ShelfStore.save([snapshot], to: store)
        let manager = ShelfManager(storeURL: store)
        manager.restoreSavedShelves()
        defer { manager.closeAll() }
        #expect(manager.openShelves.map(\.isExpanded) == [false])
    }

    @Test func hidingKeepsEveryShelfAndShowingBringsThemBack() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let first = manager.newShelf(with: try files(2), near: NSPoint(x: 300, y: 300))
        let second = manager.newShelf(with: try files(3), near: NSPoint(x: 700, y: 300))
        let controllers = manager.openShelves.compactMap { controller(for: $0) }
        #expect(controllers.count == 2 && controllers.allSatisfy(\.isPanelVisible))
        let frames = controllers.map(\.frameShown)

        manager.toggleHidden()
        #expect(manager.areHidden)
        #expect(controllers.allSatisfy { !$0.isPanelVisible && $0.isUserHidden })
        // Still open, with their files.
        #expect(manager.openShelves.count == 2 && first.items.count == 2 && second.items.count == 3)
        manager.saveNow()
        #expect(ShelfStore.load(from: store).count == 2)

        manager.toggleHidden()
        #expect(!manager.areHidden)
        #expect(controllers.allSatisfy { $0.isPanelVisible && !$0.isUserHidden })
        #expect(controllers.map(\.frameShown) == frames)
    }

    @Test func aNewShelfOrDropWhileHiddenShowsThemAll() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        manager.newShelf(with: try files(1), near: NSPoint(x: 300, y: 300))
        manager.hideAll()
        manager.addToRecentShelf(try files(1))
        #expect(!manager.areHidden)
        manager.hideAll()
        manager.newShelf(with: try files(1), near: NSPoint(x: 600, y: 300))
        #expect(!manager.areHidden && manager.openShelves.count == 2)
        let shown = manager.openShelves.compactMap { controller(for: $0) }
        #expect(shown.count == 2 && shown.allSatisfy(\.isPanelVisible))
    }

    @Test func choosingAShelfFromTheMenuShowsThemAll() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let first = manager.newShelf(with: try files(1), near: NSPoint(x: 300, y: 300))
        let second = manager.newShelf(with: try files(1), near: NSPoint(x: 600, y: 300))
        manager.hideAll()
        manager.show(first)
        #expect(!manager.areHidden)
        let shown = [first, second].compactMap { controller(for: $0) }
        #expect(shown.count == 2 && shown.allSatisfy(\.isPanelVisible))
    }

    @Test func closingEverythingWhileHiddenEndsHiding() throws {
        let manager = ShelfManager(storeURL: store)
        manager.newShelf(with: try files(1), near: NSPoint(x: 300, y: 300))
        manager.hideAll()
        manager.closeAll()
        #expect(!manager.areHidden && !manager.hasShelves)
        // With nothing open there's nothing to hide.
        manager.hideAll()
        #expect(!manager.areHidden)
    }

    // MARK: Docked shelves

    @Test func aDockedShelfComesBackDocked() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let shelf = manager.newShelf(with: try files(2), near: try nearRightEdge())
        let controller = try #require(controller(for: shelf))
        #expect(shelf.dockedEdge == .right)
        let frame = controller.frameShown

        manager.hideAll()
        #expect(!controller.isPanelVisible && !controller.isEdgeTabVisible)
        manager.unhideAll()
        #expect(controller.isPanelVisible && !controller.isTucked)
        #expect(shelf.dockedEdge == .right && controller.frameShown == frame)
    }

    @Test func aShelfTuckedAtTheEdgeHidesItsTabAndComesBackAsItsTab() async throws {
        try await withEdgeHiding {
            let manager = ShelfManager(storeURL: store)
            defer { manager.closeAll() }
            let shelf = manager.newShelf(with: try files(2), near: try nearRightEdge())
            let controller = try #require(controller(for: shelf))
            let shown = controller.frameShown
            controller.tuckBehindEdge()
            #expect(controller.isTucked && controller.isEdgeTabVisible && !controller.isPanelVisible)

            manager.hideAll()
            #expect(!controller.isEdgeTabVisible && !controller.isPanelVisible)
            #expect(controller.isTucked)

            // Saved where it shows, docked, while hidden.
            manager.saveNow()
            let saved = try #require(ShelfStore.load(from: store).first)
            #expect(saved.dockedEdge == .right && saved.frame == shown && saved.items.count == 2)

            manager.unhideAll()
            #expect(controller.isTucked && controller.isEdgeTabVisible && !controller.isPanelVisible)
            #expect(controller.frameShown == shown)
        }
    }

    @Test func filesAddedToAHiddenTuckedShelfDontBringBackItsTab() async throws {
        try await withEdgeHiding {
            let manager = ShelfManager(storeURL: store)
            defer { manager.closeAll() }
            let shelf = manager.newShelf(with: try files(1), near: try nearRightEdge())
            let controller = try #require(controller(for: shelf))
            controller.tuckBehindEdge()
            manager.hideAll()

            // A conversion's results going back on the shelf it came from.
            manager.addConversionResults(try files(2), sourceShelfID: shelf.id, isEnabled: true)
            #expect(shelf.items.count == 3)
            // Let the shelf react to the new layout.
            try await Task.sleep(for: .milliseconds(100))
            #expect(!controller.isEdgeTabVisible && !controller.isPanelVisible && manager.areHidden)

            manager.unhideAll()
            #expect(controller.isEdgeTabVisible && controller.isTucked)
        }
    }

    // MARK: Background arrivals and the wheel shortcut

    /// Upstream's watched folders: every arrival shows hidden shelves, not
    /// only the first, and so does the first arrival for a folder with no
    /// shelf open (FORK-FEATURES #38).
    @Test func everyWatchedFolderArrivalWhileHiddenShowsThemAll() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let downloads = UUID(), screenshots = UUID()
        let existing = manager.addArrivals(try files(1), fromWatchedFolder: downloads)
        manager.hideAll()
        manager.addArrivals(try files(1), fromWatchedFolder: downloads)
        #expect(!manager.areHidden && manager.openShelves.count == 1 && existing.items.count == 2)

        manager.hideAll()
        let added = manager.addArrivals(try files(1), fromWatchedFolder: screenshots)
        #expect(!manager.areHidden && manager.openShelves.count == 2)
        let controllers = [existing, added].compactMap { controller(for: $0) }
        #expect(controllers.count == 2 && controllers.allSatisfy { $0.isPanelVisible && !$0.isUserHidden })
    }

    @Test func theWheelShortcutIgnoresHiddenShelves() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let shelf = manager.newShelf(with: try files(2), near: NSPoint(x: 300, y: 300))
        shelf.selectAll()
        #expect(manager.recentShelfSelection.count == 2)

        manager.hideAll()
        #expect(manager.recentShelfSelection.isEmpty && manager.keyShelf == nil && manager.keyShelfSelection == nil)
        manager.unhideAll()
        #expect(manager.recentShelfSelection.count == 2)
    }

    // MARK: The wheel shortcut on shelf items

    @Test func aMoveFromTheWheelMovesTheShelfItemsToo() throws {
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        let urls = try files(3)
        let shelf = manager.newShelf(with: urls, near: NSPoint(x: 300, y: 300))
        shelf.selection = Set(shelf.items.prefix(2).map(\.id))
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-moved-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        let result = FileActions.transfer(Array(urls.prefix(2)), into: target, operation: .move) { _, _, _ in
            FileActions.ConflictDecision(choice: .skip)
        }
        manager.relocate(result.moves)
        // Same order, the moved two now in the target folder, still selected and present.
        #expect(shelf.items.map(\.url.lastPathComponent) == ["File 1.txt", "File 2.txt", "File 3.txt"])
        #expect(shelf.items.prefix(2).allSatisfy { $0.url.deletingLastPathComponent().standardizedFileURL == target.standardizedFileURL && $0.exists })
        #expect(shelf.selectedItems.map(\.url.lastPathComponent) == ["File 1.txt", "File 2.txt"])
        #expect(shelf.items[2].url == urls[2].standardizedFileURL)
    }
}
