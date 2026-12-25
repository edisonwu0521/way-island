import AgentIslandCore
import AppKit
import CoreGraphics
import Foundation
import SpriteKit


extension PixelArtAtlas {
    // MARK: - Character Drawing Engine (16x22 art px)

    func drawHeadFront(
        on c: PixelCanvas,
        app: CharacterAppearance,
        xOff: Int,
        yOff: Int,
        eyesClosed: Bool,
        wideEyes: Bool = false,
        lookingUp: Bool = false,
        sweatDrop: Bool = false,
        backView: Bool = false
    ) {
        let skin = PixelPalette.skins[app.skinIndex]
        let hair = PixelPalette.hairs[app.hairColorIndex]

        // Head base (8x8 rounded block centered around x=8+xOff, y=3..11+yOff)
        let hx = 4 + xOff
        let hy = 3 + yOff
        if backView {
            c.rect(hx, hy, 8, 8, hair.0)
            c.rect(hx + 1, hy - 1, 6, 2, hair.0)
            c.hline(hx + 2, hy + 1, 4, hair.2)
            c.hline(hx + 1, hy + 6, 6, hair.1)
        } else {
            // Face
            c.rect(hx, hy + 1, 8, 7, skin.0)
            c.hline(hx + 1, hy + 7, 6, skin.1) // chin shading
            // Subtle blush cheeks
            c.set(hx + 1, hy + 5, 0xEDA09599)
            c.set(hx + 6, hy + 5, 0xEDA09599)

            // Eyes
            let eyeY = hy + (lookingUp ? 3 : 4)
            if eyesClosed {
                c.hline(hx + 1, eyeY + 1, 2, PixelPalette.ink)
                c.hline(hx + 5, eyeY + 1, 2, PixelPalette.ink)
            } else if wideEyes {
                c.rect(hx + 1, eyeY, 2, 2, 0xFFFFFFFF)
                c.set(hx + 2, eyeY + 1, PixelPalette.ink)
                c.rect(hx + 5, eyeY, 2, 2, 0xFFFFFFFF)
                c.set(hx + 5, eyeY + 1, PixelPalette.ink)
            } else {
                c.rect(hx + 2, eyeY, 1, 2, PixelPalette.ink)
                c.rect(hx + 5, eyeY, 1, 2, PixelPalette.ink)
            }

            // Hairstyles (front + top)
            switch app.hairStyle {
            case 0: // Neat short
                c.rect(hx, hy - 1, 8, 3, hair.0)
                c.hline(hx + 1, hy, 5, hair.2)
                c.set(hx, hy + 2, hair.1); c.set(hx + 7, hy + 2, hair.1)
            case 1: // Side part
                c.rect(hx, hy - 1, 8, 3, hair.0)
                c.rect(hx, hy + 2, 2, 2, hair.0)
                c.hline(hx + 2, hy, 5, hair.2)
                c.set(hx + 7, hy + 2, hair.1)
            case 2: // Bob
                c.rect(hx - 1, hy - 1, 10, 3, hair.0)
                c.vline(hx - 1, hy + 2, 6, hair.0)
                c.vline(hx + 8, hy + 2, 6, hair.1)
                c.hline(hx + 1, hy, 6, hair.2)
            case 3: // Fluffy curls
                c.rect(hx - 1, hy - 2, 10, 4, hair.0)
                c.set(hx - 1, hy + 2, hair.1); c.set(hx + 8, hy + 2, hair.1)
                c.set(hx + 1, hy - 1, hair.2); c.set(hx + 5, hy - 1, hair.2)
            case 4: // Top bun
                c.rect(hx + 2, hy - 3, 4, 2, hair.1)
                c.rect(hx, hy - 1, 8, 3, hair.0)
                c.hline(hx + 1, hy, 6, hair.2)
            default: // Spiky
                c.rect(hx, hy, 8, 2, hair.0)
                c.set(hx + 1, hy - 2, hair.0); c.set(hx + 3, hy - 2, hair.2)
                c.set(hx + 5, hy - 2, hair.0); c.set(hx + 7, hy - 1, hair.1)
            }

            // Permanent Role Head Accessories (keeps identity obvious!)
            if app.outfitKey == "theorist" && !eyesClosed {
                // Crisp cyan pixel spectacles
                c.hline(hx + 1, hy + 4, 2, 0x8CE3FAFF)
                c.hline(hx + 5, hy + 4, 2, 0x8CE3FAFF)
                c.hline(hx + 3, hy + 4, 2, PixelPalette.metalMid)
            }
            if app.outfitKey == "coordinator" {
                // Silver headset earcup + mic boom
                c.rect(hx - 1, hy + 3, 2, 3, PixelPalette.metalHi)
                c.set(hx + 1, hy + 6, PixelPalette.metalMid)
                c.set(hx + 2, hy + 6, 0x62E2FFFF)
            }
            if sweatDrop {
                c.rect(hx + 7, hy + 2, 2, 2, 0x8CE8FFFF)
            }
        }
    }

