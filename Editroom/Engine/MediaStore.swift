import AVFoundation
import AppKit
import UniformTypeIdentifiers
import ImageIO
import Accelerate

/// Loaded AVFoundation objects for one imported file.
final class MediaRuntime: @unchecked Sendable {
    let asset: AVURLAsset
    /// Where the picture is read from: the file, or `BrokenStart`'s view of it for one that starts mid-stream.
    /// Kept here, as a track whose asset has been let go can't be read.
    private(set) var pictureAsset: AVAsset
    /// When a file that starts mid-stream first has a picture that can be shown.
    private var firstPicture: CMTime?
    var videoTrack: AVAssetTrack?
    var audioTrack: AVAssetTrack?
    var videoRange = CMTimeRange.zero
    var audioRange = CMTimeRange.zero
    /// The sound's sample rate (0 unknown), for playing it back without resampling.
    var audioRate = 0.0
    /// Every recording in the file that can be played, `audioTrack` first.
    var recordings: [Recording] = []
    /// Which one this is for: the file itself plays the first, and each of the others has a runtime of its own.
    private(set) var recording = 0
    var orientation = CGImagePropertyOrientation.up
    var naturalSize = CGSize.zero
    /// How the picture is encoded: standard, HDR or Log.
    var sourceColor = SourceColor.standard
    /// How a clip of this file is read: an Apple Log clip whose .cube look is made for Log keeps its Log image.
    func color(for clip: Clip) -> SourceColor { sourceColor.isLog && clip.grade?.keepsLog == true ? .standard : sourceColor }
    /// Transparent footage must keep its alpha and the video layers underneath it.
    var hasAlpha = false
    /// The file's sound played backwards, once it's been made.
    var reversedAudio: (asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)?
    /// Its sound split for Voice Isolation (the voice, everything else), once it's been made.
    var enhancedAudio: [(asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)]?
    /// Frames for playing the picture backwards.
    lazy var reverseFrames: ReverseFrames? = videoTrack.map {
        ReverseFrames(asset: pictureAsset, track: $0, naturalSize: naturalSize, tenBit: !sourceColor.isStandard,
                      readSettings: sourceColor.readSettings)
    }
    /// HDR clips' frames kept in HDR (HLG, Rec.2020), for an HDR project playing them backwards. PQ is
    /// converted to HLG as it's read, so an HDR project has one kind of HDR.
    lazy var hdrFrames: ReverseFrames? = videoTrack.flatMap { track in
        sourceColor == .hlg || sourceColor == .pq
            ? ReverseFrames(asset: pictureAsset, track: track, naturalSize: naturalSize, tenBit: true, readSettings: SourceColor.hlgReadSettings)
            : nil
    }
    var generator: FrameGrabber?
    /// Filmstrip frames of an Apple Log file as its original Log image, for a clip whose look is made for Log.
    lazy var logGenerator: FrameGrabber = makeGenerator(maximumSize: CGSize(width: 320, height: 120),
                                                        tolerance: CMTime(value: 1, timescale: 4), keepLog: true)
    /// Two independent readers let a fast swipe request the next position
    /// while a long-GOP file is still decoding the previous one.
    lazy var viewerGenerator: FrameGrabber = makeGenerator(maximumSize: CGSize(width: 1920, height: 1920), tolerance: .zero)
    lazy var secondViewerGenerator: FrameGrabber = makeGenerator(maximumSize: CGSize(width: 1920, height: 1920), tolerance: .zero)

    init(asset: AVURLAsset) {
        self.asset = asset
        pictureAsset = asset
    }

    /// Reads the picture from `view`, which shows the same frames at the same times.
    func readPicture(from view: BrokenStart.View) {
        pictureAsset = view.asset
        videoTrack = view.track
        firstPicture = view.first
    }

    /// One of several recordings in a file: a camera's own mic, a clip-on mic, a computer's sound.
    struct Recording {
        let track: AVAssetTrack
        let range: CMTimeRange
        let rate: Double
        let channels: Int
        let name: String?
    }

    /// Another of the file's recordings, as the sound of a file of its own.
    init(_ file: MediaRuntime, recording n: Int) {
        asset = file.asset
        pictureAsset = file.asset
        recording = n
        let r = file.recordings[n]
        audioTrack = r.track
        audioRange = r.range
        audioRate = r.rate
    }

    /// Names a recording's waveform, transcript and other things made from it: the file, with which recording after it.
    var soundURL: URL { recording == 0 ? asset.url : URL(string: asset.url.absoluteString + "#recording=\(recording)") ?? asset.url }

    static func soundID(_ file: UUID, recording n: Int) -> UUID {
        guard n > 0 else { return file }
        var b = file.uuid
        b.15 ^= UInt8(truncatingIfNeeded: n)
        b.0 ^= 0xA5
        return UUID(uuid: b)
    }

    /// Which recording a clip of this file plays: the first when the file has no such one.
    func recording(of c: Clip) -> Int { c.recording.flatMap { recordings.indices.contains($0) ? $0 : nil } ?? 0 }

    /// What a recording is called in menus: its name in the file, if they all have their own, or its number.
    func recordingName(_ n: Int) -> String {
        let names = recordings.compactMap(\.name)
        return names.count == recordings.count && Set(names).count == names.count ? names[n] : "音轨 \(n + 1)"
    }

    /// A frame grabber for this file. HDR and Log frames are converted the same way as in playback,
    /// so library tiles, filmstrips and hover previews look like the timeline.
    func makeGenerator(maximumSize: CGSize, tolerance: CMTime? = nil, keepLog: Bool = false) -> FrameGrabber {
        if !sourceColor.isStandard, let track = videoTrack {
            return ColorFrameGrabber(asset: pictureAsset, track: track, naturalSize: naturalSize, orientation: orientation,
                                     color: keepLog && sourceColor.isLog ? .standard : sourceColor, maximumSize: maximumSize)
        }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = maximumSize
        if let tolerance {
            gen.requestedTimeToleranceBefore = tolerance
            gen.requestedTimeToleranceAfter = tolerance
        }
        if let firstPicture { return LateFrameGrabber(gen, from: firstPicture) }
        return gen
    }
}

struct Waveform {
    let peaksPerSecond: Double
    /// Loudest of all channels, for drawing.
    let peaks: [Float]
    /// The first two channels on their own, for left and right meters (the same for mono).
    let left: [Float]
    let right: [Float]
    /// Average loudness (RMS) of each stretch, for drawing: shows the shape of dense music
    /// better than the very top of each peak.
    let rms: [Float]
}

