import AVFoundation
import Foundation

extension SelfTest {
    /// Playback's sound keeps coming, and its queue keeps answering: looping where a track has no sound, looping far
    /// behind what's playing, Loop turned on or off while paused, and after a reader gives up partway. Silent (every track is muted), in real time.
    static func checkPlaybackSound(_ dir: URL) async -> (ok: Bool, detail: String) {
        let file = dir.appendingPathComponent("playback_sound.wav")
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            let out = try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000,
                                                                   AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
            let second = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
            second.frameLength = 48000
            for c in 0..<2 { for i in 0..<48000 { second.floatChannelData![c][i] = 0.1 * sinf(Float(i) * 0.05) } }
            for _ in 0..<120 { try out.write(from: second) }
        } catch { return (false, "couldn't write the sound: \(error)") }
        defer { try? FileManager.default.removeItem(at: file) }
        let asset = AVURLAsset(url: file)
        guard let source = try? await asset.loadTracks(withMediaType: .audio).first else { return (false, "no sound") }
        // A track only holds on to its file weakly.
        defer { withExtendedLifetime(asset) {} }

        /// Two tracks: one with sound throughout, the other only in `parts`. Says what went wrong, if anything did.
        @Sendable func play(_ parts: [ClosedRange<Double>], loop: (start: Double, end: Double)?, from: Double,
                            readiedWith before: (start: Double, end: Double)?? = nil,
                  then change: (@Sendable (AudioStream) -> Void)? = nil) async -> String? {
            let composition = AVMutableComposition()
            let full = UUID(), part = UUID()
            var lanes: [UUID: AudioStream.LaneConfig] = [:]
            for (id, number, ranges) in [(full, CMPersistentTrackID(1), [0...120]), (part, CMPersistentTrackID(2), parts)] {
                guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: number) else { return "no track" }
                for r in ranges {
                    let range = CMTimeRange(start: CompositionBuilder.time(r.lowerBound), end: CompositionBuilder.time(r.upperBound))
                    try? track.insertTimeRange(range, of: source, at: range.start)
                }
                lanes[id] = AudioStream.LaneConfig(tracks: [number], rate: 48000, needsSpectral: false, signature: 1)
            }
            let audio = AudioStream()
            defer { audio.stop() }
            audio.setAudible([full: false, part: false])
            audio.load(composition, mix: nil, duration: 120, tracks: lanes)
            // Readied while paused with another loop (or none), then played with this one.
            if let before {
                audio.setLoop(before)
                audio.prime(at: from)
                guard audio.check(within: 3) != nil else { return "stuck" }
            }
            audio.setLoop(loop)
            audio.start(at: from, host: CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 50, timescale: 1000))
            try? await Task.sleep(for: .seconds(1))
            change?(audio)
            for _ in 0..<4 {
                try? await Task.sleep(for: .seconds(0.7))
                guard var ahead = audio.check(within: 2) else { return "stuck" }
                // A busy Mac can run it dry for a moment, which it makes up for; sound that's gone stays gone.
                if ahead[full] ?? 0 <= 0 {
                    try? await Task.sleep(for: .seconds(0.5))
                    guard let again = audio.check(within: 2) else { return "stuck" }
                    ahead = again
                }
                guard let a = ahead[full], a > 0 else { return "silent(\(ahead[full].map { String(format: "%.2f", $0) } ?? "nothing queued"))" }
                let heard = audio.timelineTime(atHost: CMClockGetTime(CMClockGetHostTimeClock())) ?? -1
                if let loop, heard > loop.end + 0.05 { return "ran past the loop" }
            }
            return nil
        }
        async let past = play([0...3], loop: (5, 6), from: 5)
        async let gap = play([0...3, 10...12], loop: (5, 6), from: 5)
        async let inside = play([0...5.5], loop: (5, 6), from: 5)
        async let behind = play([0...120], loop: nil, from: 100, then: { $0.setLoop((1, 1.3)) })
        async let broken = play([0...120], loop: nil, from: 5, then: { _ = $0.check(within: 1, breakReaders: true) })
        async let loopOff = play([0...120], loop: nil, from: 5, readiedWith: (5, 6))
        async let loopOn = play([0...120], loop: (5, 6), from: 5, readiedWith: .some(nil))
        let results = await [("pastEnd", past), ("gap", gap), ("endsInside", inside), ("farBehind", behind), ("brokenReader", broken),
                             ("loopTurnedOff", loopOff), ("loopTurnedOn", loopOn)]
        return (results.allSatisfy { $0.1 == nil }, results.map { "\($0.0)=\($0.1 ?? "ok")" }.joined(separator: " "))
    }
}