    func drawTorsoFront(on c: PixelCanvas, app: CharacterAppearance, xOff: Int, yOff: Int, backView: Bool = false) {
        let out = PixelPalette.outfitColors(app.outfitKey)
        let tx = 4 + xOff
        let ty = 11 + yOff
        c.rect(tx, ty, 8, 6, out.top)
        c.hline(tx, ty + 5, 8, out.shade)
        if !backView {
            // Collar / role detail
            c.rect(tx + 3, ty, 2, 1, 0xEAEFF5FF)
            if app.outfitKey == "coder" {
                c.set(tx + 2, ty + 1, out.accent); c.set(tx + 5, ty + 1, out.accent)
            } else if app.outfitKey == "coordinator" {
                c.rect(tx + 5, ty + 2, 2, 2, out.accent)
            } else if app.outfitKey == "producer" {
                c.hline(tx + 1, ty, 6, out.accent)
            }
        } else if app.outfitKey == "coder" {
            // Hoodie hood on back
            c.rect(tx + 1, ty, 6, 2, out.shade)
        }
    }

    func drawSeatedCharacter(
        app: CharacterAppearance,
        bobY: Int = 0,
        eyesClosed: Bool = false,
        wideEyes: Bool = false,
        lookingUp: Bool = false,
        sweatDrop: Bool = false,
        raiseRightArm: Bool = false,
        handToChin: Bool = false,
        holdingCoffee: Bool = false,
        coffeeSteamPhase: Int = 0,
        holdingMagnifier: Bool = false,
        sleepingBodyOnly: Bool = false
    ) -> SKTexture {
        let c = PixelCanvas(width: 16, height: 22)
        let out = PixelPalette.outfitColors(app.outfitKey)
        let skin = PixelPalette.skins[app.skinIndex]
        let hair = PixelPalette.hairs[app.hairColorIndex]

        if sleepingBodyOnly {
            // Slumped shoulders behind desk — NO head here (head renders on desk surface!)
            c.rect(4, 13, 8, 7, out.top)
            c.hline(4, 13, 8, out.shade)
            c.hline(5, 12, 6, hair.1)
            c.addOutline(PixelPalette.ink)
            return c.makeTexture()
        }

        // Legs stub (mostly tucked behind desk)
        c.rect(5, 17, 6, 3, out.pants)

        // Torso
        drawTorsoFront(on: c, app: app, xOff: 0, yOff: bobY)

        // Arms
        if raiseRightArm {
            // Left arm down, right arm raised high!
            c.rect(3, 11 + bobY, 1, 5, out.shade)
            c.set(3, 16 + bobY, skin.0)
            c.rect(12, 5 + bobY, 2, 7, out.top)
            c.rect(12, 3 + bobY, 2, 2, skin.0)
        } else if handToChin {
            c.rect(3, 11 + bobY, 1, 5, out.shade)
            c.set(3, 16 + bobY, skin.0)
            c.rect(11, 10 + bobY, 2, 4, out.top)
            c.rect(9, 10 + bobY, 2, 2, skin.0)
        } else if holdingCoffee {
            c.rect(3, 11 + bobY, 1, 5, out.shade)
            c.rect(12, 11 + bobY, 1, 5, out.shade)
            c.rect(6, 13 + bobY, 4, 3, 0xF5ECE0FF) // mug
            c.hline(7, 13 + bobY, 2, 0x6E442BFF)
            c.set(7 + (coffeeSteamPhase & 1), 11 + bobY, 0xFFFFFFCC)
        } else if holdingMagnifier {
            c.rect(3, 11 + bobY, 1, 5, out.shade)
            c.rect(12, 10 + bobY, 2, 4, out.top)
            c.rect(11, 7 + bobY, 3, 3, 0x80E3FFFF)
            c.set(12, 8 + bobY, 0xE6FAFFFF)
        } else {
            c.rect(3, 11 + bobY, 1, 5, out.shade)
            c.rect(12, 11 + bobY, 1, 5, out.shade)
        }

        // Head
        drawHeadFront(
            on: c,
            app: app,
            xOff: 0,
            yOff: bobY,
            eyesClosed: eyesClosed,
            wideEyes: wideEyes,
            lookingUp: lookingUp,
            sweatDrop: sweatDrop
        )

        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildDeskHandsTyping(app: CharacterAppearance, phase: Int) -> SKTexture {
        let c = PixelCanvas(width: 16, height: 10)
        let skin = PixelPalette.skins[app.skinIndex]
        let out = PixelPalette.outfitColors(app.outfitKey)
        let dyL = phase == 0 ? 0 : 1
        let dyR = phase == 0 ? 1 : 0
        c.rect(3, 4 + dyL, 2, 2, out.top)
        c.rect(4, 2 + dyL, 2, 2, skin.0)
        c.rect(11, 4 + dyR, 2, 2, out.top)
        c.rect(10, 2 + dyR, 2, 2, skin.0)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildDeskSleepingHead(app: CharacterAppearance, phase: Int) -> SKTexture {
        let c = PixelCanvas(width: 16, height: 12)
        let skin = PixelPalette.skins[app.skinIndex]
        let out = PixelPalette.outfitColors(app.outfitKey)
        let hair = PixelPalette.hairs[app.hairColorIndex]
        let dy = phase == 0 ? 0 : 1

        // Crossed pillow sleeves resting on desk
        c.rect(2, 7 + dy, 12, 3, out.top)
        c.hline(3, 9 + dy, 10, out.shade)

        // Head lying flat on crossed arms (1-to-1 same hair + skin as awake self)
        c.rect(4, 2 + dy, 8, 6, skin.0)
        c.rect(4, 2 + dy, 8, 3, hair.0)
        c.hline(5, 2 + dy, 5, hair.2)
        // Closed peaceful eyes
        c.hline(5, 6 + dy, 2, PixelPalette.ink)
        c.hline(9, 6 + dy, 2, PixelPalette.ink)

        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildSeatedBack(app: CharacterAppearance) -> SKTexture {
        let c = PixelCanvas(width: 16, height: 22)
        let out = PixelPalette.outfitColors(app.outfitKey)
        c.rect(5, 17, 6, 3, out.pants)
        drawTorsoFront(on: c, app: app, xOff: 0, yOff: 0, backView: true)
        c.rect(3, 11, 1, 5, out.shade)
        c.rect(12, 11, 1, 5, out.shade)
        drawHeadFront(on: c, app: app, xOff: 0, yOff: 0, eyesClosed: false, backView: true)
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildSeatedSide(app: CharacterAppearance, facingRight: Bool, bobY: Int) -> SKTexture {
        let c = PixelCanvas(width: 16, height: 22)
        let skin = PixelPalette.skins[app.skinIndex]
        let hair = PixelPalette.hairs[app.hairColorIndex]
        let out = PixelPalette.outfitColors(app.outfitKey)

        // Sideways torso + arm extending toward conference table
        c.rect(5, 17, 5, 3, out.pants)
        c.rect(5, 11 + bobY, 6, 6, out.top)
        if facingRight {
            c.rect(9, 13 + bobY, 4, 2, out.top)
            c.rect(13, 13 + bobY, 2, 2, skin.0)
            c.rect(5, 3 + bobY, 6, 8, hair.0)
            c.rect(8, 5 + bobY, 4, 6, skin.0)
            c.rect(10, 7 + bobY, 1, 2, PixelPalette.ink)
        } else {
            c.rect(3, 13 + bobY, 4, 2, out.top)
            c.rect(1, 13 + bobY, 2, 2, skin.0)
            c.rect(5, 3 + bobY, 6, 8, hair.0)
            c.rect(4, 5 + bobY, 4, 6, skin.0)
            c.rect(5, 7 + bobY, 1, 2, PixelPalette.ink)
        }
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildWalkFrame(app: CharacterAppearance, dir: Int, step: Int) -> SKTexture {
        // dir: 0=front, 1=back, 2=right, 3=left
        let c = PixelCanvas(width: 16, height: 22)
        let out = PixelPalette.outfitColors(app.outfitKey)
        let skin = PixelPalette.skins[app.skinIndex]
        let hair = PixelPalette.hairs[app.hairColorIndex]
        let bob = (step % 2 == 1) ? -1 : 0

        if dir == 0 || dir == 1 {
            let back = (dir == 1)
            let leftLegY = step == 1 ? 16 : (step == 3 ? 17 : 17)
            let rightLegY = step == 3 ? 16 : (step == 1 ? 17 : 17)
            c.rect(5, leftLegY, 2, 4, out.pants)
            c.rect(9, rightLegY, 2, 4, out.pants)
            drawTorsoFront(on: c, app: app, xOff: 0, yOff: bob, backView: back)
            let armL = step == 1 ? 10 : 12
            let armR = step == 3 ? 10 : 12
            c.rect(3, armL + bob, 1, 5, out.shade)
            c.rect(12, armR + bob, 1, 5, out.shade)
            drawHeadFront(on: c, app: app, xOff: 0, yOff: bob, eyesClosed: false, backView: back)
        } else {
            let right = (dir == 2)
            let stride = step == 1 ? -1 : (step == 3 ? 1 : 0)
            c.rect(6 + stride, 17, 2, 4, out.pants)
            c.rect(8 - stride, 17, 2, 4, out.pants)
            c.rect(5, 11 + bob, 6, 6, out.top)
            c.rect(7 - stride, 12 + bob, 2, 4, out.shade)
            c.set(7 - stride, 16 + bob, skin.0)
            if right {
                c.rect(5, 3 + bob, 6, 8, hair.0)
                c.rect(8, 5 + bob, 4, 6, skin.0)
                c.rect(10, 7 + bob, 1, 2, PixelPalette.ink)
            } else {
                c.rect(5, 3 + bob, 6, 8, hair.0)
                c.rect(4, 5 + bob, 4, 6, skin.0)
                c.rect(5, 7 + bob, 1, 2, PixelPalette.ink)
            }
        }
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }

    func buildCharacterSpriteSet(_ app: CharacterAppearance) -> CharacterSpriteSet {
        CharacterSpriteSet(
            seatedOpen: drawSeatedCharacter(app: app),
            seatedBlink: drawSeatedCharacter(app: app, eyesClosed: true),
            seatedCoding: [
                drawSeatedCharacter(app: app, bobY: 0),
                drawSeatedCharacter(app: app, bobY: 1),
            ],
            seatedResearching: [
                drawSeatedCharacter(app: app, bobY: 0, holdingMagnifier: true),
                drawSeatedCharacter(app: app, bobY: 1, holdingMagnifier: true),
            ],
            seatedThinking: [
                drawSeatedCharacter(app: app, bobY: 0, lookingUp: true, handToChin: true),
                drawSeatedCharacter(app: app, bobY: 0, lookingUp: true, handToChin: true),
            ],
            seatedHandRaising: [
                drawSeatedCharacter(app: app, bobY: 0, raiseRightArm: true),
                drawSeatedCharacter(app: app, bobY: -1, raiseRightArm: true),
            ],
            seatedSignCalm: drawSeatedCharacter(app: app, bobY: 0, raiseRightArm: true),
            seatedSignActive: [
                drawSeatedCharacter(app: app, bobY: 0, raiseRightArm: true),
                drawSeatedCharacter(app: app, bobY: -1, raiseRightArm: true),
            ],
            seatedOverloaded: [
                drawSeatedCharacter(app: app, bobY: 0, wideEyes: true, sweatDrop: true),
                drawSeatedCharacter(app: app, bobY: 1, wideEyes: true, sweatDrop: false),
            ],
            seatedCoffee: [
                drawSeatedCharacter(app: app, bobY: 0, holdingCoffee: true, coffeeSteamPhase: 0),
                drawSeatedCharacter(app: app, bobY: 0, holdingCoffee: true, coffeeSteamPhase: 1),
            ],
            seatedSleepingBody: drawSeatedCharacter(app: app, sleepingBodyOnly: true),
            deskHandsTyping: [
                buildDeskHandsTyping(app: app, phase: 0),
                buildDeskHandsTyping(app: app, phase: 1),
            ],
            deskSleepingHead: [
                buildDeskSleepingHead(app: app, phase: 0),
                buildDeskSleepingHead(app: app, phase: 1),
            ],
            seatedBack: buildSeatedBack(app: app),
            seatedSideRight: [
                buildSeatedSide(app: app, facingRight: true, bobY: 0),
                buildSeatedSide(app: app, facingRight: true, bobY: 1),
            ],
            seatedSideLeft: [
                buildSeatedSide(app: app, facingRight: false, bobY: 0),
                buildSeatedSide(app: app, facingRight: false, bobY: 1),
            ],
            walkFront: (0..<4).map { buildWalkFrame(app: app, dir: 0, step: $0) },
            walkBack: (0..<4).map { buildWalkFrame(app: app, dir: 1, step: $0) },
            walkRight: (0..<4).map { buildWalkFrame(app: app, dir: 2, step: $0) },
            walkLeft: (0..<4).map { buildWalkFrame(app: app, dir: 3, step: $0) }
        )
    }

    func buildPortraitImage(_ app: CharacterAppearance) -> NSImage {
        let c = PixelCanvas(width: 24, height: 24)
        c.ellipse(12, 12, 10, 10, 0x1A2133FF)
        drawTorsoFront(on: c, app: app, xOff: 4, yOff: 5)
        drawHeadFront(on: c, app: app, xOff: 4, yOff: 5, eyesClosed: false)
        c.addOutline(PixelPalette.ink)
        return c.makeNSImage(scale: 3)
    }

    func buildSecretaryPortrait(mood: SecretaryMood, frame: Int) -> NSImage {
        let c = PixelCanvas(width: 32, height: 36)
        let bob = (mood == .speaking || mood == .urgent) && frame == 1 ? -1 : 0

        let hairMain: UInt32 = 0x222C47FF
        let hairDark: UInt32 = 0x151B2EFF
        let hairShine: UInt32 = 0x55C7F2FF
        let hairMidHi: UInt32 = 0x3D5280FF
        let skin: UInt32 = 0xFCE0CBFF
        let skinShade: UInt32 = 0xE3B292FF
        let blazer: UInt32 = 0x28334AFF
        let blazerDark: UInt32 = 0x1A2233FF
        let shirt: UInt32 = 0xF3F6FAFF
        let gold: UInt32 = 0xF7D37EFF
        let cyan: UInt32 = 0x64E3FFFF

        // Back hair volume (layered medium-long bob)
        c.rect(8, 7 + bob, 16, 16, hairDark)
        c.rect(9, 4 + bob, 14, 14, hairMain)

        // Tailored executive blazer + crisp white V-shirt + gold lapel pin
        c.rect(7, 22 + bob, 18, 12, blazer)
        c.rect(8, 21 + bob, 16, 2, blazer)
        c.vline(7, 23 + bob, 11, blazerDark)
        c.vline(24, 23 + bob, 11, blazerDark)
        // White V-collar & neck
        c.rect(14, 19 + bob, 4, 3, skinShade)
        c.rect(13, 21 + bob, 6, 4, shirt)
        c.rect(14, 25 + bob, 4, 3, shirt)
        c.rect(15, 28 + bob, 2, 3, shirt)
        // Crisp blazer lapels
        c.rect(12, 22 + bob, 2, 5, blazerDark)
        c.rect(18, 22 + bob, 2, 5, blazerDark)
        // Gold Antigravity 4-point star lapel pin
        c.set(10, 25 + bob, gold)
        c.set(9, 25 + bob, 0xFFF2AAFF)
        c.set(10, 24 + bob, gold)

        // Face (larger 12x11 expressive chibi-executive face)
        c.rect(10, 8 + bob, 12, 11, skin)
        c.hline(11, 18 + bob, 10, skinShade)
        // Soft rose blush
        c.rect(11, 15 + bob, 2, 1, 0xF29B9BFF)
        c.rect(19, 15 + bob, 2, 1, 0xF29B9BFF)

        // Eyes (2x3 glossy anime-pixel eyes, blink on frame 1 when calm)
        let blink = (mood == .calm && frame == 1)
        if blink {
            c.hline(12, 14 + bob, 2, PixelPalette.ink)
            c.hline(18, 14 + bob, 2, PixelPalette.ink)
        } else {
            c.rect(12, 12 + bob, 2, 3, 0x191F30FF)
            c.rect(18, 12 + bob, 2, 3, 0x191F30FF)
            c.set(12, 12 + bob, 0xFFFFFFFF)
            c.set(18, 12 + bob, 0xFFFFFFFF)
            c.set(13, 14 + bob, 0x5AD2F4FF)
            c.set(19, 14 + bob, 0x5AD2F4FF)
        }

        // Expressive mouth (animated talk when speaking/urgent)
        if (mood == .speaking || mood == .urgent) && frame == 1 {
            c.rect(15, 16 + bob, 2, 2, 0xD16B74FF)
        } else if mood == .urgent {
            c.rect(15, 16 + bob, 2, 1, 0xD16B74FF)
        } else {
            c.hline(15, 16 + bob, 2, 0xC97D7AFF)
        }

        // Front hair bangs + sleek side locks + cyan highlight rim
        c.rect(9, 4 + bob, 14, 5, hairMain)
        c.rect(11, 3 + bob, 10, 2, hairMain)
        c.hline(12, 5 + bob, 8, hairMidHi)
        c.hline(14, 5 + bob, 3, hairShine)
        // Parted bangs
        c.rect(10, 9 + bob, 3, 2, hairMain)
        c.rect(19, 9 + bob, 3, 2, hairMain)
        c.set(13, 9 + bob, hairMain)
        c.set(17, 9 + bob, hairMain)
        // Framing side locks
        c.rect(8, 9 + bob, 2, 10, hairMain)
        c.rect(22, 9 + bob, 2, 10, hairMain)

        // Cyan holographic earpiece + mic boom
        c.rect(7, 12 + bob, 2, 4, cyan)
        c.set(8, 11 + bob, 0xD8F8FFFF)
        c.hline(8, 16 + bob, 4, PixelPalette.metalHi)
        c.set(12, 16 + bob, cyan)

        // Foreground holographic clipboard / tablet held in right hand
        c.rect(19, 25, 10, 9, 0x26324AFF)
        c.rect(20, 26, 8, 7, 0x101829FF)
        c.hline(21, 27, 6, cyan)
        c.hline(21, 29, 4, PixelPalette.codeGreen)
        c.hline(21, 31, 5, gold)
        // Little hand holding tablet edge
        c.rect(18, 28, 2, 3, skin)

        // Floating priority indicator spark above right shoulder
        switch mood {
        case .urgent:
            c.rect(25, 2 + bob, 4, 8, 0xF5584FFF)
            c.rect(26, 3 + bob, 2, 3, 0xFFFFFFFF)
            c.rect(26, 7 + bob, 2, 2, 0xFFFFFFFF)
        case .alert:
            c.rect(25, 3 + bob, 4, 7, 0xF7A436FF)
            c.rect(26, 4 + bob, 2, 3, 0xFFFFFFFF)
            c.rect(26, 8 + bob, 2, 1, 0xFFFFFFFF)
        case .speaking:
            let waveShift = frame
            c.rect(25 + waveShift, 5 + bob, 2, 4, cyan)
            c.rect(28, 4 + bob, 1, 6, 0x64E3FF99)
        case .calm:
            c.set(26, 5, gold)
            c.set(27, 4, 0xFFF6C2FF)
        }

        c.addOutline(PixelPalette.ink)
        return c.makeNSImage(scale: 3)
    }

    func buildSecretaryWalkFrame(dir: Int, step: Int) -> SKTexture {
        // dir: 0=front, 1=back, 2=right, 3=left (matches LookAt Secretary Antigravity palette!)
        let c = PixelCanvas(width: 16, height: 22)
        let hair: UInt32 = 0x222C47FF
        let hairHi: UInt32 = 0x55C7F2FF
        let skin: UInt32 = 0xFCE0CBFF
        let blazer: UInt32 = 0x28334AFF
        let blazerShade: UInt32 = 0x1A2233FF
        let shirt: UInt32 = 0xF3F6FAFF
        let gold: UInt32 = 0xF7D37EFF
        let bob = (step % 2 == 1) ? -1 : 0

        if dir == 0 || dir == 1 {
            let back = (dir == 1)
            let leftY = step == 1 ? 16 : 17
            let rightY = step == 3 ? 16 : 17
            c.rect(5, leftY, 2, 4, blazerShade)
            c.rect(9, rightY, 2, 4, blazerShade)

            // Blazer torso
            c.rect(4, 11 + bob, 8, 6, blazer)
            c.hline(4, 16 + bob, 8, blazerShade)
            if !back {
                c.rect(7, 11 + bob, 2, 3, shirt)
                c.set(5, 13 + bob, gold) // gold lapel star pin
            }
            // Arms holding tiny glowing cyan tablet
            let armL = step == 1 ? 10 : 12
            let armR = step == 3 ? 10 : 12
            c.rect(3, armL + bob, 1, 5, blazerShade)
            c.rect(12, armR + bob, 1, 5, blazerShade)
            if !back {
                c.rect(11, 13 + bob, 3, 3, 0x4ED8F8FF)
            }

            // Head
            let hx = 4; let hy = 3 + bob
            if back {
                c.rect(hx - 1, hy - 1, 10, 9, hair)
                c.hline(hx + 1, hy, 5, hairHi)
            } else {
                c.rect(hx, hy + 1, 8, 7, skin)
                c.rect(hx - 1, hy - 1, 10, 3, hair)
                c.vline(hx - 1, hy + 2, 6, hair)
                c.vline(hx + 8, hy + 2, 6, hair)
                c.hline(hx + 1, hy, 3, hairHi)
                c.rect(hx + 2, hy + 4, 1, 2, PixelPalette.ink)
                c.rect(hx + 5, hy + 4, 1, 2, PixelPalette.ink)
                // Cyan headset earpiece
                c.rect(hx - 1, hy + 3, 1, 3, hairHi)
            }
        } else {
            let right = (dir == 2)
            let stride = step == 1 ? -1 : (step == 3 ? 1 : 0)
            c.rect(6 + stride, 17, 2, 4, blazerShade)
            c.rect(8 - stride, 17, 2, 4, blazerShade)
            c.rect(5, 11 + bob, 6, 6, blazer)
            c.rect(7 - stride, 12 + bob, 2, 4, blazerShade)
            c.set(7 - stride, 16 + bob, skin)
            if right {
                c.rect(5, 3 + bob, 6, 9, hair)
                c.rect(8, 5 + bob, 4, 6, skin)
                c.rect(10, 7 + bob, 1, 2, PixelPalette.ink)
                c.rect(11, 13 + bob, 2, 3, 0x4ED8F8FF)
            } else {
                c.rect(5, 3 + bob, 6, 9, hair)
                c.rect(4, 5 + bob, 4, 6, skin)
                c.rect(5, 7 + bob, 1, 2, PixelPalette.ink)
                c.rect(3, 13 + bob, 2, 3, 0x4ED8F8FF)
            }
            c.hline(6, 4 + bob, 3, hairHi)
        }
        c.addOutline(PixelPalette.ink)
        return c.makeTexture()
    }
}
