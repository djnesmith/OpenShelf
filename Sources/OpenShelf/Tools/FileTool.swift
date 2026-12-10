import Foundation

/// An entry on the Tools wheel. Which tools appear depends on the dragged files.
enum FileTool: CaseIterable, Hashable {
    // Images. `WheelOrdering` sets their order on the wheel.
    case compress
    case metadata
    case edit
    case annotate
    case addBackground
    case crop
    case resize
    case removeBackground
    case redact
    /// Fill marked areas and remove all metadata, with a report (ROADMAP E6).
    case cleanImage
    case readQR
    case ocr
    /// GIFs only: how many times they play.
    case gifLoop
    // PDFs (and images, for Combine).
    case combinePDF
    case organizePages
    case splitPDF
    case pdfImages
    case compressPDF
    case pdfMetadata
    case makeFillable
    case checkSafety
    // Video and audio.
    case trim
    case speed
    case cropVideo
    case compressVideo
    case mute
    case mergeMedia
    case splitMedia
    case rotateVideo
    case stillFrame
    case fitSize
    /// A copy of a video or audio file without its metadata (ffmpeg).
    case mediaMetadata
    /// Louder or quieter (ffmpeg).
    case volume
    /// An audio file mixed down to one channel (ffmpeg).
    case mono
    /// Edit an audio file's tags and cover art (ffmpeg; ROADMAP F5).
    case audioTags
    case reverse
    /// Even out loudness to -16 LUFS (ffmpeg).
    case normalize
    case grayscale
    case transcribe
    case compressAudio
    case bpm
    case frameRate
    case icon
    case export
    case sqliteTables
    // Source code.
    case prettyPrint

    var title: String {
        switch self {
        case .compress: "Compress"
        case .metadata: "Metadata"
        case .edit: "Edit"
        case .annotate: "Annotate"
        case .addBackground: "Add BG"
        case .crop: "Crop"
        case .resize: "Resize"
        case .removeBackground: "Remove BG"
        case .redact: "Redact"
        case .cleanImage: "Clean"
        case .readQR: "Read QR"
        case .gifLoop: "Loop"
        case .combinePDF: "Combine"
        case .organizePages: "Pages"
        case .splitPDF: "Split"
        case .pdfImages: "Images"
        case .compressPDF: "Compress"
        case .pdfMetadata: "Metadata"
        case .makeFillable: "Make Fillable"
        case .checkSafety: "Check Safety"
        case .trim: "Trim"
        case .speed: "Speed"
        case .cropVideo: "Crop"
        case .compressVideo: "Compress"
        case .mute: "Mute"
        case .mergeMedia: "Merge"
        case .splitMedia: "Split"
        case .rotateVideo: "Rotate"
        case .stillFrame: "Still"
        case .fitSize: "Fit Size"
        case .mediaMetadata: "Metadata"
        case .volume: "Volume"
        case .mono: "Mono"
        case .audioTags: "Tags"
        case .reverse: "Reverse"
        case .normalize: "Loudness"
        case .grayscale: "Grayscale"
        case .ocr: "OCR"
        case .transcribe: "Transcribe"
        case .compressAudio: "Compress"
        case .bpm: "BPM"
        case .frameRate: "Frame Rate"
        case .icon: "Icon"
        case .export: "Export"
        case .sqliteTables: "Tables"
        case .prettyPrint: "Pretty Print"
        }
    }

    var systemImage: String {
        switch self {
        case .compress, .compressPDF, .compressVideo, .compressAudio: "arrow.down.right.and.arrow.up.left"
        case .metadata, .pdfMetadata, .mediaMetadata: "tag"
        case .edit: "slider.horizontal.3"
        case .annotate: "pencil.tip.crop.circle"
        case .addBackground: "photo.on.rectangle"
        case .crop, .cropVideo: "crop"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .removeBackground: "person.crop.rectangle"
        case .redact: "eye.slash"
        case .cleanImage: "wand.and.stars"
        case .readQR: "qrcode.viewfinder"
        case .gifLoop: "repeat"
        case .combinePDF: "doc.on.doc"
        case .organizePages: "square.grid.2x2"
        case .splitPDF: "scissors"
        case .pdfImages: "photo.on.rectangle.angled"
        case .makeFillable: "rectangle.and.pencil.and.ellipsis"
        case .checkSafety: "checkmark.shield"
        case .trim: "timeline.selection"
        case .speed: "gauge.with.dots.needle.67percent"
        case .mute: "speaker.slash"
        case .mergeMedia: "arrow.triangle.merge"
        case .splitMedia: "scissors"
        case .rotateVideo: "rotate.right"
        case .stillFrame: "photo"
        case .fitSize: "externaldrive.badge.checkmark"
        case .volume: "speaker.wave.3"
        case .mono: "speaker.wave.1"
        case .audioTags: "music.note.list"
        case .reverse: "backward"
        case .normalize: "waveform"
        case .grayscale: "circle.lefthalf.filled"
        case .ocr: "text.viewfinder"
        case .frameRate: "film.stack"
        case .icon: "app.dashed"
        case .export: "square.and.arrow.up.on.square"
        case .sqliteTables: "tablecells"
        case .prettyPrint: "text.alignleft"
        case .transcribe: "captions.bubble"
        case .bpm: "metronome"
        }
    }

