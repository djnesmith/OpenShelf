import Foundation
import Testing
@testable import OpenShelf

struct ActionsWheelTests {
    @Test func wedgesInOrderWithAShelfOpen() {
        #expect(FileAction.wheelActions(hasShelves: true) == [.newShelf, .addToShelf, .share, .copy, .move, .copyPath, .copyName, .terminal])
    }

    @Test func addToShelfOnlyWhileAShelfExists() {
        let actions = FileAction.wheelActions(hasShelves: false)
        #expect(!actions.contains(.addToShelf))
        #expect(actions == [.newShelf, .share, .copy, .move, .copyPath, .copyName, .terminal])
    }

    /// Mid-drag every action is one flick away while no shelf is open. With one
    /// open, the fork's Copy Name makes eight, so the wheel pages, as it did
    /// before this merge.
    @Test func actionsFitOnOnePage() {
        for hasShelves in [false] {
            let items = FileAction.wheelActions(hasShelves: hasShelves).map(WheelItem.action)
            #expect(items.count <= WheelPaging.slotCount)
            #expect(WheelPaging.pageCount(forItemCount: items.count) == 1)
            #expect(!WheelPaging.slots(for: items, page: 0).contains { $0.targetPage != nil })
        }
    }

    @Test func shareWedgeLooksLikeTheSystemShareButton() {
        let item = WheelItem.action(.share)
        #expect(item.title == "Share")
        #expect(item.systemImage == "square.and.arrow.up")
        #expect(item.command == .action(.share))
    }

    @Test func everyActionHasAWedge() {
        let items = FileAction.allCases.map(WheelItem.action)
        #expect(Set(items.map(\.title)).count == items.count)
        #expect(items.allSatisfy { !($0.systemImage ?? "").isEmpty })
    }

    @Test func cancellingAServiceSaysNothing() {
        let cancelled = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        #expect(SharePicker.failureToast(for: cancelled, serviceTitle: "Mail") == nil)
    }

    @Test func aFailedServiceSaysWhich() {
        let failed = NSError(domain: "com.apple.share", code: 1, userInfo: [NSLocalizedDescriptionKey: "The files are too large."])
        let toast = SharePicker.failureToast(for: failed, serviceTitle: "Messages")
        #expect(toast?.title == "Couldn’t share with Messages")
        #expect(toast?.subtitle == "The files are too large.")
    }
}
