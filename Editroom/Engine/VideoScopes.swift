import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore

/// The video scopes' traces: the timeline's finished picture, after every effect, as a waveform, RGB parade and
/// vectorscope. Nothing runs or is kept while they're hidden.
@MainActor
final class VideoScopes: ObservableObject {
    /// One 8-bit image each, white on black.
    struct Traces { let waveform, parade, vectorscope: CGImage }
    private struct Frame: @unchecked Sendable { let buffer: CVPixelBuffer }

    @Published private(set) var traces: Traces?
    /// The frame last read. Kept, so its memory isn't reused for another frame meanwhile.
    private var last: CVPixelBuffer?
    private var busy = false
    private var started = 0.0

    /// Called on every screen refresh with the frame showing; nil clears. One frame is read at a time, off the main
    /// thread and at low priority, at most 15 a second.
    func update(_ buffer: CVPixelBuffer?) {
        guard let buffer else {
            if last != nil { last = nil; traces = nil }
            return
        }
        let now = CACurrentMediaTime()
        guard !busy, buffer !== last, now - started >= 1.0 / 15 else { return }
        last = buffer
        started = now
        busy = true
        let frame = Frame(buffer: buffer)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let traces = Self.read(frame.buffer)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if self.last != nil { self.traces = traces }
            }
        }
    }

    /// Red's and blue's share of brightness, out of 256 (green has the rest): Rec.2020 in HDR, else Rec.709.
    nonisolated private static func weights(hdr: Bool) -> (r: Int, b: Int) { hdr ? (67, 15) : (54, 19) }

    /// Where a colour (0 to 255 a channel) falls: its brightness, and its column and row in the vectorscope.
    @inline(__always)
    nonisolated private static func place(_ r: Int, _ g: Int, _ b: Int, _ w: (r: Int, b: Int)) -> (y: Int, column: Int, row: Int) {
        let y = (w.r * r + (256 - w.r - w.b) * g + w.b * b) >> 8
        return (y, min(255, 128 + (b - y) * 128 / (256 - w.b)), max(0, 127 - (r - y) * 128 / (256 - w.r)))
    }

    /// A colour's place in the vectorscope, 0 to 1 from the top left.
    nonisolated static func target(_ r: Int, _ g: Int, _ b: Int, hdr: Bool) -> CGPoint {
        let p = place(r, g, b, weights(hdr: hdr))
        return CGPoint(x: Double(p.column) / 255, y: Double(p.row) / 255)
    }

    /// A half-float as 0 to 255, held to that range; not a number is 0. (Read from its bits: Intel Macs have no Float16.)
    @inline(__always)
    nonisolated static func level(half h: UInt16) -> Int {
        if h > 0x7C00 { return 0 }
        return h >= 0x3C00 ? 255 : ((1024 + Int(h & 0x3FF)) * 255) >> (25 - Int(h >> 10))
    }

    /// Reads 256 × 144 points spread over the frame, whatever its size.
    nonisolated static func read(_ buffer: CVPixelBuffer) -> Traces? {
        let hdr = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_64RGBAHalf
        guard hdr || CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer), w = weights(hdr: hdr)
        // The three traces, one above the other in one image.
        let side = 256, size = side * side
        var data = Data(count: size * 3)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self).baseAddress!
            // A single hit shows; more brighten it.
            @inline(__always) func hit(_ i: Int, _ more: Int = 20) { out[i] = out[i] == 0 ? 80 : UInt8(min(255, Int(out[i]) + more)) }
            for sy in 0..<144 {
                let row = base + (2 * sy + 1) * height / 288 * stride
                for x in 0..<side {
                    let px = (2 * x + 1) * width / 512
                    let r, g, b: Int
                    if hdr {
                        let p = row.assumingMemoryBound(to: UInt16.self) + px * 4
                        r = level(half: p[0]); g = level(half: p[1]); b = level(half: p[2])
                    } else {
                        let p = row.assumingMemoryBound(to: UInt8.self) + px * 4
                        r = Int(p[2]); g = Int(p[1]); b = Int(p[0])
                    }
                    let at = place(r, g, b, w)
                    hit((255 - at.y) * side + x)
                    let third = size + x / 3
                    hit(third + (255 - r) * side)
                    hit(third + (255 - g) * side + 85)
                    hit(third + (255 - b) * side + 170)
                    hit(size * 2 + at.row * side + at.column, 3)
                }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let all = CGImage(width: side, height: side * 3, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                                shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let parts = (0..<3).compactMap { all.cropping(to: CGRect(x: 0, y: $0 * side, width: side, height: side)) }
        return parts.count == 3 ? Traces(waveform: parts[0], parade: parts[1], vectorscope: parts[2]) : nil
    }
}