struct ThumbKey: Hashable {
    let asset: UUID
    let ms: Int
    var keepLog = false
}

@MainActor
final class MediaStore: ObservableObject {
    private(set) var runtimes: [UUID: MediaRuntime] = [:]
    @Published private(set) var posters: [UUID: NSImage] = [:]
    private(set) var waveforms: [UUID: Waveform] = [:]
    private var thumbs: [ThumbKey: CGImage] = [:]
    private var pendingThumbs = Set<ThumbKey>()
    private var stills: [UUID: CGImage] = [:]
    private var waveformJobs = Set<UUID>()
    private var reversedWaveforms: [UUID: Waveform] = [:]
    private var reverseJobs: [UUID: Task<Void, Never>] = [:]
    private var enhanceJobs: [UUID: Task<Void, Never>] = [:]
    /// Files whose sound is being split for Voice Isolation, and how far along (0...1).
    @Published private(set) var enhanceProgress: [UUID: Double] = [:]
    /// Called when a file's enhanced sound is ready, so the timeline can be rebuilt with it.
    var onEnhanceReady: (() -> Void)?
    /// Timestamped frames shared by the media viewer and timeline.
    let scrubCache = ScrubCache()
    /// Called when a file's reversed sound is ready, so the timeline can be rebuilt with it.
    var onReverseReady: (() -> Void)?

    /// Called (coalesced) when thumbnails or waveforms arrive so the timeline can redraw.
    var onVisualUpdate: (() -> Void)?
    private var visualUpdateScheduled = false

