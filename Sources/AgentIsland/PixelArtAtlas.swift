import AgentIslandCore
import AppKit
import CoreGraphics
import Foundation
import SpriteKit


// MARK: - Singleton Texture Atlas

final class PixelArtAtlas {
    static let shared = PixelArtAtlas()

    var charCache: [CharacterAppearance: CharacterSpriteSet] = [:]
    var portraitCache: [CharacterAppearance: NSImage] = [:]
    var secretaryCache: [Int: NSImage] = [:]
    var desktopPortraitCache: [Int: NSImage] = [:]
    var rugCache: [Int: SKTexture] = [:]
    var floorTexCache: [String: SKTexture] = [:]
    var swarmTableCache: [String: SKTexture] = [:]

    // Static environment textures
    lazy var partitionH: SKTexture = buildPartitionH()
    lazy var partitionV: SKTexture = buildPartitionV()
    lazy var pottedPlant: SKTexture = buildPottedPlant()
    lazy var espressoBar: [SKTexture] = [buildEspressoBar(frame: 0), buildEspressoBar(frame: 1)]
    lazy var loungeSofa: SKTexture = buildLoungeSofa()
    lazy var coffeeTable: SKTexture = buildCoffeeTable()
    lazy var barStool: SKTexture = buildBarStool()
    lazy var waterCooler: SKTexture = buildWaterCooler()

    // Furniture textures
    lazy var chairBackNorth: SKTexture = buildChairBackNorth()
    lazy var chairFrontSouth: SKTexture = buildChairFrontSouth()
    lazy var chairSideRight: SKTexture = buildChairSide(facingRight: true)
    lazy var chairSideLeft: SKTexture = buildChairSide(facingRight: false)
    lazy var soloDeskFrames: [SKTexture] = [
        buildSoloDesk(screenFrame: 0),
        buildSoloDesk(screenFrame: 1),
        buildSoloDesk(screenFrame: 2),
    ]
    lazy var swarmTableFrames: [SKTexture] = [
        buildSwarmTable(hubFrame: 0),
        buildSwarmTable(hubFrame: 1),
    ]
    lazy var paperStackNormal: SKTexture = buildPaperStack(highAlert: false)
    lazy var paperStackHigh: SKTexture = buildPaperStack(highAlert: true)

    // Floating pixel badges & rings
    lazy var hoverFootRing: SKTexture = buildHoverFootRing()
    lazy var activeRingWorking: SKTexture = buildStatusRing(ringColor: 0x20D98BFF, fillColor: 0x20D98B2A)
    lazy var activeRingAlert: SKTexture = buildStatusRing(ringColor: 0xFF4757FF, fillColor: 0xFF47573C)
    lazy var activeRingUnread: SKTexture = buildStatusRing(ringColor: 0x38BDF8FF, fillColor: 0x38BDF82A)
    lazy var activeRingWaiting: SKTexture = buildStatusRing(ringColor: 0x22D3EEFF, fillColor: 0x22D3EE24)
    lazy var activeRingCodex: SKTexture = buildStatusRing(ringColor: 0xA855F7FF, fillColor: 0x34F5C53A)
    lazy var desktopRigFrames: [SKTexture] = [
        buildDesktopRigCanvas(state: 0).makeTexture(),
        buildDesktopRigCanvas(state: 1).makeTexture(),
        buildDesktopRigCanvas(state: 2).makeTexture(),
        buildDesktopRigCanvas(state: 3).makeTexture(),
        buildDesktopRigCanvas(state: 4).makeTexture(),
    ]
    lazy var walkShadow: SKTexture = buildWalkShadow()
    lazy var badgeZzz: [SKTexture] = [buildBadgeZzz(frame: 0), buildBadgeZzz(frame: 1)]
    lazy var badgeBlueSign: SKTexture = buildBadgeBlueSign()
    lazy var badgeRedSign: SKTexture = buildBadgeRedSign()
    lazy var badgeFlameWarn: [SKTexture] = [buildBadgeFlame(frame: 0), buildBadgeFlame(frame: 1)]
    lazy var badgeBgWait: SKTexture = buildBadgeBgWait()
    lazy var badgeCodex: [SKTexture] = [buildBadgeCodex(frame: 0), buildBadgeCodex(frame: 1)]
    lazy var codexOrbFrames: [SKTexture] = [buildCodexOrb(frame: 0), buildCodexOrb(frame: 1)]
    lazy var secretaryIdle: SKTexture = buildSecretaryWalkFrame(dir: 0, step: 0)
    lazy var secretaryWalkFront: [SKTexture] = (0..<4).map { buildSecretaryWalkFrame(dir: 0, step: $0) }
    lazy var secretaryWalkBack: [SKTexture] = (0..<4).map { buildSecretaryWalkFrame(dir: 1, step: $0) }
    lazy var secretaryWalkRight: [SKTexture] = (0..<4).map { buildSecretaryWalkFrame(dir: 2, step: $0) }
    lazy var secretaryWalkLeft: [SKTexture] = (0..<4).map { buildSecretaryWalkFrame(dir: 3, step: $0) }

