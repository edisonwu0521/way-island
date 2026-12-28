import AgentIslandCore
import AppKit
import CoreGraphics
import Foundation
import SpriteKit


// MARK: - RGBA Pixel Canvas Helpers

final class PixelCanvas {
    let width: Int
    let height: Int
    private var pixels: [UInt8] // Premultiplied RGBA, row 0 = top

    init(width: Int, height: Int, fill: UInt32 = 0x00000000) {
        self.width = width
        self.height = height
        self.pixels = [UInt8](repeating: 0, count: width * height * 4)
        if fill != 0 {
            rect(0, 0, width, height, fill)
        }
    }

    private static func unpackPremul(_ rgba: UInt32) -> (UInt8, UInt8, UInt8, UInt8) {
        let r = Int((rgba >> 24) & 0xFF)
        let g = Int((rgba >> 16) & 0xFF)
        let b = Int((rgba >> 8) & 0xFF)
        let a = Int(rgba & 0xFF)
        if a == 255 {
            return (UInt8(r), UInt8(g), UInt8(b), 255)
        }
        if a == 0 {
            return (0, 0, 0, 0)
        }
        return (
            UInt8((r * a + 127) / 255),
            UInt8((g * a + 127) / 255),
            UInt8((b * a + 127) / 255),
            UInt8(a)
        )
    }

    func set(_ x: Int, _ y: Int, _ rgba: UInt32) {
        guard x >= 0, x < width, y >= 0, y < height else { return }
        let idx = (y * width + x) * 4
        let a = Int(rgba & 0xFF)
        if a == 255 || a == 0 {
            let (pr, pg, pb, pa) = Self.unpackPremul(rgba)
            pixels[idx] = pr
            pixels[idx + 1] = pg
            pixels[idx + 2] = pb
            pixels[idx + 3] = pa
        } else {
            // Porter-Duff source-over alpha blend
            let sr = Int((rgba >> 24) & 0xFF)
            let sg = Int((rgba >> 16) & 0xFF)
            let sb = Int((rgba >> 8) & 0xFF)
            let invA = 255 - a
            let dr = Int(pixels[idx])
            let dg = Int(pixels[idx + 1])
            let db = Int(pixels[idx + 2])
            let da = Int(pixels[idx + 3])
            pixels[idx] = UInt8(min(255, (sr * a + dr * invA + 127) / 255))
            pixels[idx + 1] = UInt8(min(255, (sg * a + dg * invA + 127) / 255))
            pixels[idx + 2] = UInt8(min(255, (sb * a + db * invA + 127) / 255))
            pixels[idx + 3] = UInt8(min(255, a + (da * invA + 127) / 255))
        }
    }

    func alphaAt(_ x: Int, _ y: Int) -> UInt8 {
        guard x >= 0, x < width, y >= 0, y < height else { return 0 }
        return pixels[(y * width + x) * 4 + 3]
    }