    private func notifyVisual() {
        guard !visualUpdateScheduled else { return }
        visualUpdateScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated {
                self?.visualUpdateScheduled = false
                self?.onVisualUpdate?()
            }
        }
    }

    // MARK: Import

    /// Online originals that still need a playable copy. These have metadata but no runtime yet.
    private(set) var deferred = Set<UUID>()

    private func rememberOriginal(_ asset: MediaAsset) {
        guard let stamp = FileStamp(asset.path) else {
            deferred.remove(asset.id)
            stamps[asset.id] = nil
            return
        }
        stamps[asset.id] = stamp
        deferred.insert(asset.id)
    }

    /// "Local" alone also includes USB disks. Only a confirmed internal volume may
    /// trigger automatic conversion. Follow symlinks to the actual footage.
    nonisolated static func isInternalSource(_ url: URL) -> Bool {
        let volume = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey])
        return volume?.volumeIsLocal == true && volume?.volumeIsInternal == true
    }

    /// Prepare internal footage during import. Keep external originals linked until timeline use.
    /// Pass `replacing` to point an existing library item at a new file: it keeps its identity and
    /// name, so every clip made from it follows. The new file must be the same kind of media.
    func importFile(_ url: URL, replacing old: MediaAsset? = nil) async -> MediaAsset? {
        let name = old?.name ?? url.deletingPathExtension().lastPathComponent
        let id = old?.id ?? UUID()
        if let type = UTType(filenameExtension: url.pathExtension.lowercased()), type.conforms(to: .image) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
            var w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            var h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            if let o = props[kCGImagePropertyOrientation] as? UInt32, o >= 5 { swap(&w, &h) }
            guard w > 0, h > 0 else { return nil }
            if let old, old.kind != .image { return nil }
            let asset = MediaAsset(id: id, path: url.path, name: name, kind: .image, duration: 0, width: w, height: h, fps: 0, hasAudio: false)
            if old != nil { forget(id) }
            loadStill(asset)
            return asset
        }

        var probed = await Self.probe(url)
        var playablePath: String?
        if probed == nil, Self.isInternalSource(url) {
            guard let converted = await FFmpeg.makePlayable(url) else { return nil }
            probed = await Self.probe(converted)
            guard probed != nil else { return nil }
            playablePath = converted.path
        }
        guard let (rt, info) = probed else {
            guard let info = await FFmpeg.metadata(url) else { return nil }
            let kind: MediaKind = info.width > 0 ? .video : .audio
            if let old, old.kind != kind { return nil }
            let asset = MediaAsset(id: id, path: url.path, needsConversion: true, name: name, kind: kind,
                                   duration: info.duration, width: info.width, height: info.height,
                                   fps: info.fps, hasAudio: info.hasAudio)
            if old != nil { forget(id) }
            rememberOriginal(asset)
            return asset
        }
        if let old, old.kind != (rt.videoTrack != nil ? .video : .audio) { return nil }
        if old != nil { forget(id) }
        let asset = MediaAsset(id: id, path: url.path, playablePath: playablePath, name: name,
                               kind: rt.videoTrack != nil ? .video : .audio,
                               duration: info.duration, width: info.width, height: info.height,
                               fps: info.fps, hasAudio: rt.audioTrack != nil)
        adopt(rt, for: asset)
        return asset
    }

    /// Recheck the original after the asynchronous conversion so a
    /// relink or replacement during a long transcode cannot attach the wrong footage.
    func prepareForPlayback(_ asset: MediaAsset, stillCurrent: () -> Bool = { true }) async -> MediaAsset? {
        guard asset.needsConversion == true else { return asset }
        guard let stamp = stamps[asset.id],
              let url = await FFmpeg.makePlayable(URL(fileURLWithPath: asset.path)),
              let (rt, info) = await Self.probe(url),
              (rt.videoTrack != nil) == (asset.kind == .video),
              stillCurrent(), deferred.contains(asset.id), stamps[asset.id] == stamp, FileStamp(asset.path) == stamp else { return nil }
        var ready = asset
        ready.playablePath = url.path
        ready.needsConversion = nil
        ready.duration = info.duration
        ready.width = info.width
        ready.height = info.height
        ready.fps = info.fps
        ready.hasAudio = rt.audioTrack != nil
        adopt(rt, for: ready)
        notifyVisual()
        return ready
    }

    /// Files a project just opened is still loading: not drawn as missing until they turn out to be.
    private(set) var opening = Set<UUID>()

    /// A project's files about to load (marked before its first frame is drawn).
    func expect(_ assets: [MediaAsset]) {
        for a in assets where isOffline(a) { opening.insert(a.id) }
    }

    /// Whether to show a file as missing: not loaded, and not still loading.
    func looksOffline(_ asset: MediaAsset) -> Bool {
        isOffline(asset) && !opening.contains(asset.id)
    }

    /// Done loading a file, found or not: it's shown as it is.
    private func opened(_ id: UUID) {
        guard opening.remove(id) != nil else { return }
        notifyVisual()
    }

    /// Restore saved metadata first, including missing copies from older projects.
    func restore(_ assets: [MediaAsset]) async -> [UUID: MediaAsset] {
        var replacements: [UUID: MediaAsset] = [:]
        expect(assets)
        var pending: [MediaAsset] = []
        var reopen: [MediaAsset] = []
        for a in assets {
            if a.needsConversion == true {
                if runtimes[a.id] != nil { forget(a.id) }
                reopen.append(a)
            } else if runtimes[a.id] == nil {
                deferred.remove(a.id)
                if a.kind == .image { loadStill(a) } else { pending.append(a) }
            }
        }
        // Probe media concurrently (bounded to 4 in flight) so large projects open much faster without thrashing disk.
        let concurrency = 4
        await withTaskGroup(of: (MediaAsset, MediaRuntime?, Bool).self) { group in
            var next = 0
            func enqueue(_ a: MediaAsset) {
                group.addTask {
                    let hasOriginal = a.playablePath != nil && FileManager.default.fileExists(atPath: a.path)
                    guard FileManager.default.fileExists(atPath: a.url.path),
                          let (rt, _) = await Self.probe(a.url) else { return (a, nil, hasOriginal) }
                    if hasOriginal, !(await FFmpeg.soundPlays(a.url)) {
                        return (a, nil, true)
                    }
                    return (a, rt, false)
                }
            }
            while next < min(concurrency, pending.count) {
                enqueue(pending[next])
                next += 1
            }
            for await (asset, rt, stale) in group {
                if stale {
                    reopen.append(asset)
                } else {
                    if let rt { adopt(rt, for: asset) }
                    opened(asset.id)
                }
                if next < pending.count {
                    enqueue(pending[next])
                    next += 1
                }
            }
        }
        // A linked project can move between disks. Re-evaluate the original's current location,
        // including projects saved when every import was deferred.
        for saved in reopen {
            var a = saved
            a.playablePath = nil
            a.needsConversion = true
            rememberOriginal(a)
            if deferred.contains(a.id), Self.isInternalSource(a.url), let ready = await prepareForPlayback(a) {
                a = ready
            }
            if a != saved { replacements[a.id] = a }
            opened(a.id)
        }
        return replacements
    }

    func isOffline(_ asset: MediaAsset) -> Bool {
        asset.kind == .image ? stills[asset.id] == nil : runtimes[asset.id] == nil && !deferred.contains(asset.id)
    }

    private var tagURLs: [UUID: URL] = [:]

    // MARK: Files changed on disk

    /// A file as it was when it was opened: its size and when it was last changed.
    struct FileStamp: Equatable {
        let size: Int
        let date: Date
        /// The file's identity on its disk: a file replaced by another of the same name (a rotated copy, say, that
        /// kept its size and date) is a different file.
        let number: Int
        init?(_ path: String) {
            guard let a = try? FileManager.default.attributesOfItem(atPath: path),
                  let date = a[.modificationDate] as? Date else { return nil }
            size = (a[.size] as? NSNumber)?.intValue ?? 0
            self.date = date
            number = (a[.systemFileNumber] as? NSNumber)?.intValue ?? 0
        }
    }
    private var stamps: [UUID: FileStamp] = [:]

    /// Items whose file is different now from when it was opened (saved over, re-exported), with how
    /// it is now. A file that's gone is offline instead, not changed.
    func changedOnDisk(_ assets: [MediaAsset]) -> [UUID: FileStamp] {
        var changed: [UUID: FileStamp] = [:]
        for a in assets {
            guard let was = stamps[a.id], let now = FileStamp(a.path), now != was else { continue }
            changed[a.id] = now
        }
        return changed
    }

    /// Opens an item's file again, as it is on disk now: its picture, sound, length and everything made
    /// from it (thumbnails, waveform, scrub frames, what's seen and said in it) come from the new file.
    /// Returns the item as the new file describes it, keeping its identity and name.
    func reload(_ asset: MediaAsset) async -> MediaAsset? {
        let original = URL(fileURLWithPath: asset.path)
        for id in otherRecordings(asset.id) + [asset.id] {
            soundURL(id).map { Transcripts.shared.forget($0) }
            reverseJobs[id]?.cancel()
            reverseJobs[id] = nil
            enhanceJobs[id]?.cancel()
            enhanceJobs[id] = nil
            enhanceProgress[id] = nil
        }
        for url in Set([original, asset.url]) {
            SceneTagStore.shared.forget(url)
            Transcripts.shared.forget(url)
            AnalysisWarmer.shared.forget(url)
        }
        // Re-index the replacement according to its current volume.
        guard let fresh = await importFile(original, replacing: asset) else { return nil }
        notifyVisual()
        return fresh
    }

    /// What a library item shows ("pool", "beach"), once it's been seen.
    func sceneTags(_ id: UUID) -> SceneTags? { tagURLs[id].flatMap { SceneTagStore.shared.tags(for: $0) } }

    /// The file a library item's sound is read from (its converted copy, if it has one).
    func soundURL(_ id: UUID) -> URL? { runtimes[id]?.audioTrack != nil ? runtimes[id]?.soundURL : nil }

    /// Which sound a clip plays: the recording picked for it, or the first when its file (replaced, say) has no such one.
    func soundID(_ c: Clip) -> UUID? { c.soundID.flatMap { runtimes[$0] != nil ? $0 : nil } ?? c.assetID }
    func soundURL(_ c: Clip) -> URL? { soundID(c).flatMap { soundURL($0) } }
    func transcript(_ c: Clip) -> Transcript? { soundID(c).flatMap { transcript($0) } }

    /// The other recordings' ids, for a file with more than one.
    private func otherRecordings(_ id: UUID) -> [UUID] {
        (1..<max(1, runtimes[id]?.recordings.count ?? 0)).map { MediaRuntime.soundID(id, recording: $0) }
    }

    /// What's said in a library item, if it's been heard yet.
    func transcript(_ id: UUID) -> Transcript? { soundURL(id).flatMap { Transcripts.shared.transcript(for: $0) } }

    func forget(_ id: UUID) {
        deferred.remove(id)
        tagURLs[id] = nil
        for other in otherRecordings(id) { forget(other) }
        runtimes[id] = nil
        posters[id] = nil
        waveforms[id] = nil
        reversedWaveforms[id] = nil
        stills[id] = nil
        thumbs = thumbs.filter { $0.key.asset != id }
        pendingThumbs = pendingThumbs.filter { $0.asset != id }
        waveformJobs.remove(id)
        stamps[id] = nil
        scrubCache.forget(id)
    }

    private func adopt(_ rt: MediaRuntime, for asset: MediaAsset) {
        deferred.remove(asset.id)
        runtimes[asset.id] = rt
        for n in rt.recordings.indices.dropFirst() { runtimes[MediaRuntime.soundID(asset.id, recording: n)] = MediaRuntime(rt, recording: n) }
        stamps[asset.id] = FileStamp(asset.path)
        if rt.videoTrack != nil {
            // Within a quarter second of each tile's time: with no tolerance AVFoundation hands back the
            // nearest keyframe, and in a file with few of them every tile showed the same picture.
            let gen = rt.makeGenerator(maximumSize: CGSize(width: 320, height: 120), tolerance: CMTime(value: 1, timescale: 4))
            rt.generator = gen
            tagURLs[asset.id] = rt.asset.url
            if rt.sourceColor.isStandard { scrubCache.register(asset.id, url: rt.asset.url, duration: asset.duration) }
            // The background work (all of it reading the file) waits a moment, so the poster and the
            // timeline's frames, which someone is looking at, come first.
            later {
                // What it shows, for Media search and Magic: once, in the background.
                SceneTagStore.shared.make(rt.asset.url, isVideo: true, duration: asset.duration)
                // Its best moments, as Magic scores them: ready before Magic needs them.
                AnalysisWarmer.shared.warm(asset.url, kind: asset.kind, song: false)
            }
        }
        if rt.audioTrack != nil {
            makeWaveform(asset.id, rt)
            // A song (sound only, 8 seconds or more): its tempo and beats, ready for Magic.
            if rt.videoTrack == nil, asset.duration >= 8 { AnalysisWarmer.shared.warm(asset.url, kind: asset.kind, song: true) }
            // What's said in it, for Magic and Media search: made once, in the background.
            later { Transcripts.shared.make(rt.asset.url) }
        }
    }

    /// Background work on a newly opened file, a few seconds on.
    private func later(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { work() } }
    }

    struct ProbeInfo {
        var duration = 0.0, width = 0, height = 0, fps = 0.0
        var hasAudio = false
    }

    nonisolated static func probe(_ url: URL) async -> (MediaRuntime, ProbeInfo)? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let (tracks, playable) = try? await asset.load(.tracks, .isPlayable), playable else { return nil }
        let rt = MediaRuntime(asset: asset)
        var info = ProbeInfo()
        for t in tracks {
            if t.mediaType == .video, rt.videoTrack == nil {
                guard let (decodable, size, tf, rate, range) = try? await t.load(.isDecodable, .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange),
                      decodable, size.width > 0, range.duration.seconds > 0 else { continue }
                rt.videoTrack = t
                rt.videoRange = range
                rt.naturalSize = size
                let rect = CGRect(origin: .zero, size: size).applying(tf)
                info.width = Int(abs(rect.width).rounded())
                info.height = Int(abs(rect.height).rounded())
                info.fps = Double(rate)
                rt.orientation = orientation(for: tf)
                rt.sourceColor = SourceColor.of(t)
                rt.hasAlpha = t.hasMediaCharacteristic(.containsAlphaChannel)
                if let view = await BrokenStart.repaired(asset, track: t, range: range, transform: tf) {
                    rt.readPicture(from: view)
                }
            } else if t.mediaType == .audio {
                guard let (decodable, range, scale, formats) = try? await t.load(.isDecodable, .timeRange, .naturalTimeScale, .formatDescriptions),
                      decodable, range.duration.seconds > 0 else { continue }
                // An iPhone's spatial sound is the same recording again, not another one.
                if rt.audioTrack != nil, formats.first.map({ CMFormatDescriptionGetMediaSubType($0) }) == kAudioFormatAPAC { continue }
                if rt.audioTrack == nil {
                    rt.audioTrack = t
                    rt.audioRange = range
                    rt.audioRate = Double(scale)
                }
                let title = (try? await t.load(.metadata))?.first { $0.commonKey == .commonKeyTitle }
                let name = (try? await title?.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines)
                rt.recordings.append(.init(track: t, range: range, rate: Double(scale),
                                           channels: Int(formats.first?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0),
                                           name: name?.isEmpty == false ? name : nil))
            }
        }
        guard rt.videoTrack != nil || rt.audioTrack != nil else { return nil }
        // A file whose video stream can't be decoded should go through conversion rather than import as audio.
        if rt.videoTrack == nil, tracks.contains(where: { $0.mediaType == .video }) { return nil }
        info.duration = max(rt.videoRange.end.seconds, rt.audioRange.end.seconds)
        if rt.videoTrack != nil { info.duration = rt.videoRange.end.seconds }
        guard info.duration.isFinite, info.duration > 0 else { return nil }
        return (rt, info)
    }

    nonisolated static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        if abs(t.a) < 0.5 {
            return t.b > 0 ? .right : .left
        }
        return t.a < 0 ? .down : .up
    }

    // MARK: Posters & stills

    /// A replacement or a newly playable copy restarts the visible tile's task.
    struct PosterRequest: Equatable {
        let id: UUID
        let stamp: FileStamp?
        let path: String
        let deferred: Bool
    }

    func posterRequest(_ asset: MediaAsset) -> PosterRequest? {
        guard asset.kind == .video, runtimes[asset.id] != nil || deferred.contains(asset.id) else { return nil }
        return PosterRequest(id: asset.id, stamp: stamps[asset.id], path: asset.path, deferred: asset.needsConversion == true)
    }

    /// Only the visible tile retains a deferred poster. Playable videos also supply Magic's drag image.
    func loadPoster(_ request: PosterRequest, duration: Double) async -> NSImage? {
        let id = request.id
        if let poster = posters[id] { return poster }
        let seconds = min(1, duration * 0.1)
        if request.deferred {
            guard deferred.contains(id),
                  let cg = await LinkedPoster.shared.image(for: URL(fileURLWithPath: request.path), at: seconds),
                  !Task.isCancelled, deferred.contains(id), stamps[id] == request.stamp else { return nil }
            return NSImage(cgImage: cg, size: .zero)
        }
        guard let rt = runtimes[id] else { return nil }
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        // A slow drive can briefly fail to supply a frame. Retry only while still visible.
        for delay in [0, 500, 1000, 2000, 4000, 8000] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled, runtimes[id] === rt else { return nil }
            let gen = rt.makeGenerator(maximumSize: CGSize(width: 480, height: 480))
            let cg: CGImage? = await withCheckedContinuation { reply in
                gen.generateCGImageAsynchronously(for: t) { cg, _, _ in reply.resume(returning: cg) }
            }
            if let cg, !Task.isCancelled, runtimes[id] === rt {
                let poster = NSImage(cgImage: cg, size: .zero)
                posters[id] = poster
                return poster
            }
        }
        return nil
    }

    private func loadStill(_ asset: MediaAsset) {
        let url = asset.url
        let id = asset.id
        stamps[id] = FileStamp(asset.path)
        tagURLs[id] = url
        SceneTagStore.shared.make(url, isVideo: false, duration: 0)
        AnalysisWarmer.shared.warm(url, kind: .image, song: false)
        Task.detached(priority: .userInitiated) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3840,
            ]
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                await MainActor.run { [weak self] in self?.opened(id) }
                return
            }
            await MainActor.run { [weak self] in
                self?.stills[id] = cg
                self?.posters[id] = NSImage(cgImage: cg, size: .zero)
                self?.onStillLoaded?()
                self?.opening.remove(id)
                self?.notifyVisual()
            }
        }
    }

    var onStillLoaded: (() -> Void)?

    func still(_ id: UUID?) -> CGImage? {
        guard let id else { return nil }
        return stills[id]
    }

    // MARK: Timeline thumbnails

    /// Returns a cached filmstrip thumbnail, kicking off generation when missing.
    func thumbnail(asset id: UUID, time: Double, keepLog: Bool = false) -> CGImage? {
        let key = ThumbKey(asset: id, ms: Int((time * 1000).rounded()), keepLog: keepLog)
        if let img = thumbs[key] { return img }
        guard !pendingThumbs.contains(key), let rt = runtimes[id], let gen = keepLog ? rt.logGenerator : rt.generator else { return nil }
        pendingThumbs.insert(key)
        gen.generateCGImageAsynchronously(for: CMTime(seconds: time, preferredTimescale: 600)) { [weak self] cg, _, _ in
            Task { @MainActor in
                // (Not from a file that has since been opened again.)
                guard let self, self.runtimes[id] === rt else { return }
                self.pendingThumbs.remove(key)
                guard let cg else { return }
                if self.thumbs.count > 1500 { self.thumbs.removeAll() }
                self.thumbs[key] = cg
                self.notifyVisual()
            }
        }
        return nil
    }

    /// A timeline thumbnail only if it's already made (asks for nothing).
    func cachedThumbnail(asset id: UUID, time: Double, keepLog: Bool = false) -> CGImage? {
        thumbs[ThumbKey(asset: id, ms: Int((time * 1000).rounded()), keepLog: keepLog)]
    }

    /// Always finish a request, including when the file changes or a decode is cancelled.
    /// Otherwise the hover queue would never request the next position.
    func viewerFrame(asset id: UUID, time: Double, secondReader: Bool = false, completion: @escaping @MainActor (CGImage?) -> Void) {
        guard let rt = runtimes[id], rt.videoTrack != nil else { return completion(nil) }
        let gen = secondReader ? rt.secondViewerGenerator : rt.viewerGenerator
        gen.cancelAllCGImageGeneration()
        let range = rt.videoRange
        let t = max(range.start.seconds, min(time, range.end.seconds - 1 / Double(CompositionBuilder.timescale)))
        gen.generateCGImageAsynchronously(for: CompositionBuilder.time(t)) { [weak self, weak rt] cg, _, _ in
            Task { @MainActor in
                guard let rt, self?.runtimes[id] === rt, let cg else { return completion(nil) }
                // Match playback's Rec.709 tag rather than CoreMedia's lighter interpretation.
                let shown = (cg.colorSpace?.name as String?) == "kCGColorSpaceCoreMedia709" ? (cg.copy(colorSpace: Self.rec709) ?? cg) : cg
                completion(shown)
            }
        }
    }

    nonisolated static let rec709 = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()

    // MARK: Reversed sound

    /// A file's reversed sound, if it's ready. If it isn't, it starts being made (`onReverseReady`
    /// says when it's done).
    func reversedAudio(_ id: UUID) -> (asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)? {
        if let r = runtimes[id]?.reversedAudio { return r }
        _ = prepareReversedAudio(id)
        return nil
    }

    @discardableResult
    func prepareReversedAudio(_ id: UUID) -> Task<Void, Never>? {
        guard let rt = runtimes[id], rt.reversedAudio == nil, let track = rt.audioTrack else { return nil }
        if let job = reverseJobs[id] { return job }
        let asset = rt.asset
        let out = ReverseAudio.cacheURL(for: rt.soundURL)
        let job = Task { [weak self] in
            let ready: Bool = await Task.detached(priority: .userInitiated) {
                if FileManager.default.fileExists(atPath: out.path) { return true }
                do { try ReverseAudio.render(asset: asset, track: track, to: out); return true } catch { return false }
            }.value
            let file = AVURLAsset(url: out, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            var loaded: (AVAssetTrack, CMTimeRange)?
            if ready, let t = try? await file.loadTracks(withMediaType: .audio).first, let r = try? await t.load(.timeRange) { loaded = (t, r) }
            guard let self else { return }
            self.reverseJobs[id] = nil
            if let (t, r) = loaded, let rt = self.runtimes[id] {
                rt.reversedAudio = (file, t, r)
                self.onReverseReady?()
            }
        }
        reverseJobs[id] = job
        return job
    }

    // MARK: Enhanced sound

    /// A file's sound split for Voice Isolation (the voice, everything else), if it's ready. If it isn't, it starts being
    /// made (`enhanceProgress` shows how far, `onEnhanceReady` says when it's done).
    func enhancedAudio(_ id: UUID) -> [(asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)]? {
        if let e = runtimes[id]?.enhancedAudio { return e }
        _ = prepareEnhancedAudio(id)
        return nil
    }

    @discardableResult
    func prepareEnhancedAudio(_ id: UUID) -> Task<Void, Never>? {
        guard let rt = runtimes[id], rt.enhancedAudio == nil, let track = rt.audioTrack else { return nil }
        if let job = enhanceJobs[id] { return job }
        let asset = rt.asset
        let stems = AudioEnhancer.stems(for: rt.soundURL)
        if !AudioEnhancer.ready(stems) { enhanceProgress[id] = 0 }
        let job = Task { [weak self] in
            let ready: Bool = await Task.detached(priority: .userInitiated) {
                if AudioEnhancer.ready(stems) { return true }
                do {
                    var last = 0.0
                    try AudioEnhancer.render(asset: asset, track: track, to: stems) { p in
                        guard p - last >= 0.01 || p >= 1 else { return }
                        last = p
                        Task { @MainActor [weak self] in if self?.enhanceProgress[id] != nil { self?.enhanceProgress[id] = p } }
                    }
                    return true
                } catch { return false }
            }.value
            // Each file kept with its track: a track whose file has been let go can't be read.
            var loaded: [(AVURLAsset, AVAssetTrack, CMTimeRange)] = []
            if ready {
                for url in [stems.voice, stems.rest] {
                    let file = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                    if let t = try? await file.loadTracks(withMediaType: .audio).first, let r = try? await t.load(.timeRange) { loaded.append((file, t, r)) }
                }
            }
            guard let self else { return }
            self.enhanceJobs[id] = nil
            self.enhanceProgress[id] = nil
            if loaded.count == 2, let rt = self.runtimes[id] {
                rt.enhancedAudio = loaded.map { (asset: $0.0, track: $0.1, range: $0.2) }
                self.onEnhanceReady?()
            }
        }
        enhanceJobs[id] = job
        return job
    }

    /// Waits until every enhanced clip's sound is ready (before exporting).
    func prepareEnhancedAudio(for project: Project) async {
        let ids = Set(project.clips.filter { $0.kind == .audio && $0.voiceIsolation?.on == true }.compactMap { soundID($0) })
        for id in ids { await prepareEnhancedAudio(id)?.value }
    }

    func needsEnhancedAudio(_ project: Project) -> Bool {
        project.clips.contains { c in
            guard c.kind == .audio, c.voiceIsolation?.on == true, let id = soundID(c), let rt = runtimes[id] else { return false }
            return rt.audioTrack != nil && rt.enhancedAudio == nil
        }
    }

    /// Waits until every reversed clip's sound is ready (before exporting).
    func prepareReversedAudio(for project: Project) async {
        let ids = Set(project.clips.filter { $0.kind == .audio && $0.playsBackwards }.compactMap { soundID($0) })
        for id in ids { await prepareReversedAudio(id)?.value }
    }

    func needsReversedAudio(_ project: Project) -> Bool {
        project.clips.contains { c in
            guard c.kind == .audio, c.playsBackwards, let id = soundID(c), let rt = runtimes[id] else { return false }
            return rt.audioTrack != nil && rt.reversedAudio == nil
        }
    }

    // MARK: Waveforms

    /// The waveform the way a clip plays it: mirrored for a reversed clip.
    func waveform(_ c: Clip) -> Waveform? {
        guard let id = soundID(c) else { return nil }
        guard let wf = waveforms[id] else {
            // A recording past the first has its waveform made once a clip plays it.
            if let rt = runtimes[id], rt.recording > 0 { makeWaveform(id, rt) }
            return nil
        }
        guard c.playsBackwards else { return wf }
        if let r = reversedWaveforms[id] { return r }
        let r = Waveform(peaksPerSecond: wf.peaksPerSecond, peaks: wf.peaks.reversed(), left: wf.left.reversed(), right: wf.right.reversed(), rms: wf.rms.reversed())
        reversedWaveforms[id] = r
        return r
    }

    private func makeWaveform(_ id: UUID, _ rt: MediaRuntime) {
        guard let track = rt.audioTrack, !waveformJobs.contains(id) else { return }
        waveformJobs.insert(id)
        let asset = rt.asset
        Task.detached(priority: .userInitiated) {
            // Made once per file and kept on disk, so reopening a project shows waveforms at once.
            let cache = WaveformReader.cacheURL(for: rt.soundURL)
            var wf = WaveformReader.load(cache)
            if wf == nil {
                wf = await BlockingWork.run { WaveformReader.read(asset: asset, track: track) }
                if let wf { WaveformReader.save(wf, to: cache) }
            }
            await MainActor.run { [weak self] in
                // (Not from a file that has since been opened again.)
                guard let self, self.runtimes[id] === rt else { return }
                // (One that can't be made isn't asked for again each time the clip is drawn.)
                if let wf { self.waveformJobs.remove(id); self.waveforms[id] = wf; self.reversedWaveforms[id] = nil }
                // Sound that ducks under it goes by its waveform.
                if rt.recording > 0 { self.onReverseReady?() }
                self.notifyVisual()
            }
        }
    }
}