    /// Containers Apple's media framework can edit. Others (MKV, WebM, AVI, WMV,
    /// FLV, MKA, WMA, …) only convert, through ffmpeg; AVI is listed by
    /// AVFoundation but its common codecs don't open, so it's left out too.
    static let editableMediaExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp", "m4a", "mp3", "wav", "aif", "aiff", "caf", "aac", "flac", "ogg", "opus",
    ]

    /// Whether the media tools can edit `url`: what Apple's media framework
    /// edits, and with ffmpeg also MKV, WebM and AVI (see `KeepFormat`).
    static func isEditable(_ url: URL, tools: ExternalTools = .current) -> Bool {
        editableMediaExtensions.contains(url.resolvingSymlinksInPath().pathExtension.lowercased())
            || (tools.ffmpeg != nil && KeepFormat.isFFmpegContainer(url))
    }

    /// Whether every file is audio or video the media tools can't open.
    static func needsConversionForTools(_ urls: [URL], tools: ExternalTools = .current) -> Bool {
        !urls.isEmpty && urls.allSatisfy { url in
            let kind = FileKind(url: url)
            return (kind == .video || kind == .audio) && !isEditable(url, tools: tools)
        }
    }

    /// What to tell someone who opened the Tools wheel on such files, mid-drag.
    /// Short enough for the toast's single-line title and subtitle. Converting
    /// MKV, WebM, WMA and friends takes ffmpeg; without it, say that instead.
    /// - Parameter convertKeys: The Convert wheel's trigger, e.g. "⇧".
    static func convertFirstToast(for urls: [URL], convertKeys: String, tools: ExternalTools) -> Toast {
        let unreadable = urls.filter { !MediaFormats.isAVFoundationReadable($0) }
        if tools.ffmpeg == nil, !unreadable.isEmpty {
            return MissingToolAdvice.toast(for: unreadable, needing: .extra(.ffmpeg), tools: tools)
        }
        let kinds = Set(urls.map { FileKind(url: $0) })
        var format = "MP4 or M4A"
        if kinds == [.video] {
            format = "MP4"
        } else if kinds == [.audio] {
            format = "M4A"
        }
        return Toast(
            systemImage: "arrow.triangle.2.circlepath",
            title: "Convert to \(format) first",
            subtitle: "Tap \(convertKeys) while dragging to convert"
        )
    }

    /// Tools that apply to every file in `urls`; `WheelOrdering` orders long lists for the wheel.
    /// - Parameter tools: What's installed. The ffmpeg tools need ffmpeg;
    ///   BPM, Check Safety and Make Fillable need aubio, qpdf and commonforms.
    static func available(for urls: [URL], tools: ExternalTools = .current) -> [FileTool] {
        guard !urls.isEmpty else { return [] }
        let kinds = Set(urls.map { FileKind(url: $0) })
        let combine: [FileTool] = urls.count > 1 && kinds.isSubset(of: [.image, .pdf]) ? [.combinePDF] : []

        if kinds == [.image] {
            let gifs: [FileTool] = GIFLoop.areGIFs(urls) ? [.gifLoop] : []
            return [.compress, .metadata, .edit, .annotate, .addBackground, .crop, .resize, .removeBackground, .redact, .cleanImage, .readQR, .ocr, .icon] + combine + gifs
        }
        if urls.allSatisfy({ PrettyPrint.formatter(for: $0, tools: tools) != nil }) {
            return [.prettyPrint]
        }
        if urls.count == 1, kinds == [.data], DatabaseConversion.isSQLite(urls[0]) {
            return [.sqliteTables]
        }
        if kinds == [.pdf] {
            // PDF Images and Make Fillable are offered for one file, so several PDFs'
            // tools still fit one page; the other page tools take several.
            let images: [FileTool] = urls.count == 1 ? [.pdfImages] : []
            let fillable: [FileTool] = urls.count == 1 && tools.commonforms != nil ? [.makeFillable] : []
            let safety: [FileTool] = tools.qpdf != nil ? [.checkSafety] : []
            return combine + [.organizePages, .splitPDF] + images + [.compressPDF, .pdfMetadata, .ocr] + fillable + safety
        }
        if kinds.isSubset(of: [.video, .audio]), !urls.allSatisfy({ isEditable($0, tools: tools) }) {
            return []
        }
        let merge: [FileTool] = urls.count > 1 ? [.mergeMedia] : []
        // Tools only ffmpeg does.
        let hasFFmpeg = tools.ffmpeg != nil
        if kinds == [.video] {
            return merge + [.trim, .speed, .cropVideo, .rotateVideo, .splitMedia, .compressVideo, .mute, .stillFrame, .grayscale, .transcribe]
                + (hasFFmpeg ? [.reverse, .mediaMetadata, .normalize, .volume, .fitSize, .frameRate, .export] : [])
        }
        if kinds == [.audio] {
            let bpm: [FileTool] = tools.aubio != nil && urls.allSatisfy(BPM.reads) ? [.bpm] : []
            return merge + [.trim, .speed, .splitMedia, .compressAudio, .export, .transcribe] + (hasFFmpeg ? [.reverse, .audioTags, .mediaMetadata, .mono, .normalize, .volume, .fitSize] : []) + bpm
        }
        return kinds.isSubset(of: [.image, .pdf]) ? combine + [.ocr] : combine
    }
}
