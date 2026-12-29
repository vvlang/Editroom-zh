import AVFoundation

/// Files that start in the middle of a stream, as dashcams make when they cut one long recording into
/// minutes: the first frames build on a picture that's in the file before. macOS can't decode them, and
/// reading from there never returns, so an export with the file's start in it sat at 0%.
enum BrokenStart {
    struct View {
        let asset: AVAsset
        let track: AVAssetTrack
        /// When the first picture that can be shown is.
        let first: CMTime
    }

    /// The file's picture with those first frames replaced by the first one that can be shown, everything
    /// at the same times as in the file. Nil for a file that starts as it should: nearly all of them.
    static func repaired(_ asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange,
                         transform: CGAffineTransform) async -> View? {
        guard track.canProvideSampleCursors, let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder(),
              !cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue,
              let good = await firstPicture(asset, cursor), good > range.start, good < range.end else { return nil }
        let view = AVMutableComposition()
        guard let copy = view.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let frame = CMTimeMinimum(CMTime(value: 1, timescale: 60), range.end - good)
        do {
            try copy.insertTimeRange(CMTimeRange(start: good, duration: frame), of: track, at: range.start)
            copy.scaleTimeRange(CMTimeRange(start: range.start, duration: frame), toDuration: good - range.start)
            try copy.insertTimeRange(CMTimeRange(start: good, end: range.end), of: track, at: good)
        } catch { return nil }
        copy.preferredTransform = transform
        return View(asset: view, track: copy, first: good)
    }

    /// When the first frame that can be decoded is shown. Often it's a whole picture not marked as one, so
    /// the first few frames are tried; otherwise it's the first one that is marked.
    private static func firstPicture(_ asset: AVURLAsset, _ cursor: AVSampleCursor) async -> CMTime? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.maximumSize = CGSize(width: 64, height: 64)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        var tries = 0
        repeat {
            let at = cursor.presentationTimeStamp
            if cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue { return at }
            if tries < 30, (try? await gen.image(at: at)) != nil { return at }
            tries += 1
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        return nil
    }
}

/// Frames of a file that starts mid-stream, read from the file itself (the system's frame grabber gives
/// nothing from `BrokenStart`'s view of it): one asked for before the first good picture gets that picture.
final class LateFrameGrabber: FrameGrabber {
    private let grabber: AVAssetImageGenerator
    private let first: CMTime

    init(_ grabber: AVAssetImageGenerator, from first: CMTime) {
        self.grabber = grabber
        self.first = first
    }

    func generateCGImageAsynchronously(for requestedTime: CMTime,
                                       completionHandler handler: @escaping @Sendable (CGImage?, CMTime, (any Error)?) -> Void) {
        grabber.generateCGImageAsynchronously(for: CMTimeMaximum(requestedTime, first), completionHandler: handler)
    }

    func cancelAllCGImageGeneration() { grabber.cancelAllCGImageGeneration() }
}