    private init() {}

    func sprites(for worker: WorkerItem) -> (CharacterAppearance, CharacterSpriteSet) {
        let app = CharacterAppearance.from(worker: worker)
        if let existing = charCache[app] {
            return (app, existing)
        }
        let built = buildCharacterSpriteSet(app)
        charCache[app] = built
        return (app, built)
    }

    func portraitImage(for worker: WorkerItem) -> NSImage {
        let app = CharacterAppearance.from(worker: worker)
        if let cached = portraitCache[app] {
            return cached
        }
        let img = buildPortraitImage(app)
        portraitCache[app] = img
        return img
    }

    func secretaryPortrait(mood: SecretaryMood, frame: Int) -> NSImage {
        let f = frame & 1
        let key = (mood.rawValue << 2) | f
        if let cached = secretaryCache[key] {
            return cached
        }
        let img = buildSecretaryPortrait(mood: mood, frame: f)
        secretaryCache[key] = img
        return img
    }

    func swarmTableTexture(artWidth: Int, artHeight: Int, hubFrame: Int) -> SKTexture {
        let f = hubFrame & 1
        let key = "\(artWidth)x\(artHeight)_\(f)"
        if let cached = swarmTableCache[key] {
            return cached
        }
        let tex = buildDynamicSwarmTable(artWidth: artWidth, artHeight: artHeight, hubFrame: f)
        swarmTableCache[key] = tex
        return tex
    }

    func desktopPortraitImage(online: Bool, busy: Bool) -> NSImage {
        let state = !online ? 0 : (busy ? 2 : 1)
        if let cached = desktopPortraitCache[state] {
            return cached
        }
        let img = buildDesktopRigCanvas(state: state).makeNSImage(scale: 2)
        desktopPortraitCache[state] = img
        return img
    }

    func rugTexture(index: Int, artWidth: Int, artHeight: Int) -> SKTexture {
        let key = (index & 0xFF) << 20 | (artWidth & 0x3FF) << 10 | (artHeight & 0x3FF)
        if let cached = rugCache[key] {
            return cached
        }
        let palette = PixelPalette.deptRugs[abs(index) % PixelPalette.deptRugs.count]
        let c = PixelCanvas(width: artWidth, height: artHeight)
        c.rect(2, 2, artWidth - 4, artHeight - 4, palette.0)
        // Subtle calm architectural weave (no busy checkerboard contrast)
        for py in stride(from: 4, to: artHeight - 4, by: 6) {
            for px in stride(from: 4, to: artWidth - 4, by: 6) {
                c.set(px, py, palette.1)
            }
        }
        // Clean calm matte border
        c.hline(1, 1, artWidth - 2, palette.2)
        c.hline(1, artHeight - 2, artWidth - 2, palette.2)
        c.vline(1, 1, artHeight - 2, palette.2)
        c.vline(artWidth - 2, 1, artHeight - 2, palette.2)
        let tex = c.makeTexture()
        rugCache[key] = tex
        return tex
    }

