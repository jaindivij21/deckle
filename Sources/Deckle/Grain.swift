import CoreGraphics
import Foundation

/// Draws each paper's texture once, as a seamless tile.
///
/// The tile is neutral: it holds as much light speckle as dark, so it adds
/// tooth without tinting. Dark specks show on the page, light ones break up
/// solid ink, the way toner sits on real stock.
enum Grain {
    static let size = 1024
    private static let lock = NSLock()
    private static var cache: [Paper: CGImage] = [:]

    static func tile(_ paper: Paper) -> CGImage {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[paper] { return hit }
        let made = image(from: field(paper))
        cache[paper] = made
        return made
    }

    /// Height field with zero mean and unit deviation.
    static func field(_ paper: Paper) -> [Float] {
        var rng = SplitMix(seed: UInt64(paper.title.utf8.reduce(7) { $0 &* 31 &+ Int($1) }))
        var f = [Float](repeating: 0, count: size * size)
        func noise(_ cx: Int, _ cy: Int, _ gain: Float) { addNoise(&f, cx, cy, gain, &rng) }

        switch paper {
        case .book:
            noise(1, 1, 0.45); noise(2, 2, 0.8); noise(4, 4, 0.45)
        case .washi:
            noise(1, 1, 0.22); noise(2, 2, 0.3)
            addFibres(&f, count: 520, length: 60...280, gain: 1.7, &rng)
        case .laid:
            noise(1, 1, 0.4); noise(2, 2, 0.6); noise(8, 2, 0.4)
            for y in 0..<size {
                let rib = sin(Float(y) / 8 * 2 * .pi) * 0.45
                for x in 0..<size {
                    let chain = Float(x % 256)
                    f[y * size + x] += rib - 0.6 * exp(-pow((chain - 128) / 2.5, 2))
                }
            }
        case .cotton:
            noise(4, 4, 0.5); noise(8, 8, 1); noise(16, 16, 0.8)
            f = relief(f)
            noise(1, 1, 0.12)
        case .newsprint:
            noise(1, 1, 0.7); noise(2, 2, 0.9); noise(4, 2, 0.6)
            addFibres(&f, count: 900, length: 6...26, gain: 1.5, &rng)
        case .eink:
            noise(1, 1, 0.5); noise(2, 2, 0.7)
        }

        let n = Float(f.count)
        let mean = f.reduce(0, +) / n
        let deviation = max(1e-6, sqrt(f.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n))
        return f.map { ($0 - mean) / deviation }
    }

    // MARK: Ingredients. All of them wrap at the edges.

    private static func addNoise(_ f: inout [Float], _ cx: Int, _ cy: Int, _ gain: Float, _ rng: inout SplitMix) {
        let w = size / cx, h = size / cy
        let lattice = (0..<(w * h)).map { _ in rng.signed() }
        func ease(_ t: Float) -> Float { t * t * (3 - 2 * t) }
        for y in 0..<size {
            let y0 = y / cy, y1 = (y0 + 1) % h, ty = ease(Float(y % cy) / Float(cy))
            for x in 0..<size {
                let x0 = x / cx, x1 = (x0 + 1) % w, tx = ease(Float(x % cx) / Float(cx))
                let a = lattice[y0 * w + x0], b = lattice[y0 * w + x1]
                let c = lattice[y1 * w + x0], d = lattice[y1 * w + x1]
                let top = a + (b - a) * tx, bottom = c + (d - c) * tx
                f[y * size + x] += (top + (bottom - top) * ty) * gain
            }
        }
    }

    private static func addFibres(_ f: inout [Float], count: Int, length: ClosedRange<Float>, gain: Float,
                                  _ rng: inout SplitMix) {
        for _ in 0..<count {
            var x = rng.unit() * Float(size), y = rng.unit() * Float(size)
            var angle = rng.unit() * 2 * .pi
            var bend = rng.signed() * 0.006
            let steps = Int(length.lowerBound + rng.unit() * (length.upperBound - length.lowerBound))
            let weight = rng.signed() * gain
            for step in 0..<steps {
                bend += rng.signed() * 0.0008
                angle += bend
                x += cos(angle); y += sin(angle)
                let taper = sin(Float(step) / Float(steps) * .pi)
                // Spread over the four nearest pixels so the strand is smooth.
                let fx = floor(x), fy = floor(y), tx = x - fx, ty = y - fy
                for (dx, dy, k) in [(0, 0, (1 - tx) * (1 - ty)), (1, 0, tx * (1 - ty)),
                                    (0, 1, (1 - tx) * ty), (1, 1, tx * ty)] {
                    let px = (Int(fx) + dx) & (size - 1), py = (Int(fy) + dy) & (size - 1)
                    f[py * size + px] += weight * taper * k
                }
            }
        }
    }

    /// Lights the height field from the top left.
    private static func relief(_ f: [Float]) -> [Float] {
        var out = f
        for y in 0..<size {
            for x in 0..<size {
                let right = f[y * size + (x + 1) % size], below = f[((y + 1) % size) * size + x]
                let here = f[y * size + x]
                out[y * size + x] = (right - here) + (below - here)
            }
        }
        return out
    }

    private static func image(from field: [Float]) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: field.count * 4)
        for (i, v) in field.enumerated() {
            let alpha = UInt8(min(1, abs(v) / 2.5) * 255)
            let light = v > 0 ? alpha : 0
            pixels[i * 4] = light
            pixels[i * 4 + 1] = light
            pixels[i * 4 + 2] = light
            pixels[i * 4 + 3] = alpha
        }
        return CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: Data(pixels) as CFData)!,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

/// Small seeded generator, so a paper looks the same on every launch.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func signed() -> Float { unit() * 2 - 1 }
}