    func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ rgba: UInt32) {
        guard w > 0, h > 0 else { return }
        let x0 = max(0, x)
        let y0 = max(0, y)
        let x1 = min(width, x + w)
        let y1 = min(height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        for py in y0..<y1 {
            for px in x0..<x1 {
                set(px, py, rgba)
            }
        }
    }

    func hline(_ x: Int, _ y: Int, _ length: Int, _ rgba: UInt32) {
        rect(x, y, length, 1, rgba)
    }

    func vline(_ x: Int, _ y: Int, _ length: Int, _ rgba: UInt32) {
        rect(x, y, 1, length, rgba)
    }

    func checkerRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c1: UInt32, _ c2: UInt32) {
        for py in y..<(y + h) {
            for px in x..<(x + w) {
                set(px, py, ((px + py) & 1) == 0 ? c1 : c2)
            }
        }
    }

    func ellipse(_ cx: Int, _ cy: Int, _ rx: Int, _ ry: Int, _ rgba: UInt32) {
        let rx2 = max(1, rx * rx)
        let ry2 = max(1, ry * ry)
        for py in (cy - ry)...(cy + ry) {
            for px in (cx - rx)...(cx + rx) {
                let dx = px - cx
                let dy = py - cy
                if (dx * dx * ry2 + dy * dy * rx2) <= (rx2 * ry2) {
                    set(px, py, rgba)
                }
            }
        }
    }

    func addOutline(_ outlineColor: UInt32) {
        var toMark: [(Int, Int)] = []
        for y in 0..<height {
            for x in 0..<width where alphaAt(x, y) == 0 {
                if alphaAt(x - 1, y) > 128 ||
                    alphaAt(x + 1, y) > 128 ||
                    alphaAt(x, y - 1) > 128 ||
                    alphaAt(x, y + 1) > 128 {
                    toMark.append((x, y))
                }
            }
        }
        for (x, y) in toMark {
            set(x, y, outlineColor)
        }
    }

    func makeCGImage() -> CGImage? {
        let bytesPerRow = width * 4
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    func makeTexture() -> SKTexture {
        guard let cg = makeCGImage() else {
            return SKTexture()
        }
        let tex = SKTexture(cgImage: cg)
        tex.filteringMode = .nearest
        return tex
    }

    func makeNSImage(scale: Int = 2) -> NSImage {
        guard let cg = makeCGImage() else {
            return NSImage(size: NSSize(width: width * scale, height: height * scale))
        }
        return NSImage(cgImage: cg, size: NSSize(width: width * scale, height: height * scale))
    }
}

// MARK: - Studio Palette & Character Appearance

enum PixelPalette {
    static let ink: UInt32          = 0x161520FF
    static let softShadow: UInt32   = 0x1A1E2E36

    // Floor planks (warm Nordic birch / ash)
    static let oakLight: UInt32     = 0xE2D7C7FF
    static let oakMid: UInt32       = 0xD9CCB9FF
    static let oakDark: UInt32      = 0xCFC1ACFF
    static let oakSeam: UInt32      = 0xC0B19BFF

    // Corridor calm slate-stone runner
    static let corridorDark: UInt32 = 0x677285FF
    static let corridorMid: UInt32  = 0x6F7A8EFF
    static let corridorLine: UInt32 = 0x818DA3FF
    static let brassTrim: UInt32    = 0xC9B484FF

    // Light natural oak furniture & trims
    static let walnutTop: UInt32    = 0xBC946BFF
    static let walnutHi: UInt32     = 0xCEA87EFF
    static let walnutFront: UInt32  = 0x96704BFF
    static let walnutDark: UInt32   = 0x694C32FF

    // Hardware & screens
    static let metalHi: UInt32      = 0xE2E8F0FF
    static let metalMid: UInt32     = 0x8D99AEFF
    static let metalDark: UInt32    = 0x3D4759FF
    static let screenOff: UInt32    = 0x1B2538FF
    static let screenBg: UInt32     = 0x111A2BFF
    static let codeGreen: UInt32    = 0x4CE098FF
    static let codeCyan: UInt32     = 0x61D6FBFF
    static let codeAmber: UInt32    = 0xF7B955FF
    static let lampBrass: UInt32    = 0xE2B159FF
    static let lampGlow: UInt32     = 0xFFE8A390

    // Skin tones (base, shade)
    static let skins: [(UInt32, UInt32)] = [
        (0xF6D2B8FF, 0xDDA88AFF),
        (0xEBB995FF, 0xCC906BFF),
        (0xFCE0CBFF, 0xE3B799FF),
        (0xD3966CFF, 0xAE714AFF),
    ]

    // Hair palettes (main, shade, highlight)
    static let hairs: [(UInt32, UInt32, UInt32)] = [
        (0x2D242CFF, 0x1E171EFF, 0x4A3C49FF), // espresso
        (0x222733FF, 0x161922FF, 0x3E465CFF), // charcoal
        (0x6D4531FF, 0x4B2D1FFF, 0x916047FF), // chestnut
        (0x8D4A36FF, 0x623123FF, 0xB36850FF), // auburn
        (0x263B59FF, 0x19273CFF, 0x405E8AFF), // midnight blue
        (0x9BA6B8FF, 0x6E788AFF, 0xC6D0DEFF), // silver
    ]