    func floorTexture(artWidth: Int, artHeight: Int, corridorY0: Int, corridorY1: Int) -> SKTexture {
        let key = "\(artWidth)x\(artHeight)_\(corridorY0)_\(corridorY1)"
        if let cached = floorTexCache[key] {
            return cached
        }
        let c = PixelCanvas(width: artWidth, height: artHeight, fill: PixelPalette.oakMid)
        // Staggered oak floorboards
        let plankH = 6
        let plankW = 18
        for row in 0..<(artHeight / plankH + 1) {
            let y0 = row * plankH
            let offset = (row % 2) * (plankW / 2)
            let tones = [PixelPalette.oakLight, PixelPalette.oakMid, PixelPalette.oakDark]
            for col in -1..<(artWidth / plankW + 2) {
                let x0 = col * plankW + offset
                let tone = tones[abs(row * 7 + col * 3) % tones.count]
                c.rect(x0, y0, plankW - 1, plankH - 1, tone)
                c.vline(x0 + plankW - 1, y0, plankH, PixelPalette.oakSeam)
            }
            c.hline(0, y0 + plankH - 1, artWidth, PixelPalette.oakSeam)
        }
        // Central corridor calm slate-stone runner with champagne edge trims
        let ch = corridorY1 - corridorY0
        if ch > 4 {
            c.rect(0, corridorY0, artWidth, ch, PixelPalette.corridorMid)
            for ry in stride(from: corridorY0 + 3, to: corridorY1 - 2, by: 4) {
                c.hline(0, ry, artWidth, PixelPalette.corridorDark)
            }
            c.hline(0, corridorY0, artWidth, PixelPalette.brassTrim)
            c.hline(0, corridorY1 - 1, artWidth, PixelPalette.brassTrim)
            c.hline(0, corridorY0 + 2, artWidth, PixelPalette.corridorLine)
            c.hline(0, corridorY1 - 3, artWidth, PixelPalette.corridorLine)
        }
        let tex = c.makeTexture()
        floorTexCache[key] = tex
        return tex
    }

    // MARK: - Environment & Furniture Builders

    func buildPartitionH() -> SKTexture {
        let c = PixelCanvas(width: 32, height: 10)
        c.rect(1, 2, 30, 5, 0x7AB8DB55) // translucent glass
        c.hline(3, 3, 4, 0xD8F1FF88)
        c.hline(17, 4, 5, 0xD8F1FF88)
        c.rect(0, 6, 32, 3, PixelPalette.walnutFront)
        c.hline(0, 6, 32, PixelPalette.walnutHi)
        c.hline(0, 9, 32, PixelPalette.ink)
        return c.makeTexture()
    }

    func buildPartitionV() -> SKTexture {
        let c = PixelCanvas(width: 6, height: 32)
        c.rect(1, 1, 4, 30, 0x7AB8DB55)
        c.vline(2, 4, 5, 0xD8F1FF88)
        c.vline(2, 16, 6, 0xD8F1FF88)
        c.vline(0, 0, 32, PixelPalette.walnutDark)
        c.vline(5, 0, 32, PixelPalette.walnutDark)
        c.rect(0, 0, 6, 2, PixelPalette.walnutHi)
        c.rect(0, 30, 6, 2, PixelPalette.walnutFront)
        return c.makeTexture()
    }

