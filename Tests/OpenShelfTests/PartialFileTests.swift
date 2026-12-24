@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import OpenShelf

/// iCloud Drive marks dot-named files hidden, and the mark outlives the
/// rename, so partial files stay out of the folder the result goes in.
struct PartialFileTests {
    @Test func partialFilesWaitInTheTemporaryFolder() {
        let destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Song.mp3")
        let partial = MediaTools.partialURL(for: destination)
        #expect(partial.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.path)
        // ffmpeg picks the format from the extension.
        #expect(partial.pathExtension == "mp3")
    }

    /// /dev is a file system of its own on every Mac.
    @Test func partialFilesStayOnTheResultsDisk() {
        let folder = URL(fileURLWithPath: "/dev", isDirectory: true)
        #expect(MediaTools.partialFolder(for: folder).path == folder.path)
        #expect(MediaTools.partialURL(for: folder.appendingPathComponent("Song.mp3")).deletingLastPathComponent().path == folder.path)
    }

    @Test func nothingShowsUpBesideTheResultUntilItIsDone() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await PartialFile.write(folder.appendingPathComponent("Notes.txt")) { partial in
            try Data("done".utf8).write(to: partial)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Notes.txt"])
    }

    @Test func aLinkedFolderCountsAsTheDiskItLeadsTo() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = folder.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/dev"))
        #expect(MediaTools.partialFolder(for: link).path == link.path)
    }

    @Test func aFailedWriteLeavesNoPartialFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "\(UUID().uuidString).txt"
        await #expect(throws: CancellationError.self) {
            try await PartialFile.write(folder.appendingPathComponent(name)) { partial in
                try Data("half".utf8).write(to: partial)
                throw CancellationError()
            }
        }
        for place in [folder, FileManager.default.temporaryDirectory] {
            #expect(try !FileManager.default.contentsOfDirectory(atPath: place.path).contains { $0.hasSuffix(name) })
        }
    }

    @Test func anUnwritableFolderIsReportedBeforeStarting() async throws {
        let folder = try makeFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        // Empty, so starting on either would fail with an error of its own.
        let song = folder.appendingPathComponent("Song.m4a")
        let archive = folder.appendingPathComponent("Album.zip")
        try Data().write(to: song)
        try Data().write(to: archive)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let locked = SaveError.noPermission(folder: folder.lastPathComponent)
        await #expect(throws: locked) {
            try await MediaConversion.convert(song, to: .mp3, tools: ExternalTools(ffmpeg: nil, cwebp: nil)) { _ in }
        }
        await #expect(throws: locked) { try await ArchiveConversion.extract(archive) }
        let session = try #require(AVAssetExportSession(asset: AVMutableComposition(), presetName: AVAssetExportPresetPassthrough))
        await #expect(throws: locked) {
            try await MediaTools.export(session, to: folder.appendingPathComponent("Song Trimmed.m4a"), fileType: .m4a) { _ in }
        }
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-partial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
