import Foundation

/// One-click media edits that only ffmpeg does, so the Tools wheel offers
/// them only when ffmpeg is installed. Each writes a new file beside the
/// source through a hidden partial file, like the other media tools, and
/// keeps the file's format (see `KeepFormat`).
extension MediaTools {
    // MARK: Reverse

    /// Plays the whole file backwards: picture and sound.
    static func reverse(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard probed.video != nil || !probed.audio.isEmpty else { throw MediaToolError.noTracks(url) }
        try ReverseLimit.check(probed)
        let sound = soundPlan(url, probed: probed, ffmpeg: ffmpeg)
        let destination = OutputNaming.destination(for: url, suffix: "Reversed", pathExtension: sound.container)
        try SaveError.checkWritable(destination)
        try await FFmpegJob.export(ffmpeg, ["-i", url.path] + FFmpegEdits.reverse(probed, container: sound.container, audio: sound.encode), to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    // MARK: Strip metadata

    /// A copy without its tags (title, location, dates, camera), chapters,
    /// cover art or timed-metadata tracks. Picture and sound are copied as
    /// they are, so nothing is re-encoded and the format is kept; subtitles
    /// are left out.
    static func stripMetadata(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard probed.video != nil || !probed.audio.isEmpty else { throw MediaToolError.noTracks(url) }
        let destination = OutputNaming.destination(for: url, suffix: MetadataSuffix.removed, pathExtension: url.pathExtension.lowercased())
        try SaveError.checkWritable(destination)
        try await FFmpegJob.export(ffmpeg, ["-i", url.path] + FFmpegEdits.stripMetadata(probed), to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    // MARK: Volume

    /// Every sound track made `decibels` louder (or quieter, below 0), with a
    /// limiter so a boost can't clip.
    static func changeVolume(
        _ url: URL,
        by decibels: Int,
        tools: ExternalTools = .current,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let suffix = decibels > 0 ? "Louder" : "Quieter"
        return try await filterSound(url, suffix: suffix, tools: tools, progress: progress) { _ in FFmpegEdits.volumeFilter(decibels) }
    }

    // MARK: Loudness

    /// Every sound track brought to -16 LUFS (EBU R128), the level podcasts
    /// and streaming use.
    static func normalizeLoudness(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await filterSound(url, suffix: "Normalized", tools: tools, progress: progress, filter: FFmpegEdits.loudnessFilter)
    }

    // MARK: Mono

    /// The first sound track of an audio file mixed down to one channel, in
    /// the file's own format.
    static func mono(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard let track = probed.audio.first else { throw MediaToolError.noAudio(url) }
        let encoders = FFmpegEncoders.available(in: ffmpeg)
        // Planned as the one channel it becomes, so a lossy copy gets a mono bitrate.
        var mixed = track
        mixed.channels = 1
        var plan = KeepFormat.audio(for: url, track: mixed, encoders: encoders)
        if plan.extra.contains("-ac") {
            // ffmpeg's own Vorbis encoder writes stereo only, so that sound becomes M4A.
            plan = KeepFormat.audio(for: url.deletingPathExtension().appendingPathExtension("m4a"), track: mixed, encoders: encoders)
        }
        let destination = OutputNaming.destination(for: url, suffix: "Mono", pathExtension: plan.pathExtension)
        try SaveError.checkWritable(destination)
        let arguments: [String] = ["-i", url.path, "-map", "0:a:0"] + plan.arguments(index: 0) + ["-ac", "1"]
        try await FFmpegJob.export(ffmpeg, attempts: [arguments + FFmpegEdits.keepCover, arguments], to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    // MARK: Frame rate

    static let frameRates: [Int] = [24, 25, 30, 50, 60]

    /// The picture re-timed to `fps` frames a second (frames dropped or
    /// repeated, the length unchanged); sound is copied.
    static func changeFrameRate(
        _ url: URL,
        to fps: Int,
        tools: ExternalTools = .current,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard let video = probed.video else { throw MediaToolError.noVideo(url) }
        let destination = OutputNaming.destination(for: url, suffix: "\(fps)fps", pathExtension: KeepFormat.container(for: url))
        try SaveError.checkWritable(destination)
        let arguments: [String] = ["-i", url.path, "-map", "0:V:0", "-map", "0:a?", "-vf", "fps=\(fps)"]
            + FFmpegEdits.videoEncoding(for: video, container: KeepFormat.container(for: url)) + FFmpegEdits.audioCopyOrAAC(probed.audio, container: KeepFormat.container(for: url))
        try await FFmpegJob.export(ffmpeg, arguments, to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    /// Every sound track of `url` through the ffmpeg audio filter `filter`
    /// gives for it, re-encoded in the file's own format (see `soundPlan`).
    /// A video's picture is copied as it is; an audio file keeps its cover
    /// art where its format holds one.
    static func filterSound(
        _ url: URL,
        suffix: String,
        tools: ExternalTools,
        progress: @escaping @Sendable (Double) -> Void,
        filter: @escaping (ProbedMedia.Audio) -> String
    ) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard !probed.audio.isEmpty else { throw MediaToolError.noAudio(url) }
        let sound = soundPlan(url, probed: probed, ffmpeg: ffmpeg)
        let destination = OutputNaming.destination(for: url, suffix: suffix, pathExtension: sound.container)
        try SaveError.checkWritable(destination)
        let arguments: [String] = ["-i", url.path] + FFmpegEdits.filterSound(probed, filter: filter, audio: sound.encode)
        // WAV, Ogg and the like hold no cover, so a failed first try goes without.
        let attempts: [[String]] = probed.video == nil ? [arguments + FFmpegEdits.keepCover, arguments] : [arguments]
        try await FFmpegJob.export(ffmpeg, attempts: attempts, to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    static func requireFFmpeg(_ tools: ExternalTools) throws -> URL {
        guard let ffmpeg = tools.ffmpeg else { throw MissingToolError(name: "ffmpeg") }
        return ffmpeg
    }
}

/// ffmpeg's reverse filters hold every decoded frame and sample in memory
/// before writing the first one, so long or large clips are refused up front
/// instead of exhausting the Mac's memory.
enum ReverseLimit {
    /// Decoded data a reverse may hold: 2 GB.
    static let maximumBytes: Double = 2_000_000_000

    /// Bytes ffmpeg holds to reverse `probed`: raw 4:2:0 frames (1.5 bytes a
    /// pixel), or 10-bit (3 bytes) for HDR, plus 32-bit float samples.
    static func estimatedBytes(_ probed: ProbedMedia) -> Double {
        var perSecond: Double = 0
        if let video = probed.video {
            let bytesPerPixel: Double = video.isHDR ? 3 : 1.5
            perSecond += Double(video.width * video.height) * bytesPerPixel * (video.framesPerSecond ?? 30)
        }
        for track in probed.audio {
            perSecond += (track.sampleRate ?? 48_000) * Double(track.channels) * 4
        }
        return perSecond * probed.duration
    }

    /// Throws, saying how long a clip of this kind may be, when `probed` is too big.
    static func check(_ probed: ProbedMedia) throws {
        let bytes = estimatedBytes(probed)
        guard bytes > maximumBytes else { return }
        let longest = probed.duration * maximumBytes / bytes
        throw MediaToolError.failed("Too long to reverse here. Trim it to under \(MediaTime.format(longest.rounded(.down))) first.")
    }
}

extension FFmpegEdits {
    /// Picture and every sound track reversed; video re-encoded, sound as AAC.
    static func reverse(_ probed: ProbedMedia, container: String = "mp4", audio: (Int, ProbedMedia.Audio) -> [String] = { aac($1, index: $0) }) -> [String] {
        var graph: [String] = []
        var arguments: [String] = []
        if let video = probed.video {
            graph.append("[0:V:0]reverse[v]")
            arguments += ["-map", "[v]"] + videoEncoding(for: video, container: container)
        }
        for (index, track) in probed.audio.enumerated() {
            graph.append("[0:a:\(index)]areverse[a\(index)]")
            arguments += ["-map", "[a\(index)]"] + audio(index, track)
        }
        return ["-filter_complex", graph.joined(separator: ";")] + arguments
    }

    // MARK: Sound filters

    /// Every sound track through `filter`, each written with `audio`; a
    /// picture is copied.
    static func filterSound(
        _ probed: ProbedMedia,
        filter: (ProbedMedia.Audio) -> String,
        audio: (Int, ProbedMedia.Audio) -> [String]
    ) -> [String] {
        var graph: [String] = []
        var arguments: [String] = []
        if let video = probed.video {
            arguments += ["-map", "0:V"] + videoCopy(for: video)
        }
        for (index, track) in probed.audio.enumerated() {
            graph.append("[0:a:\(index)]\(filter(track))[a\(index)]")
            arguments += ["-map", "[a\(index)]"] + audio(index, track)
        }
        return ["-filter_complex", graph.joined(separator: ";")] + arguments
    }

    /// An audio file's cover art (its only picture stream), copied.
    static let keepCover: [String] = ["-map", "0:v?", "-c:v", "copy"]

    /// The range the Volume tool offers, in dB.
    static let volumeRange: ClosedRange<Int> = -20...20

    /// The gain changed by `decibels`, then through `alimiter` holding peaks
    /// at -1 dBFS (0.891), without its automatic levelling, so loud parts
    /// flatten instead of clipping.
    static func volumeFilter(_ decibels: Int) -> String {
        "volume=\(decibels)dB,alimiter=limit=0.891:level=false"
    }

    /// Target loudness for `normalizeLoudness`, in LUFS.
    static let loudnessTarget = -16

    /// ffmpeg's one-pass `loudnorm`, resampled back to the track's own rate
    /// (loudnorm works at 192 kHz).
    static func loudnessFilter(_ track: ProbedMedia.Audio) -> String {
        let rate = Int((track.sampleRate ?? 48_000).rounded())
        return "loudnorm=I=\(loudnessTarget):TP=-1.5:LRA=11,aresample=\(rate)"
    }

    /// Every picture and sound stream copied, with no global, stream or
    /// chapter metadata and no encoder tag. Cover art (an attached picture)
    /// and data tracks aren't picture streams, so they're left out.
    static func stripMetadata(_ probed: ProbedMedia) -> [String] {
        let picture: [String] = probed.video.map(videoCopy(for:)) ?? []
        return ["-map", "0:V?", "-map", "0:a?"] + picture + [
            "-c:a", "copy",
            "-map_metadata", "-1", "-map_chapters", "-1",
            "-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact",
        ]
    }
}