    func buildPottedPlant() -> SKTexture {
        let c = PixelCanvas(width: 16, height: 22)
        c.ellipse(8, 19, 5, 2, PixelPalette.softShadow)
        // Leaves
        c.ellipse(8, 7, 5, 4, 0x2F6E49FF)
        c.ellipse(5, 8, 3, 3, 0x3D8A5BFF)
        c.ellipse(11, 8, 3, 3, 0x4CA36BFF)
        c.ellipse(8, 4, 3, 2, 0x5EC27DFF)
        // Ceramic pot
        c.rect(5, 12, 6, 6, 0xC97A54FF)
        c.rect(4, 11, 8, 2, 0xDF8F66FF)
        c.hline(5, 18, 6, 0x9E5A3AFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildEspressoBar(frame: Int) -> SKTexture {
        let c = PixelCanvas(width: 48, height: 26)
        c.rect(2, 16, 44, 8, PixelPalette.softShadow)
        // Walnut counter
        c.rect(2, 8, 44, 10, PixelPalette.walnutTop)
        c.hline(2, 8, 44, PixelPalette.walnutHi)
        c.rect(2, 17, 44, 6, PixelPalette.walnutFront)
        // Marble espresso bar top
        c.rect(3, 9, 42, 7, 0xD7D3CAFF)
        // Espresso machine
        c.rect(8, 3, 12, 8, PixelPalette.metalMid)
        c.rect(9, 4, 10, 3, PixelPalette.metalHi)
        c.rect(10, 8, 8, 3, 0x262B36FF)
        c.set(17, 5, PixelPalette.codeGreen)
        // Tiny cups
        c.rect(24, 9, 3, 3, 0xF5EFE6FF)
        c.rect(29, 9, 3, 3, 0xE6A96EFF)
        // Pastry dome
        c.rect(35, 7, 7, 4, 0xA8D5EE88)
        c.rect(37, 9, 3, 2, 0xD48A4AFF)
        // Rising steam pixels
        let sy = frame == 0 ? 1 : 0
        c.set(13, 1 + sy, 0xFFFFFFBB)
        c.set(14, 0 + sy, 0xFFFFFF77)
        c.set(25, 6 + sy, 0xFFFFFFAA)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildLoungeSofa() -> SKTexture {
        let c = PixelCanvas(width: 44, height: 22)
        c.rect(3, 15, 38, 6, PixelPalette.softShadow)
        // Deep sage/slate velvet sofa
        c.rect(3, 4, 38, 12, 0x3D615BFF)
        c.rect(4, 3, 36, 4, 0x4F7B73FF) // backrest
        c.rect(3, 6, 5, 11, 0x4F7B73FF) // left arm
        c.rect(36, 6, 5, 11, 0x4F7B73FF) // right arm
        c.rect(8, 8, 28, 7, 0x4A736CFF) // seat cushions
        c.vline(22, 8, 7, 0x2E4B46FF)
        // Accent cushions
        c.rect(9, 6, 5, 4, 0xD99B5EFF)
        c.rect(30, 6, 5, 4, 0x72A6C4FF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildWaterCooler() -> SKTexture {
        let c = PixelCanvas(width: 12, height: 22)
        c.ellipse(6, 19, 4, 2, PixelPalette.softShadow)
        // Blue water jug
        c.rect(3, 2, 6, 7, 0x62C8EDFF)
        c.rect(4, 3, 2, 4, 0xA8E7FAFF)
        // White body
        c.rect(2, 9, 8, 10, 0xDCE3EBFF)
        c.set(4, 12, 0x4086C4FF)
        c.set(7, 12, 0xDE665BFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildChairBackNorth() -> SKTexture {
        let c = PixelCanvas(width: 16, height: 12)
        c.rect(4, 2, 8, 7, 0x505B70FF)
        c.rect(5, 3, 6, 4, 0x63708AFF)
        c.hline(5, 2, 6, 0x7987A3FF)
        c.rect(3, 7, 2, 3, PixelPalette.metalDark)
        c.rect(11, 7, 2, 3, PixelPalette.metalDark)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildChairFrontSouth() -> SKTexture {
        let c = PixelCanvas(width: 16, height: 10)
        c.rect(4, 2, 8, 5, 0x505B70FF)
        c.rect(5, 3, 6, 3, 0x63708AFF)
        c.rect(6, 7, 4, 2, PixelPalette.metalDark)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildCoffeeTable() -> SKTexture {
        let c = PixelCanvas(width: 24, height: 14)
        c.rect(2, 9, 20, 4, PixelPalette.softShadow)
        c.rect(2, 3, 20, 7, PixelPalette.walnutTop)
        c.hline(3, 3, 18, PixelPalette.walnutHi)
        c.rect(2, 9, 20, 2, PixelPalette.walnutFront)
        c.rect(6, 5, 4, 3, 0xEAE6DCFF) // magazine
        c.rect(14, 5, 3, 3, 0xF5ECE0FF) // mug
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildBarStool() -> SKTexture {
        let c = PixelCanvas(width: 10, height: 12)
        c.ellipse(5, 4, 3, 2, PixelPalette.walnutHi)
        c.rect(4, 6, 2, 4, PixelPalette.metalMid)
        c.hline(3, 10, 4, PixelPalette.metalDark)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildChairSide(facingRight: Bool) -> SKTexture {
        let c = PixelCanvas(width: 12, height: 16)
        if facingRight {
            c.rect(2, 3, 3, 9, 0x63708AFF)
            c.rect(3, 10, 6, 3, 0x505B70FF)
        } else {
            c.rect(7, 3, 3, 9, 0x63708AFF)
            c.rect(3, 10, 6, 3, 0x505B70FF)
        }
        c.rect(5, 13, 2, 2, PixelPalette.metalDark)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildSoloDesk(screenFrame: Int) -> SKTexture {
        let w = 44
        let h = 24
        let c = PixelCanvas(width: w, height: h)
        c.rect(2, 18, 40, 5, PixelPalette.softShadow)

        // Light natural oak tabletop
        c.rect(2, 3, 40, 14, PixelPalette.walnutTop)
        c.hline(3, 3, 38, PixelPalette.walnutHi)
        c.rect(2, 16, 40, 4, PixelPalette.walnutFront)
        // Steel legs
        c.rect(3, 19, 2, 3, PixelPalette.metalDark)
        c.rect(39, 19, 2, 3, PixelPalette.metalDark)

        // Light slate-cream desk blotter mat on center-left (leaves crisp bright pad for hands / sleeping head)
        c.rect(10, 6, 15, 8, 0xDDE3ECFF)
        c.hline(10, 6, 15, 0xEEF2F7FF)

        // Warm brass desk lamp on left edge
        c.rect(4, 4, 4, 2, PixelPalette.lampBrass)
        c.rect(5, 6, 2, 4, 0x8F6B2AFF)
        c.ellipse(7, 10, 3, 2, PixelPalette.lampGlow)

        // Dark slim keyboard on bright blotter facing north employee
        c.rect(13, 7, 9, 2, 0x556075FF)
        c.rect(23, 7, 2, 2, 0x7A879EFF)

        // Angled glowing iMac/Studio Display on right side of desk so screen is clearly readable!
        c.rect(27, 4, 12, 9, PixelPalette.metalMid)
        c.rect(28, 5, 10, 7, screenFrame == 0 ? PixelPalette.screenOff : PixelPalette.screenBg)
        c.rect(31, 13, 4, 2, PixelPalette.metalHi)
        if screenFrame > 0 {
            let offset = screenFrame == 1 ? 0 : 1
            c.hline(29, 6, 6, PixelPalette.codeCyan)
            c.hline(30 + offset, 8, 5, PixelPalette.codeGreen)
            c.hline(29, 10, 7 - offset, PixelPalette.codeAmber)
        } else {
            c.set(32, 8, 0x354B6EFF)
        }

        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildDynamicSwarmTable(artWidth: Int, artHeight: Int, hubFrame: Int) -> SKTexture {
        let w = max(56, artWidth)
        let h = max(34, artHeight)
        let c = PixelCanvas(width: w, height: h)
        let tableX = 4
        let tableW = w - 8
        let tableH = max(20, h - 14)

        c.rect(tableX, 4 + tableH - 1, tableW, 8, PixelPalette.softShadow)
        c.rect(tableX, 4, tableW, tableH, PixelPalette.walnutTop)
        c.rect(tableX + 2, 3, tableW - 4, 1, PixelPalette.walnutHi)
        c.rect(tableX, 4 + tableH - 2, tableW, 6, PixelPalette.walnutFront)
        c.rect(tableX + 2, 4 + tableH + 3, 4, 4, PixelPalette.metalDark)
        c.rect(tableX + tableW - 6, 4 + tableH + 3, 4, 4, PixelPalette.metalDark)

        // Frosted ice-slate center inlay so staff heads & outfits pop cleanly
        let padX = 10
        let padY = 8
        let inW = max(20, w - 20)
        let inH = max(12, tableH - 8)
        c.rect(padX, padY, inW, inH, 0xC6D2E0FF)
        c.hline(padX + 1, padY, inW - 2, 0xDEE7F2FF)

        // Central glowing Swarm Sync Hub Puck
        let hubGlow: UInt32 = hubFrame == 0 ? 0x18B8E8FF : 0x20D48CFF
        let cx = w / 2
        let cy = padY + inH / 2
        c.ellipse(cx, cy, 4, 3, 0x3D4B63FF)
        c.ellipse(cx, cy, 2, 1, hubGlow)

        // Laptops placed neatly near edges without hitting center hub
        let lx1 = padX + 5
        let lx2 = padX + inW - 12
        let lyTop = padY + 2
        let lyBot = padY + inH - 6
        let laptopCoords = [(lx1, lyTop), (lx2, lyTop), (lx1, lyBot), (lx2, lyBot)]
        for (idx, (lx, ly)) in laptopCoords.enumerated() {
            c.rect(lx, ly, 7, 4, PixelPalette.metalDark)
            c.rect(lx + 1, ly + 1, 5, 2, (idx + hubFrame) % 2 == 0 ? PixelPalette.codeCyan : PixelPalette.codeGreen)
        }

        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildSwarmTable(hubFrame: Int) -> SKTexture {
        buildDynamicSwarmTable(artWidth: 76, artHeight: 44, hubFrame: hubFrame)
    }

    func buildPaperStack(highAlert: Bool) -> SKTexture {
        let c = PixelCanvas(width: 12, height: highAlert ? 16 : 12)
        let baseY = highAlert ? 13 : 9
        let layers = highAlert ? 4 : 2
        for i in 0..<layers {
            let py = baseY - i * 3
            c.rect(2 + (i % 2), py - 2, 7, 3, 0xEAE6DCFF)
            c.hline(3 + (i % 2), py, 5, 0xC2BCB0FF)
        }
        if highAlert {
            c.rect(5, 2, 4, 3, 0xF5645BFF) // red warning sticky flag
        }
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    // MARK: - Badges & Foot Indicators

    func buildHoverFootRing() -> SKTexture {
        return buildStatusRing(ringColor: 0x1CB8E8FF, fillColor: 0x38D6FF38)
    }

    func buildStatusRing(ringColor: UInt32, fillColor: UInt32) -> SKTexture {
        let c = PixelCanvas(width: 24, height: 11)
        for y in 0..<11 {
            for x in 0..<24 {
                let dx = Double(x - 12) / 10.5
                let dy = Double(y - 5) / 4.2
                let d = dx * dx + dy * dy
                if d >= 0.62 && d <= 1.04 {
                    c.set(x, y, ringColor)
                } else if d < 0.62 {
                    c.set(x, y, fillColor)
                }
            }
        }
        return c.makeTexture()
    }

    func buildWalkShadow() -> SKTexture {
        let c = PixelCanvas(width: 14, height: 6)
        c.ellipse(7, 3, 5, 2, 0x1619264D)
        return c.makeTexture()
    }

    func buildBadgeZzz(frame: Int) -> SKTexture {
        let c = PixelCanvas(width: 12, height: 12)
        let col: UInt32 = 0x9AD8FFFF
        let dy = frame == 0 ? 1 : 0
        // Large Z
        c.hline(2, 4 + dy, 4, col)
        c.set(4, 5 + dy, col); c.set(3, 6 + dy, col)
        c.hline(2, 7 + dy, 4, col)
        // Small z
        c.hline(7, 2 - dy, 3, 0xCBEBFFFF)
        c.set(8, 3 - dy, 0xCBEBFFFF)
        c.hline(7, 4 - dy, 3, 0xCBEBFFFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildBadgeFlame(frame: Int) -> SKTexture {
        let c = PixelCanvas(width: 10, height: 12)
        // Vivid pure orange flame (never red, reserved exclusively for 待回复)
        c.rect(3, 4, 4, 6, 0xFF8C1AFF)
        c.rect(2, 6, 6, 3, 0xFF8C1AFF)
        c.rect(4, 6, 2, 3, 0xFFE885FF)
        if frame == 0 {
            c.rect(4, 2, 2, 2, 0xFFB347FF)
        } else {
            c.rect(5, 1, 2, 3, 0xFFB347FF)
        }
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildBadgeBgWait() -> SKTexture {
        let c = PixelCanvas(width: 10, height: 10)
        // Crisp cyan pixel gear/clock badge for unified 后台/等待 state
        let cyan: UInt32 = 0x38E8FFFF
        let core: UInt32 = 0xE0FCFFFF
        c.rect(3, 3, 4, 4, cyan)
        c.set(4, 2, cyan); c.set(5, 2, cyan)
        c.set(4, 7, cyan); c.set(5, 7, cyan)
        c.set(2, 4, cyan); c.set(2, 5, cyan)
        c.set(7, 4, cyan); c.set(7, 5, cyan)
        c.rect(4, 4, 2, 2, core)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildBadgeCodex(frame: Int) -> SKTexture {
        let c = PixelCanvas(width: 18, height: 12)
        // Obsidian pill chip with neon mint/violet CX glyph
        c.rect(2, 2, 14, 8, 0x151424FF)
        c.hline(2, 1, 14, frame == 0 ? 0x34F5C5FF : 0xA855F7FF)
        c.hline(2, 10, 14, frame == 0 ? 0xA855F7FF : 0x34F5C5FF)

        let mint: UInt32 = 0x52FFC8FF
        // Letter 'C' (x = 4..7, y = 4..8)
        c.hline(4, 4, 3, mint); c.hline(4, 8, 3, mint)
        c.vline(4, 4, 5, mint)
        // Letter 'X' (x = 9..13, y = 4..8)
        c.set(9, 4, mint); c.set(13, 4, mint)
        c.set(10, 5, mint); c.set(12, 5, mint)
        c.set(11, 6, 0xE2C4FFFF)
        c.set(10, 7, mint); c.set(12, 7, mint)
        c.set(9, 8, mint); c.set(13, 8, mint)

        // Link dot
        c.set(14, 3, frame == 0 ? 0xFFFFFFFF : 0xC084FCFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildBadgeBlueSign() -> SKTexture {
        // 14x14 little sky-blue completion paddle sign with white checkmark
        let c = PixelCanvas(width: 14, height: 14)
        c.rect(6, 10, 2, 3, PixelPalette.walnutHi)
        c.rect(2, 2, 10, 8, 0x0EA5E9FF)
        c.hline(3, 2, 8, 0x7DD3FCFF)
        c.hline(3, 9, 8, 0x0369A1FF)
        // White checkmark
        c.set(4, 6, 0xFFFFFFFF)
        c.set(5, 7, 0xFFFFFFFF)
        c.set(6, 6, 0xFFFFFFFF)
        c.set(7, 5, 0xFFFFFFFF)
        c.set(8, 4, 0xFFFFFFFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildBadgeRedSign() -> SKTexture {
        // 14x14 prominent crimson-red reply-needed paddle sign with white !
        let c = PixelCanvas(width: 14, height: 14)
        c.rect(6, 10, 2, 3, PixelPalette.walnutHi)
        c.rect(2, 2, 10, 8, 0xF43F5EFF)
        c.hline(3, 2, 8, 0xFDA4AFFF)
        c.hline(3, 9, 8, 0xBE123CFF)
        // Bold white !
        c.rect(6, 3, 2, 3, 0xFFFFFFFF)
        c.rect(6, 7, 2, 2, 0xFFFFFFFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildCodexOrb(frame: Int) -> SKTexture {
        let c = PixelCanvas(width: 12, height: 12)
        // Translucent violet-mint aura + holographic terminal core
        c.ellipse(6, 6, 5, 5, frame == 0 ? 0xA855F73C : 0x34F5C544)
        c.rect(3, 3, 6, 6, 0x1D1936FF)
        c.rect(4, 4, 4, 4, frame == 0 ? 0xA855F7FF : 0x7C3AEDFF)
        c.set(5, 5, 0x52FFC8FF)
        c.set(6, 5, 0x52FFC8FF)
        c.set(5, 6, 0xFFFFFFFF)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildDesktopRigCanvas(state: Int) -> PixelCanvas {
        // 36x28 pixel art desktop desk: left monitor + right tempered-glass tower with optional GPU rig
        let c = PixelCanvas(width: 36, height: 28)
        c.rect(2, 22, 32, 4, PixelPalette.softShadow)

        // Compact light-oak desk surface for PC workstation
        c.rect(2, 16, 32, 7, PixelPalette.walnutTop)
        c.hline(3, 16, 30, PixelPalette.walnutHi)
        c.rect(2, 22, 32, 3, PixelPalette.walnutFront)
        c.rect(3, 24, 2, 3, PixelPalette.metalDark)
        c.rect(31, 24, 2, 3, PixelPalette.metalDark)

        // Wide Monitor on left (x = 4..18, y = 4..15)
        c.rect(4, 5, 15, 10, PixelPalette.metalDark)
        c.rect(5, 6, 13, 8, state == 0 ? 0x12151EFF : 0x0E1726FF)
        c.rect(10, 15, 3, 2, PixelPalette.metalMid)
        c.hline(8, 17, 7, PixelPalette.metalMid)
        if state == 0 {
            c.set(16, 13, 0x8A94A6FF) // standby LED
        } else if state == 1 {
            // Calm idle telemetry bars
            c.hline(6, 8, 6, PixelPalette.codeCyan)
            c.rect(6, 11, 2, 2, PixelPalette.codeGreen)
            c.rect(9, 10, 2, 3, PixelPalette.codeCyan)
            c.rect(12, 11, 2, 2, PixelPalette.codeGreen)
        } else if state == 2 {
            // Active running waveform A
            c.rect(6, 9, 2, 4, 0x38D6FFFF)
            c.rect(9, 7, 2, 6, 0x3EE59BFF)
            c.rect(12, 8, 2, 5, 0xFFA73BFF)
            c.rect(15, 10, 2, 3, 0x38D6FFFF)
        } else if state == 3 {
            // Active running waveform B (animated shift)
            c.rect(6, 7, 2, 6, 0x52FFC8FF)
            c.rect(9, 9, 2, 4, 0x38D6FFFF)
            c.rect(12, 7, 2, 6, 0x3EE59BFF)
            c.rect(15, 8, 2, 5, 0xFFA73BFF)
        } else {
            // High GPU utilization surge chart (state 4)
            c.rect(6, 7, 2, 6, 0xFF7A45FF)
            c.rect(9, 6, 2, 7, 0xF54E52FF)
            c.rect(12, 7, 2, 6, 0xFFA73BFF)
            c.rect(15, 8, 2, 5, 0x52FFC8FF)
        }
        // Keyboard in front of monitor
        c.rect(6, 19, 10, 2, 0x556075FF)

        // Sleek ATX Tower on right (x = 22..32, y = 2..19) with tempered glass window
        c.rect(22, 2, 10, 17, 0x262E3DFF)
        c.hline(23, 2, 8, 0x4E5B73FF)
        c.rect(23, 4, 8, 13, 0x141A24FF)
        // Top CPU cooler block with subtle spinning fan shimmer when running
        c.rect(24, 5, 4, 3, 0x3D4B63FF)
        if state > 0 {
            let fanA: UInt32 = (state == 3) ? 0xA8F5FFFF : 0x70D6FFFF
            let fanB: UInt32 = (state == 2) ? 0x52FFC8FF : 0x38BDF8FF
            c.set(25, 6, fanA)
            c.set(26, 6, fanB)
        }
        // Prominent horizontal AMD Radeon optional GPU rig inside tempered glass!
        let gpuAccent: UInt32 = state == 0 ? 0x485263FF
            : (state == 4 ? 0xFF5D4DFF
               : (state == 3 ? 0x38BDF8FF
                  : (state == 2 ? 0xFFA73BFF : 0x2CE69BFF)))
        let gpuGlow: UInt32 = state == 0 ? 0x323A47FF
            : (state >= 3 ? 0xFFAE42FF : 0x5EEAD4FF)
        c.rect(23, 10, 8, 3, 0x323B4DFF)
        c.hline(24, 11, 6, gpuAccent)
        if state == 2 {
            c.set(25, 11, 0xFFF2AAFF); c.set(26, 11, 0xFFF2AAFF)
        } else if state == 3 {
            c.set(27, 11, 0x52FFC8FF); c.set(28, 11, 0x52FFC8FF)
        }
        c.set(24, 10, gpuGlow); c.set(29, 10, gpuGlow)
        // Power LED & exhaust fan tint
        c.set(30, 3, state == 0 ? 0xE06C65FF : (state >= 2 ? 0x52FFC8FF : 0x34F5A8FF))
        if state == 4 {
            c.hline(24, 15, 6, 0xFF784588)
        } else if state >= 2 {
            c.hline(24 + (state & 1), 15, 5, 0x38D6FFAA)
        } else if state == 1 {
            c.hline(24, 15, 6, 0x38D6FF55)
        }

        c.addOutline(PixelPalette.ink)
        return c
    }

    /// Releases cached procedural textures when the Pixel Office window is closed or disabled,
    /// reclaiming GPU/RAM memory cleanly while in Pure Quota Mode.
    func releaseNonEssentialTextures() {
        charCache.removeAll()
        portraitCache.removeAll()
        secretaryCache.removeAll()
        desktopPortraitCache.removeAll()
        rugCache.removeAll()
        floorTexCache.removeAll()
        swarmTableCache.removeAll()
    }

}