// MARK: - Waveform extraction

enum WaveformReader {
    static var folder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Editroom/Waveforms", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cacheURL(for source: URL) -> URL {
        folder.appendingPathComponent(ReverseAudio.cacheName(for: source) + ".wave")
    }

    // MARK: Cache file: "ERWF", version, peaks per second, count, then peaks, left, right, rms as Float32.

    private static let magic: UInt32 = 0x4657_5245 // "ERWF"
    private static let version: UInt32 = 1

    static func save(_ wf: Waveform, to url: URL) {
        var d = Data()
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        put(magic); put(version); put(wf.peaksPerSecond); put(UInt32(wf.peaks.count))
        for arr in [wf.peaks, wf.left, wf.right, wf.rms] {
            guard arr.count == wf.peaks.count else { return }
            arr.withUnsafeBytes { d.append(contentsOf: $0) }
        }
        try? d.write(to: url, options: .atomic)
    }

    static func load(_ url: URL) -> Waveform? {
        guard let d = try? Data(contentsOf: url), d.count >= 20 else { return nil }
        return d.withUnsafeBytes { raw -> Waveform? in
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self) == magic,
                  raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self) == version else { return nil }
            let pps = raw.loadUnaligned(fromByteOffset: 8, as: Double.self)
            let n = Int(raw.loadUnaligned(fromByteOffset: 16, as: UInt32.self))
            guard n > 0, d.count == 20 + n * 4 * 4 else { return nil }
            func array(_ k: Int) -> [Float] {
                [Float](unsafeUninitializedCapacity: n) { buf, count in
                    _ = memcpy(buf.baseAddress!, raw.baseAddress! + 20 + k * n * 4, n * 4)
                    count = n
                }
            }
            return Waveform(peaksPerSecond: pps, peaks: array(0), left: array(1), right: array(2), rms: array(3))
        }
    }

    // MARK: Reading

    /// Decodes the sound once and sums it into short stretches. The sums use Accelerate's vector
    /// routines, so they run at full speed whatever the build settings.
    static func read(asset: AVAsset, track: AVAssetTrack, peaksPerSecond: Double = 200) -> Waveform? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let stall = StallGuard(reader)
        defer { stall.stop() }

        var peaks: [Float] = [], left: [Float] = [], right: [Float] = [], rms: [Float] = []
        // The stretch being filled, which can run across decoded buffers.
        var peak: Float = 0, l: Float = 0, r: Float = 0, squares: Float = 0, fill = 0.0
        var samples = [Float]()
        var loudest = [Float]()

        while let sample = output.copyNextSampleBuffer() {
            stall.tick()
            guard let block = CMSampleBufferGetDataBuffer(sample),
                  let fmt = CMSampleBufferGetFormatDescription(sample),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee else { continue }
            let channels = max(1, Int(asbd.mChannelsPerFrame))
            let framesPerBucket = asbd.mSampleRate / peaksPerSecond
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            let frames = count / channels
            guard frames > 0 else { continue }
            if samples.count < count { samples = [Float](repeating: 0, count: count) }
            if loudest.count < frames { loudest = [Float](repeating: 0, count: frames) }
            samples.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: raw.baseAddress!)
            }
            samples.withUnsafeBufferPointer { s in
                loudest.withUnsafeMutableBufferPointer { m in
                    let src = s.baseAddress!, dst = m.baseAddress!
                    // Loudest channel of each frame.
                    vDSP_vabs(src, vDSP_Stride(channels), dst, 1, vDSP_Length(frames))
                    for ch in 1..<channels {
                        vDSP_vmaxmg(src + ch, vDSP_Stride(channels), dst, 1, dst, 1, vDSP_Length(frames))
                    }
                    let rightChannel = min(1, channels - 1)
                    var pos = 0
                    while pos < frames {
                        let need = max(1, Int((framesPerBucket - fill).rounded(.up)))
                        let take = min(need, frames - pos)
                        let n = vDSP_Length(take)
                        var v: Float = 0
                        vDSP_maxv(dst + pos, 1, &v, n); peak = max(peak, v)
                        vDSP_svesq(dst + pos, 1, &v, n); squares += v
                        vDSP_maxmgv(src + pos * channels, vDSP_Stride(channels), &v, n); l = max(l, v)
                        vDSP_maxmgv(src + pos * channels + rightChannel, vDSP_Stride(channels), &v, n); r = max(r, v)
                        fill += Double(take)
                        pos += take
                        if fill >= framesPerBucket - 1e-6 {
                            peaks.append(peak)
                            rms.append((squares / Float(max(1, fill))).squareRoot())
                            left.append(l)
                            right.append(r)
                            peak = 0; l = 0; r = 0; squares = 0
                            fill -= framesPerBucket
                        }
                    }
                }
            }
        }
        // A read cut short (its file moved mid-read) isn't kept: it's made again next time.
        guard !peaks.isEmpty, reader.status == .completed else { return nil }
        return Waveform(peaksPerSecond: peaksPerSecond, peaks: peaks, left: left, right: right, rms: rms)
    }
}