    // Department calm matte pastel floor zones (fill, subtle weave, crisp border)
    static let deptRugs: [(UInt32, UInt32, UInt32)] = [
        (0xD7E4DDFF, 0xCFE0D7FF, 0x93B0A1FF), // pale sage
        (0xE8DCDCFF, 0xE1D3D3FF, 0xB89C9CFF), // pale rose-stone
        (0xD6E1EEFF, 0xCDD9E7FF, 0x94ABC4FF), // pale mist-blue
        (0xEAE3D0FF, 0xE2DAC5FF, 0xBCAE8DFF), // pale warm sand
        (0xE0DAECFF, 0xD8D1E5FF, 0xA69AC0FF), // pale soft lavender
        (0xD3E4E8FF, 0xCBDCE0FF, 0x90AFB8FF), // pale sea-mist
        (0xE5E1D9FF, 0xDDD8CFFF, 0xB2ABA0FF), // warm lounge ivory
    ]

    // Vivid high-contrast outfit palettes by role key (top, shade, accent, pants)
    static func outfitColors(_ key: String) -> (top: UInt32, shade: UInt32, accent: UInt32, pants: UInt32) {
        switch key {
        case "coordinator":
            return (0x0E9AA7FF, 0x086B75FF, 0xFFE066FF, 0x1F2A3DFF) // vivid teal blazer + gold badge
        case "coder":
            return (0x2D68F5FF, 0x1D47B5FF, 0x7CF7C8FF, 0x1E273BFF) // electric cobalt hoodie + mint strings
        case "theorist":
            return (0x7A44E8FF, 0x532AA8FF, 0x7CEEFFFF, 0x25213BFF) // rich violet sweater + cyan glasses
        case "auditor":
            return (0xE04658FF, 0xA32B39FF, 0xFFD479FF, 0x242330FF) // vivid coral-crimson vest + amber clip
        case "producer":
            return (0xEB7F23FF, 0xB05712FF, 0xFFF0C4FF, 0x2B2524FF) // vivid warm tangerine knit + cream scarf
        default:
            return (0x1BA86EFF, 0x11734AFF, 0xD6FFEBFF, 0x1E2D29FF) // crisp emerald sweater + crisp collar
        }
    }
}

struct CharacterAppearance: Hashable {
    let skinIndex: Int
    let hairStyle: Int
    let hairColorIndex: Int
    let outfitKey: String

    static func from(worker: WorkerItem) -> CharacterAppearance {
        let h = fnv1aHash(worker.id + "::" + worker.avatarKey)
        let skinIndex = Int(h % UInt64(PixelPalette.skins.count))
        let hairStyle = Int((h >> 8) % 6)
        let hairColorIndex = Int((h >> 16) % UInt64(PixelPalette.hairs.count))
        return CharacterAppearance(
            skinIndex: skinIndex,
            hairStyle: hairStyle,
            hairColorIndex: hairColorIndex,
            outfitKey: worker.avatarKey
        )
    }

    private static func fnv1aHash(_ s: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in s.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }
}

struct CharacterSpriteSet {
    let seatedOpen: SKTexture
    let seatedBlink: SKTexture
    let seatedCoding: [SKTexture]
    let seatedResearching: [SKTexture]
    let seatedThinking: [SKTexture]
    let seatedHandRaising: [SKTexture]
    let seatedSignCalm: SKTexture
    let seatedSignActive: [SKTexture]
    let seatedOverloaded: [SKTexture]
    let seatedCoffee: [SKTexture]
    let seatedSleepingBody: SKTexture

    let deskHandsTyping: [SKTexture]
    let deskSleepingHead: [SKTexture]

    let seatedBack: SKTexture
    let seatedSideRight: [SKTexture]
    let seatedSideLeft: [SKTexture]

    let walkFront: [SKTexture]
    let walkBack: [SKTexture]
    let walkRight: [SKTexture]
    let walkLeft: [SKTexture]
}

enum SecretaryMood: Int, Hashable {
    case calm
    case speaking
    case alert
    case urgent
}