/// The bundled ffmpeg only writes MOV. Decode one small frame, let AVFoundation read
/// it, and keep just a JPEG in the disposable cache, never in Converted or the project.
private actor LinkedPoster {
    static let shared = LinkedPoster()
    private var available = 2
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func image(for source: URL, at seconds: Double) async -> CGImage? {
        if available > 0 { available -= 1 }
        else { await withCheckedContinuation { waiting.append($0) } }
        defer {
            if waiting.isEmpty { available += 1 }
            else { waiting.removeFirst().resume() }
        }
        guard !Task.isCancelled else { return nil }
        let fm = FileManager.default
        let folder = URL.cachesDirectory.appending(path: "Editroom/Posters", directoryHint: .isDirectory)
        let jpeg = folder.appendingPathComponent(ReverseAudio.cacheName(for: source) + ".jpg")
        if let file = CGImageSourceCreateWithURL(jpeg as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(file, 0, nil) { return image }

        guard let image = await FFmpeg.preview(source, at: seconds, size: 320, copy: false) else { return nil }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = NSMutableData()
        if let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            if CGImageDestinationFinalize(dest) { try? (data as Data).write(to: jpeg, options: .atomic) }
        }
        return image
    }
}

// MARK: - ffmpeg fallback

enum FFmpeg {
    /// Seek in the original. For codecs macOS can decode, a short rewrap with its preceding
    /// keyframe is faster than encoding. Otherwise ask ffmpeg for just one reduced frame.
    /// Neither path creates an asset or touches the full-length conversion cache.
    static func preview(_ source: URL, at seconds: Double, size: Int, copy: Bool) async -> CGImage? {
        guard let binary, !Task.isCancelled else { return nil }
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        var args = ["-ss", String(seconds), "-i", source.path, "-map", "0:V:0", "-an",
                    "-map_metadata", "-1", "-map_chapters", "-1"]
        if copy {
            args += ["-t", "0.12", "-fs", "8388608", "-c:v", "copy"]
        } else {
            args.insert(contentsOf: ["-threads", "2", "-filter_threads", "1"], at: 0)
            args += ["-frames:v", "1", "-vf", "scale=\(size):\(size):force_original_aspect_ratio=decrease:force_divisible_by=2:flags=fast_bilinear",
                     "-pix_fmt", "yuv420p", "-c:v", "h264_videotoolbox", "-allow_sw", "1", "-q:v", "65",
                     "-realtime", "1", "-bf", "0"]
        }
        guard await run(binary, args + [movie.path]), !Task.isCancelled else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size, height: size)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: .zero).image
    }

    /// The bundled ffmpeg has no ffprobe. With only an input it reads the stream headers,
    /// prints them to stderr and exits with "no output file" without encoding anything.
    static func metadata(_ url: URL) async -> MediaStore.ProbeInfo? {
        guard let bin = binary else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: bin)
            process.arguments = ["-nostdin", "-hide_banner", "-i", url.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = pipe
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return parseMetadata(String(decoding: data, as: UTF8.self))
        }.value
    }

    static func parseMetadata(_ output: String) -> MediaStore.ProbeInfo? {
        var info = MediaStore.ProbeInfo()
        let durationPrefix = "  Duration: "
        for line in output.components(separatedBy: .newlines) {
            if line.hasPrefix(durationPrefix) {
                let fields = line.dropFirst(durationPrefix.count).prefix(while: { $0 != "," }).split(separator: ":")
                if fields.count == 3, let h = Double(fields[0]), let m = Double(fields[1]), let s = Double(fields[2]) {
                    info.duration = h * 3600 + m * 60 + s
                }
            }
            guard line.hasPrefix("  Stream #0:") else { continue }
            if line.contains(": Audio: ") { info.hasAudio = true }
            guard info.width == 0, line.contains(": Video: "), !line.contains("(attached pic)"),
                  let size = line.range(of: #"\b[1-9]\d*x[1-9]\d*\b"#, options: .regularExpression) else { continue }
            let pixels = line[size].split(separator: "x")
            guard let w = Int(pixels[0]), let h = Int(pixels[1]) else { return nil }
            info.width = w
            info.height = h
            if let rate = line.range(of: #"\d+(?:\.\d+)?(?= (?:fps|tbr)\b)"#, options: .regularExpression) {
                info.fps = Double(line[rate]) ?? 0
            }
        }
        guard info.duration.isFinite, info.duration > 0, info.hasAudio || info.width > 0 else { return nil }
        return info
    }

    /// Editroom's own (a small LGPL build in the app, Contents/MacOS/ffmpeg); one installed on the
    /// Mac only if that's missing.
    static var binary: String? {
        ([Bundle.main.url(forAuxiliaryExecutable: "ffmpeg")?.path].compactMap { $0}
            + ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"])
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Editroom/Converted", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Rewraps (or, failing that, transcodes) a file into something AVFoundation decodes.
    static func makePlayable(_ url: URL) async -> URL? {
        guard let bin = binary else { return nil }
        if CommandLine.arguments.contains("--import-test") {
            FileHandle.standardError.write("IMPORT converting with \(bin)\n".data(using: .utf8)!)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let stamp = "\(url.path)|\(attrs?[.size] ?? 0)|\(attrs?[.modificationDate] ?? Date.distantPast)|\(attrs?[.systemFileNumber] ?? 0)"
        // A hash that is the same on every launch, so re-converting a file reuses its copy's name.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in stamp.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let base = url.deletingPathExtension().lastPathComponent + "-" + String(hash, radix: 36)
        let dir = cacheDir
        let cached = dir.appendingPathComponent(base + ".mov")
        // An autosave made while converting, or another project using the same original.
        let fm = FileManager.default
        if fm.fileExists(atPath: cached.path), await MediaStore.probe(cached) != nil,
           await soundPlays(cached) { return cached }

        // Never overwrite a copy that another project may be playing, or reuse a partial file.
        let out = dir.appendingPathComponent(".\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: out) }
        guard await writePlayable(url, to: out, binary: bin) != nil else { return nil }
        do {
            if fm.fileExists(atPath: cached.path) {
                _ = try fm.replaceItemAt(cached, withItemAt: out)
            } else {
                try fm.moveItem(at: out, to: cached)
            }
            return cached
        } catch { return nil }
    }

    private static func writePlayable(_ url: URL, to out: URL, binary bin: String) async -> URL? {
        // 1. Stream copy into a QuickTime container (instant for H.264/HEVC/AAC inside MKV etc). Some sound copies in
        // but macOS can't play it (DTS, Vorbis): the picture is copied and the sound made AAC instead.
        // Every recording in it is kept; one that can't be converted leaves just the first, as a last try.
        for sound in ["0:a?", "0:a:0?"] {
            let last = sound == "0:a:0?"
            let maps = ["-y", "-i", url.path, "-map", "0:v:0?", "-map", sound]
            for tag in [["-tag:v", "hvc1"], []] {
                let copied = await run(bin, maps + ["-c", "copy"] + tag + [out.path])
                if copied {
                    guard await MediaStore.probe(out) != nil else { continue }
                    if await soundPlays(out, every: true) { return out }
                } else if last { continue }
                if await run(bin, maps + ["-c:v", "copy"] + tag + ["-c:a", "aac", "-b:a", "256k", out.path]),
                   await MediaStore.probe(out) != nil, await soundPlays(out) { return out }
                if !copied { continue }
                // Sound neither macOS nor Editroom's ffmpeg can read: the picture, as copied, rather than nothing.
                if last, await run(bin, maps + ["-c", "copy"] + tag + [out.path]),
                   await MediaStore.probe(out) != nil { return out }
                break
            }
        }
        // 2. Full transcode with the hardware encoder.
        for sound in ["0:a?", "0:a:0?"] {
            if await run(bin, ["-y", "-i", url.path, "-map", "0:v:0?", "-map", sound,
                               "-c:v", "h264_videotoolbox", "-q:v", "70", "-pix_fmt", "yuv420p",
                               "-c:a", "aac", "-b:a", "256k", out.path]),
               await MediaStore.probe(out) != nil { return out }
        }
        return nil
    }

    /// Whether macOS can decode the file's sound (true when it has none): its first recording, or `every` one.
    static func soundPlays(_ url: URL, every: Bool = false) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return true }
        for track in every ? tracks : Array(tracks.prefix(1)) {
            guard let reader = try? AVAssetReader(asset: asset) else { return false }
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            guard reader.canAdd(out) else { return false }
            reader.add(out)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600))
            guard reader.startReading() else { return false }
            defer { reader.cancelReading() }
            guard out.copyNextSampleBuffer() != nil, reader.status != .failed else { return false }
        }
        return true
    }

    private static func run(_ bin: String, _ args: [String]) async -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin"] + args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                guard !Task.isCancelled else { return cont.resume(returning: false) }
                p.terminationHandler = { cont.resume(returning: $0.terminationStatus == 0) }
                do {
                    try p.run()
                    if Task.isCancelled, p.isRunning { p.terminate() }
                } catch { cont.resume(returning: false) }
            }
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
    }
}
