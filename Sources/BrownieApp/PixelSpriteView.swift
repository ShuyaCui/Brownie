import AppKit
import BrownieCore
import CoreGraphics
import SwiftUI

enum PixelBrownieRenderer {
    static let spriteDimension = 24

    static func makeBrownieImage(
        source: AgentSource,
        status: AgentStatus?,
        sleeping: Bool = false,
        frame: Int = 0
    ) -> NSImage {
        var canvas = PixelCanvas(width: spriteDimension, height: spriteDimension)
        let animFrame = frame & 1
        let effectiveState: VisualState = {
            if sleeping { return .sleeping }
            guard let status else { return .idle }
            switch status {
            case .running: return .running
            case .waiting: return .waiting
            case .done: return .done
            case .error: return .error
            case .freeing: return .freeing
            case .ended: return .sleeping
            }
        }()

        switch source {
        case .codex:
            drawCodexBrownie(onto: &canvas, state: effectiveState, frame: animFrame)
        case .antigravity:
            drawAntigravityBrownie(onto: &canvas, state: effectiveState, frame: animFrame)
        }

        drawStateAccents(onto: &canvas, source: source, state: effectiveState, frame: animFrame)
        return canvas.makeNSImage(pointSize: NSSize(width: spriteDimension, height: spriteDimension))
    }

    static func makeSockImage() -> NSImage {
        var canvas = PixelCanvas(width: spriteDimension, height: spriteDimension)

        let outline = RGBA(hex: 0x5B3424)
        let cream = RGBA(hex: 0xFEF3C7)
        let creamShade = RGBA(hex: 0xFDE68A)
        let gold = RGBA(hex: 0xF59E0B)
        let goldLight = RGBA(hex: 0xFCD34D)
        let stripeRed = RGBA(hex: 0xEF4444)
        let stripeRedDark = RGBA(hex: 0xDC2626)
        let stripeGreen = RGBA(hex: 0x10B981)
        let stripeGreenDark = RGBA(hex: 0x059669)
        let sparkle = RGBA(hex: 0xFEF08A)
        let sparkleWhite = RGBA(hex: 0xFFFFFF)

        // Ribbed golden cuff
        canvas.fillRect(x: 6, y: 3, width: 10, height: 5, color: outline)
        canvas.fillRect(x: 7, y: 4, width: 8, height: 3, color: gold)
        for x in stride(from: 7, through: 13, by: 2) {
            canvas.fillRect(x: x, y: 4, width: 1, height: 3, color: goldLight)
        }
        canvas.set(x: 14, y: 4, color: gold)
        canvas.set(x: 14, y: 6, color: RGBA(hex: 0xD97706))

        // Vertical ankle outline & knit fill
        canvas.fillRect(x: 7, y: 8, width: 8, height: 7, color: outline)
        canvas.fillRect(x: 8, y: 8, width: 6, height: 7, color: cream)
        canvas.fillRect(x: 13, y: 8, width: 1, height: 7, color: creamShade)

        // Foot & rounded toe outline
        canvas.fillRect(x: 6, y: 14, width: 14, height: 6, color: outline)
        canvas.fillRect(x: 7, y: 13, width: 12, height: 1, color: outline)
        canvas.fillRect(x: 7, y: 20, width: 12, height: 1, color: outline)
        canvas.set(x: 20, y: 15, color: outline)
        canvas.set(x: 20, y: 16, color: outline)
        canvas.set(x: 20, y: 17, color: outline)
        canvas.set(x: 20, y: 18, color: outline)
        canvas.set(x: 19, y: 14, color: outline)
        canvas.set(x: 19, y: 19, color: outline)

        // Foot cream interior
        canvas.fillRect(x: 7, y: 14, width: 12, height: 5, color: cream)
        canvas.fillRect(x: 8, y: 19, width: 10, height: 1, color: creamShade)
        canvas.fillRect(x: 19, y: 15, width: 1, height: 4, color: creamShade)
        canvas.fillRect(x: 7, y: 14, width: 1, height: 1, color: cream)

        // Festive ankle stripes
        canvas.fillRect(x: 8, y: 9, width: 5, height: 2, color: stripeRed)
        canvas.set(x: 13, y: 9, color: stripeRedDark)
        canvas.set(x: 13, y: 10, color: stripeRedDark)

        canvas.fillRect(x: 8, y: 12, width: 5, height: 2, color: stripeGreen)
        canvas.set(x: 13, y: 12, color: stripeGreenDark)
        canvas.set(x: 13, y: 13, color: stripeGreenDark)

        // Foot vertical stripe
        canvas.fillRect(x: 13, y: 14, width: 2, height: 5, color: stripeRed)
        canvas.fillRect(x: 13, y: 19, width: 2, height: 1, color: stripeRedDark)

        // Cozy golden heel patch
        canvas.fillRect(x: 7, y: 15, width: 3, height: 4, color: gold)
        canvas.fillRect(x: 8, y: 16, width: 2, height: 2, color: goldLight)
        canvas.set(x: 7, y: 19, color: RGBA(hex: 0xD97706))

        // Rounded green toe cap
        canvas.fillRect(x: 17, y: 14, width: 2, height: 5, color: stripeGreen)
        canvas.fillRect(x: 18, y: 15, width: 2, height: 3, color: stripeGreen)
        canvas.set(x: 17, y: 19, color: stripeGreenDark)
        canvas.set(x: 18, y: 19, color: stripeGreenDark)
        canvas.set(x: 19, y: 18, color: stripeGreenDark)

        // Small highlight on top of cuff & foot
        canvas.set(x: 8, y: 4, color: sparkleWhite)
        canvas.set(x: 11, y: 15, color: sparkleWhite)

        // Freedom sparkles around sock
        canvas.set(x: 19, y: 4, color: sparkle)
        canvas.set(x: 19, y: 6, color: sparkle)
        canvas.set(x: 18, y: 5, color: sparkle)
        canvas.set(x: 20, y: 5, color: sparkle)
        canvas.set(x: 19, y: 5, color: sparkleWhite)

        canvas.set(x: 3, y: 9, color: sparkle)
        canvas.set(x: 3, y: 11, color: sparkle)
        canvas.set(x: 2, y: 10, color: sparkle)
        canvas.set(x: 4, y: 10, color: sparkle)
        canvas.set(x: 3, y: 10, color: sparkleWhite)

        return canvas.makeNSImage(pointSize: NSSize(width: spriteDimension, height: spriteDimension))
    }

    // MARK: - Internal State

    private enum VisualState {
        case idle
        case running
        case waiting
        case done
        case error
        case freeing
        case sleeping
    }

    // MARK: - Codex (Green Miner Brownie + Yellow Hardhat)

    private static func drawCodexBrownie(onto canvas: inout PixelCanvas, state: VisualState, frame: Int) {
        let bobY = (state == .running && frame == 1) || (state == .freeing && frame == 1) ? -1 : 0

        let outline = RGBA(hex: 0x14532D)
        let greenDark = RGBA(hex: 0x16A34A)
        let greenMain = RGBA(hex: 0x22C55E)
        let greenBright = RGBA(hex: 0x4ADE80)
        let greenMint = RGBA(hex: 0x86EFAC)

        let hatOutline = RGBA(hex: 0x854D0E)
        let hatShade = RGBA(hex: 0xEAB308)
        let hatMain = RGBA(hex: 0xFACC15)
        let hatHi = RGBA(hex: 0xFEF08A)
        let lampCore = RGBA(hex: 0xFFFBEB)

        let overall = RGBA(hex: 0x334155)
        let overallDark = RGBA(hex: 0x1E293B)
        let buckle = RGBA(hex: 0xFACC15)
        let eyeDark = RGBA(hex: 0x0F172A)
        let blush = RGBA(hex: 0xF472B6, alpha: 205)

        // Wide pointy elf ears (drawn behind head & brim edges)
        drawCodexEarLeft(onto: &canvas, yOff: bobY, outline: outline, fill: greenBright, inner: greenMint, shade: greenMain)
        drawCodexEarRight(onto: &canvas, yOff: bobY, outline: outline, fill: greenBright, inner: greenMint, shade: greenMain)

        // Boots (grounded at y=21..22)
        let bootY = state == .freeing ? 20 + bobY : 20
        canvas.fillRect(x: 8, y: bootY, width: 3, height: 3, color: overallDark)
        canvas.fillRect(x: 9, y: bootY, width: 2, height: 2, color: overall)
        canvas.fillRect(x: 13, y: bootY, width: 3, height: 3, color: overallDark)
        canvas.fillRect(x: 13, y: bootY, width: 2, height: 2, color: overall)

        // Compact body & slate overalls
        let bodyY = 15 + bobY
        canvas.fillRect(x: 7, y: bodyY, width: 10, height: 6, color: outline)
        canvas.fillRect(x: 8, y: bodyY, width: 8, height: 5, color: overall)
        canvas.fillRect(x: 8, y: bodyY, width: 8, height: 1, color: greenMain) // collar/shirt strip
        canvas.fillRect(x: 9, y: bodyY, width: 1, height: 2, color: overall) // left strap
        canvas.fillRect(x: 14, y: bodyY, width: 1, height: 2, color: overall) // right strap
        canvas.set(x: 9, y: bodyY + 1, color: buckle)
        canvas.set(x: 14, y: bodyY + 1, color: buckle)
        canvas.fillRect(x: 10, y: bodyY + 2, width: 4, height: 2, color: overallDark) // pocket shadow
        canvas.fillRect(x: 10, y: bodyY + 2, width: 4, height: 1, color: RGBA(hex: 0x475569))

        // Arms & hands per state
        drawArms(
            onto: &canvas,
            state: state,
            frame: frame,
            bodyY: bodyY,
            handOutline: outline,
            handFill: greenBright,
            sleeveFill: greenMain
        )

        // Face oval
        let headY = 8 + bobY
        canvas.fillRect(x: 6, y: headY, width: 12, height: 6, color: outline)
        canvas.fillRect(x: 7, y: headY + 6, width: 10, height: 1, color: outline)
        canvas.fillRect(x: 7, y: headY, width: 10, height: 5, color: greenBright)
        canvas.fillRect(x: 8, y: headY + 5, width: 8, height: 1, color: greenMain)
        canvas.fillRect(x: 8, y: headY, width: 8, height: 2, color: greenMint)
        canvas.fillRect(x: 7, y: headY + 4, width: 1, height: 1, color: greenDark)
        canvas.fillRect(x: 16, y: headY + 4, width: 1, height: 1, color: greenDark)

        // Blush cheeks
        if state != .error {
            canvas.set(x: 7, y: headY + 3, color: blush)
            canvas.set(x: 16, y: headY + 3, color: blush)
        }

        // Facial expression
        drawExpression(
            onto: &canvas,
            state: state,
            frame: frame,
            eyeY: headY + 1,
            eyeDark: eyeDark,
            eyeGlint: RGBA(hex: 0xFFFFFF),
            mouthColor: outline
        )

        // Unmistakable bright yellow miner hardhat
        let hatY = 1 + bobY
        // Top crown outline
        canvas.fillRect(x: 8, y: hatY, width: 8, height: 1, color: hatOutline)
        canvas.fillRect(x: 6, y: hatY + 1, width: 12, height: 1, color: hatOutline)
        canvas.fillRect(x: 5, y: hatY + 2, width: 14, height: 4, color: hatOutline)
        // Crown yellow fill
        canvas.fillRect(x: 8, y: hatY + 1, width: 8, height: 1, color: hatHi)
        canvas.fillRect(x: 6, y: hatY + 2, width: 12, height: 3, color: hatMain)
        canvas.fillRect(x: 7, y: hatY + 2, width: 2, height: 2, color: hatHi) // left ridge gleam
        canvas.fillRect(x: 15, y: hatY + 2, width: 2, height: 3, color: hatShade) // right shade
        canvas.fillRect(x: 6, y: hatY + 5, width: 12, height: 1, color: hatShade)

        // Hardhat brim
        canvas.fillRect(x: 3, y: hatY + 6, width: 18, height: 2, color: hatOutline)
        canvas.fillRect(x: 4, y: hatY + 6, width: 16, height: 1, color: hatMain)
        canvas.fillRect(x: 5, y: hatY + 6, width: 5, height: 1, color: hatHi)
        canvas.fillRect(x: 14, y: hatY + 6, width: 5, height: 1, color: hatShade)

        // Glowing miner headlamp centered on crown
        let glowAlpha: UInt8 = (state == .running || state == .waiting || frame == 1) ? 160 : 95
        let lampHalo = RGBA(hex: 0xFEF08A, alpha: glowAlpha)
        canvas.fillRect(x: 9, y: hatY + 1, width: 6, height: 5, color: hatOutline)
        canvas.fillRect(x: 10, y: hatY + 2, width: 4, height: 3, color: lampHalo)
        canvas.fillRect(x: 10, y: hatY + 2, width: 4, height: 2, color: hatHi)
        canvas.fillRect(x: 11, y: hatY + 2, width: 2, height: 2, color: lampCore)
        // Soft light cast just above headlamp when active
        if state == .running || state == .waiting || state == .freeing {
            canvas.blend(x: 11, y: hatY, color: RGBA(hex: 0xFEF08A, alpha: 140))
            canvas.blend(x: 12, y: hatY, color: RGBA(hex: 0xFEF08A, alpha: 140))
        }
    }

    private static func drawCodexEarLeft(
        onto canvas: inout PixelCanvas,
        yOff: Int,
        outline: RGBA,
        fill: RGBA,
        inner: RGBA,
        shade: RGBA
    ) {
        let y = 8 + yOff
        canvas.set(x: 1, y: y, color: outline)
        canvas.set(x: 2, y: y, color: outline)
        canvas.set(x: 2, y: y + 1, color: outline)
        canvas.set(x: 3, y: y + 1, color: fill)
        canvas.set(x: 4, y: y + 1, color: fill)
        canvas.set(x: 5, y: y + 1, color: fill)
        canvas.set(x: 2, y: y + 2, color: outline)
        canvas.set(x: 3, y: y + 2, color: inner)
        canvas.set(x: 4, y: y + 2, color: inner)
        canvas.set(x: 5, y: y + 2, color: fill)
        canvas.set(x: 3, y: y + 3, color: outline)
        canvas.set(x: 4, y: y + 3, color: shade)
        canvas.set(x: 5, y: y + 3, color: shade)
        canvas.set(x: 4, y: y + 4, color: outline)
        canvas.set(x: 5, y: y + 4, color: outline)
    }

    private static func drawCodexEarRight(
        onto canvas: inout PixelCanvas,
        yOff: Int,
        outline: RGBA,
        fill: RGBA,
        inner: RGBA,
        shade: RGBA
    ) {
        let y = 8 + yOff
        canvas.set(x: 22, y: y, color: outline)
        canvas.set(x: 21, y: y, color: outline)
        canvas.set(x: 21, y: y + 1, color: outline)
        canvas.set(x: 20, y: y + 1, color: fill)
        canvas.set(x: 19, y: y + 1, color: fill)
        canvas.set(x: 18, y: y + 1, color: fill)
        canvas.set(x: 21, y: y + 2, color: outline)
        canvas.set(x: 20, y: y + 2, color: inner)
        canvas.set(x: 19, y: y + 2, color: inner)
        canvas.set(x: 18, y: y + 2, color: fill)
        canvas.set(x: 20, y: y + 3, color: outline)
        canvas.set(x: 19, y: y + 3, color: shade)
        canvas.set(x: 18, y: y + 3, color: shade)
        canvas.set(x: 19, y: y + 4, color: outline)
        canvas.set(x: 18, y: y + 4, color: outline)
    }

    // MARK: - Antigravity (Cosmic Purple/Cyan Space Brownie + Glass Dome)

    private static func drawAntigravityBrownie(onto canvas: inout PixelCanvas, state: VisualState, frame: Int) {
        let bobY = (state == .running && frame == 1) || (state == .freeing && frame == 1) ? -1 : 0

        let outline = RGBA(hex: 0x312E81)
        let purpleDark = RGBA(hex: 0x4C1D95)
        let purpleMid = RGBA(hex: 0x7C3AED)
        let purpleMain = RGBA(hex: 0xA78BFA)
        let purpleHi = RGBA(hex: 0xC4B5FD)

        let domeCyan = RGBA(hex: 0x67E8F9)
        let domeHighlight = RGBA(hex: 0xCFFAFE)
        let antennaCore = (frame == 1 || state == .waiting || state == .freeing)
            ? RGBA(hex: 0xFFFFFF)
            : RGBA(hex: 0xCFFAFE)
        let antennaGlow = RGBA(hex: 0x22D3EE)

        let suitDark = RGBA(hex: 0x1E1B4B)
        let suitMain = RGBA(hex: 0x312E81)
        let suitTrim = RGBA(hex: 0x6366F1)
        let blush = RGBA(hex: 0xF472B6, alpha: 195)

        // Space boots
        let bootY = state == .freeing ? 20 + bobY : 20
        canvas.fillRect(x: 8, y: bootY, width: 3, height: 3, color: suitDark)
        canvas.fillRect(x: 9, y: bootY, width: 2, height: 1, color: suitTrim)
        canvas.fillRect(x: 9, y: bootY + 2, width: 2, height: 1, color: domeCyan)
        canvas.fillRect(x: 13, y: bootY, width: 3, height: 3, color: suitDark)
        canvas.fillRect(x: 13, y: bootY, width: 2, height: 1, color: suitTrim)
        canvas.fillRect(x: 13, y: bootY + 2, width: 2, height: 1, color: domeCyan)

        // Indigo spacesuit torso + glowing cyan chest core
        let bodyY = 16 + bobY
        canvas.fillRect(x: 7, y: bodyY, width: 10, height: 5, color: suitDark)
        canvas.fillRect(x: 8, y: bodyY, width: 8, height: 4, color: suitMain)
        canvas.fillRect(x: 8, y: bodyY, width: 2, height: 1, color: suitTrim)
        canvas.fillRect(x: 14, y: bodyY, width: 2, height: 1, color: suitTrim)
        // Cyan core badge
        canvas.fillRect(x: 11, y: bodyY + 1, width: 2, height: 2, color: antennaGlow)
        canvas.set(x: 11, y: bodyY + 1, color: domeHighlight)

        // Glowing cyan antenna rising above helmet
        let antY = max(0, 0 + bobY)
        canvas.set(x: 11, y: antY, color: antennaGlow)
        canvas.set(x: 12, y: antY, color: antennaGlow)
        canvas.set(x: 11, y: antY + 1, color: antennaCore)
        canvas.set(x: 12, y: antY + 1, color: domeCyan)
        canvas.set(x: 11, y: antY + 2, color: outline)
        canvas.set(x: 12, y: antY + 2, color: domeCyan)

        // Large round cyan glass dome background
        let cx = 11.5
        let cy = Double(9 + bobY)
        let outerR = 7.8
        let innerR = 6.6
        for y in 2...15 {
            for x in 3...20 {
                let dx = Double(x) - cx
                let dy = Double(y) - cy
                let dist = (dx * dx + dy * dy).squareRoot()
                if dist <= outerR && dist > innerR {
                    canvas.set(x: x, y: y, color: outline)
                } else if dist <= innerR {
                    canvas.set(x: x, y: y, color: RGBA(hex: 0x312E81, alpha: 88))
                    canvas.blend(x: x, y: y, color: RGBA(hex: 0x67E8F9, alpha: 78))
                }
            }
        }

        // Cosmic purple pointy elf ears tucked inside the dome
        let earY = 7 + bobY
        // Left ear
        canvas.set(x: 5, y: earY, color: purpleDark)
        canvas.set(x: 6, y: earY, color: purpleHi)
        canvas.set(x: 5, y: earY + 1, color: purpleMain)
        canvas.set(x: 6, y: earY + 1, color: purpleHi)
        canvas.set(x: 6, y: earY + 2, color: purpleMain)
        // Right ear
        canvas.set(x: 18, y: earY, color: purpleDark)
        canvas.set(x: 17, y: earY, color: purpleHi)
        canvas.set(x: 18, y: earY + 1, color: purpleMain)
        canvas.set(x: 17, y: earY + 1, color: purpleHi)
        canvas.set(x: 17, y: earY + 2, color: purpleMain)

        // Purple head inside glass dome
        let headY = 7 + bobY
        canvas.fillRect(x: 7, y: headY, width: 10, height: 7, color: purpleDark)
        canvas.fillRect(x: 8, y: headY - 1, width: 8, height: 1, color: purpleDark)
        canvas.fillRect(x: 8, y: headY, width: 8, height: 6, color: purpleMain)
        canvas.fillRect(x: 7, y: headY + 1, width: 10, height: 4, color: purpleMain)
        canvas.fillRect(x: 9, y: headY, width: 6, height: 2, color: purpleHi)
        canvas.fillRect(x: 8, y: headY + 5, width: 8, height: 1, color: purpleMid)
        canvas.set(x: 7, y: headY + 5, color: purpleDark)
        canvas.set(x: 16, y: headY + 5, color: purpleDark)

        // Soft cheeks
        if state != .error {
            canvas.set(x: 8, y: headY + 4, color: blush)
            canvas.set(x: 15, y: headY + 4, color: blush)
        }

        // Expression inside helmet
        drawExpression(
            onto: &canvas,
            state: state,
            frame: frame,
            eyeY: headY + 2,
            eyeDark: suitDark,
            eyeGlint: domeHighlight,
            mouthColor: purpleDark
        )

        // Translucent cyan glass dome rim & curved upper-left specular gleam
        for y in 2...15 {
            for x in 3...20 {
                let dx = Double(x) - cx
                let dy = Double(y) - cy
                let dist = (dx * dx + dy * dy).squareRoot()
                if dist <= innerR && dist > innerR - 1.15 {
                    canvas.blend(x: x, y: y, color: RGBA(hex: 0x67E8F9, alpha: 145))
                } else if dist <= innerR - 1.15 && y >= headY + 4 {
                    canvas.blend(x: x, y: y, color: RGBA(hex: 0x67E8F9, alpha: 40))
                }
            }
        }
        // Crisp curved highlight arc
        let hy = 4 + bobY
        canvas.set(x: 8, y: hy, color: domeHighlight)
        canvas.set(x: 9, y: hy, color: domeHighlight)
        canvas.set(x: 7, y: hy + 1, color: domeHighlight)
        canvas.set(x: 6, y: hy + 2, color: domeCyan)
        canvas.set(x: 6, y: hy + 3, color: RGBA(hex: 0xCFFAFE, alpha: 200))

        // Helmet neck collar ring
        let collarY = 14 + bobY
        canvas.fillRect(x: 6, y: collarY, width: 12, height: 2, color: outline)
        canvas.fillRect(x: 7, y: collarY + 1, width: 10, height: 1, color: domeCyan)
        canvas.fillRect(x: 8, y: collarY + 1, width: 8, height: 1, color: suitTrim)
        canvas.set(x: 7, y: collarY + 1, color: domeHighlight)
        canvas.set(x: 16, y: collarY + 1, color: domeHighlight)

        // Arms & hands drawn over dome edges so waving/cheering poses stay crisp
        drawArms(
            onto: &canvas,
            state: state,
            frame: frame,
            bodyY: bodyY,
            handOutline: outline,
            handFill: purpleHi,
            sleeveFill: suitTrim
        )
    }

    // MARK: - Shared Arms & Expressions

    private static func drawArms(
        onto canvas: inout PixelCanvas,
        state: VisualState,
        frame: Int,
        bodyY: Int,
        handOutline: RGBA,
        handFill: RGBA,
        sleeveFill: RGBA
    ) {
        switch state {
        case .waiting:
            let waveL = frame == 0 ? -2 : 0
            let waveR = frame == 0 ? 0 : -2
            // Left waving arm
            canvas.fillRect(x: 2, y: bodyY + waveL, width: 3, height: 3, color: handOutline)
            canvas.set(x: 3, y: bodyY + waveL + 1, color: handFill)
            canvas.fillRect(x: 5, y: bodyY + waveL + 1, width: 2, height: 2, color: sleeveFill)
            // Right waving arm
            canvas.fillRect(x: 19, y: bodyY + waveR, width: 3, height: 3, color: handOutline)
            canvas.set(x: 20, y: bodyY + waveR + 1, color: handFill)
            canvas.fillRect(x: 17, y: bodyY + waveR + 1, width: 2, height: 2, color: sleeveFill)
        case .freeing:
            let cheerLift = frame == 0 ? -4 : -5
            // Both arms cheering high!
            canvas.fillRect(x: 3, y: bodyY + cheerLift, width: 3, height: 3, color: handOutline)
            canvas.set(x: 4, y: bodyY + cheerLift + 1, color: handFill)
            canvas.fillRect(x: 5, y: bodyY + cheerLift + 2, width: 2, height: 3, color: sleeveFill)

            canvas.fillRect(x: 18, y: bodyY + cheerLift, width: 3, height: 3, color: handOutline)
            canvas.set(x: 19, y: bodyY + cheerLift + 1, color: handFill)
            canvas.fillRect(x: 17, y: bodyY + cheerLift + 2, width: 2, height: 3, color: sleeveFill)
        case .running:
            let leftTap = frame == 0 ? 3 : 2
            let rightTap = frame == 0 ? 2 : 3
            // Hands angled forward to mini keyboard
            canvas.fillRect(x: 5, y: bodyY + 1, width: 2, height: 2, color: sleeveFill)
            canvas.fillRect(x: 6, y: bodyY + leftTap, width: 3, height: 2, color: handOutline)
            canvas.set(x: 7, y: bodyY + leftTap, color: handFill)

            canvas.fillRect(x: 17, y: bodyY + 1, width: 2, height: 2, color: sleeveFill)
            canvas.fillRect(x: 15, y: bodyY + rightTap, width: 3, height: 2, color: handOutline)
            canvas.set(x: 16, y: bodyY + rightTap, color: handFill)
        case .done:
            // Left arm relaxed, right arm raised holding golden diff scroll
            canvas.fillRect(x: 5, y: bodyY + 1, width: 2, height: 3, color: sleeveFill)
            canvas.fillRect(x: 5, y: bodyY + 3, width: 2, height: 2, color: handOutline)
            canvas.set(x: 5, y: bodyY + 3, color: handFill)

            canvas.fillRect(x: 17, y: bodyY - 1, width: 2, height: 3, color: sleeveFill)
            canvas.fillRect(x: 17, y: bodyY - 2, width: 2, height: 2, color: handOutline)
            canvas.set(x: 18, y: bodyY - 2, color: handFill)
        case .idle, .error, .sleeping:
            canvas.fillRect(x: 5, y: bodyY + 1, width: 2, height: 3, color: sleeveFill)
            canvas.fillRect(x: 5, y: bodyY + 3, width: 2, height: 2, color: handOutline)
            canvas.set(x: 5, y: bodyY + 3, color: handFill)

            canvas.fillRect(x: 17, y: bodyY + 1, width: 2, height: 3, color: sleeveFill)
            canvas.fillRect(x: 17, y: bodyY + 3, width: 2, height: 2, color: handOutline)
            canvas.set(x: 18, y: bodyY + 3, color: handFill)
        }
    }

    private static func drawExpression(
        onto canvas: inout PixelCanvas,
        state: VisualState,
        frame: Int,
        eyeY: Int,
        eyeDark: RGBA,
        eyeGlint: RGBA,
        mouthColor: RGBA
    ) {
        switch state {
        case .sleeping:
            // Serene closed - - eyes
            canvas.fillRect(x: 8, y: eyeY + 1, width: 2, height: 1, color: eyeDark)
            canvas.fillRect(x: 14, y: eyeY + 1, width: 2, height: 1, color: eyeDark)
            canvas.set(x: 11, y: eyeY + 3, color: mouthColor)
        case .done, .freeing:
            // Joyful ^ ^ eyes
            canvas.set(x: 8, y: eyeY + 1, color: eyeDark)
            canvas.set(x: 9, y: eyeY, color: eyeDark)
            canvas.set(x: 10, y: eyeY + 1, color: eyeDark)

            canvas.set(x: 13, y: eyeY + 1, color: eyeDark)
            canvas.set(x: 14, y: eyeY, color: eyeDark)
            canvas.set(x: 15, y: eyeY + 1, color: eyeDark)

            // Happy grin
            canvas.fillRect(x: 10, y: eyeY + 3, width: 4, height: 1, color: mouthColor)
            if state == .freeing {
                canvas.fillRect(x: 11, y: eyeY + 3, width: 2, height: 1, color: RGBA(hex: 0xFB7185))
            }
        case .waiting:
            // Wide panicked eyes
            canvas.fillRect(x: 8, y: eyeY, width: 2, height: 2, color: RGBA(hex: 0xFFFFFF))
            canvas.set(x: 9, y: eyeY + 1, color: eyeDark)
            canvas.fillRect(x: 14, y: eyeY, width: 2, height: 2, color: RGBA(hex: 0xFFFFFF))
            canvas.set(x: 14, y: eyeY + 1, color: eyeDark)
            // Surprised open O mouth
            canvas.fillRect(x: 11, y: eyeY + 2, width: 2, height: 2, color: mouthColor)
        case .error:
            // Dizzy X X eyes with subtle red tint
            let dizzy = RGBA(hex: 0xB91C1C)
            canvas.set(x: 8, y: eyeY, color: dizzy)
            canvas.set(x: 10, y: eyeY, color: dizzy)
            canvas.set(x: 9, y: eyeY + 1, color: eyeDark)
            canvas.set(x: 8, y: eyeY + 2, color: dizzy)
            canvas.set(x: 10, y: eyeY + 2, color: dizzy)

            canvas.set(x: 13, y: eyeY, color: dizzy)
            canvas.set(x: 15, y: eyeY, color: dizzy)
            canvas.set(x: 14, y: eyeY + 1, color: eyeDark)
            canvas.set(x: 13, y: eyeY + 2, color: dizzy)
            canvas.set(x: 15, y: eyeY + 2, color: dizzy)

            // Wavy worried frown
            canvas.set(x: 10, y: eyeY + 3, color: mouthColor)
            canvas.set(x: 11, y: eyeY + 2, color: mouthColor)
            canvas.set(x: 12, y: eyeY + 2, color: mouthColor)
            canvas.set(x: 13, y: eyeY + 3, color: mouthColor)
        case .running:
            // Focused typing eyes looking gently down at keyboard
            canvas.fillRect(x: 8, y: eyeY, width: 2, height: 2, color: eyeDark)
            canvas.set(x: 8, y: eyeY, color: eyeGlint)
            canvas.fillRect(x: 14, y: eyeY, width: 2, height: 2, color: eyeDark)
            canvas.set(x: 14, y: eyeY, color: eyeGlint)
            // Determined little smile
            canvas.fillRect(x: 11, y: eyeY + 3, width: 2, height: 1, color: mouthColor)
            if frame == 1 {
                canvas.set(x: 13, y: eyeY + 2, color: mouthColor)
            }
        case .idle:
            canvas.fillRect(x: 8, y: eyeY, width: 2, height: 2, color: eyeDark)
            canvas.set(x: 8, y: eyeY, color: eyeGlint)
            canvas.fillRect(x: 14, y: eyeY, width: 2, height: 2, color: eyeDark)
            canvas.set(x: 14, y: eyeY, color: eyeGlint)
            canvas.fillRect(x: 11, y: eyeY + 3, width: 2, height: 1, color: mouthColor)
        }
    }

    // MARK: - State Props & Effects

    private static func drawStateAccents(
        onto canvas: inout PixelCanvas,
        source: AgentSource,
        state: VisualState,
        frame: Int
    ) {
        switch state {
        case .running:
            // Mini keyboard sitting in front of Brownie + alternating typing sparks
            let kbDark = RGBA(hex: 0x0F172A)
            let kbBody = RGBA(hex: 0x334155)
            let keyColor = RGBA(hex: 0xCBD5E1)
            let sparkColor = source == .codex ? RGBA(hex: 0xFEF08A) : RGBA(hex: 0x67E8F9)
            let sparkBright = RGBA(hex: 0xFFFFFF)

            canvas.fillRect(x: 6, y: 19, width: 12, height: 4, color: kbDark)
            canvas.fillRect(x: 7, y: 20, width: 10, height: 2, color: kbBody)
            for kx in stride(from: 7, through: 15, by: 2) {
                canvas.set(x: kx, y: 20, color: keyColor)
            }
            canvas.fillRect(x: 9, y: 21, width: 6, height: 1, color: keyColor)

            // Alternating keystroke sparks
            if frame == 0 {
                canvas.set(x: 8, y: 18, color: sparkColor)
                canvas.set(x: 7, y: 17, color: sparkBright)
                canvas.set(x: 15, y: 19, color: sparkColor)
            } else {
                canvas.set(x: 15, y: 18, color: sparkColor)
                canvas.set(x: 16, y: 17, color: sparkBright)
                canvas.set(x: 8, y: 19, color: sparkColor)
            }

        case .waiting:
            // Animated cyan sweat drop
            let dropY = frame == 0 ? 7 : 8
            canvas.set(x: 18, y: dropY, color: RGBA(hex: 0x0284C7))
            canvas.set(x: 18, y: dropY + 1, color: RGBA(hex: 0x38BDF8))
            canvas.set(x: 19, y: dropY + 1, color: RGBA(hex: 0xE0F2FE))
            canvas.set(x: 18, y: dropY + 2, color: RGBA(hex: 0x38BDF8))

        case .done:
            // Raised golden diff scroll with tiny + / - marks
            let sy = frame == 0 ? 9 : 8
            let wood = RGBA(hex: 0x78350F)
            let paper = RGBA(hex: 0xFEF3C7)
            let paperEdge = RGBA(hex: 0xF59E0B)
            let plusGreen = RGBA(hex: 0x16A34A)
            let minusRed = RGBA(hex: 0xDC2626)

            canvas.fillRect(x: 17, y: sy, width: 6, height: 1, color: wood)
            canvas.fillRect(x: 18, y: sy + 1, width: 4, height: 5, color: paperEdge)
            canvas.fillRect(x: 18, y: sy + 2, width: 4, height: 3, color: paper)
            canvas.fillRect(x: 19, y: sy + 2, width: 2, height: 1, color: plusGreen)
            canvas.fillRect(x: 19, y: sy + 4, width: 2, height: 1, color: minusRed)
            canvas.fillRect(x: 17, y: sy + 6, width: 6, height: 1, color: wood)

            // Tiny celebratory corner glint
            canvas.set(x: 4, y: frame == 0 ? 4 : 5, color: RGBA(hex: 0xFEF08A))
            canvas.set(x: 3, y: frame == 0 ? 5 : 6, color: RGBA(hex: 0xFFFFFF))

        case .error:
            // Red warning accent spark on top-right
            let redDark = RGBA(hex: 0x991B1B)
            let redMain = RGBA(hex: 0xEF4444)
            let redHi = RGBA(hex: 0xFECACA)
            let ex = frame == 0 ? 20 : 19
            canvas.fillRect(x: ex, y: 2, width: 2, height: 4, color: redDark)
            canvas.set(x: ex, y: 2, color: redHi)
            canvas.set(x: ex + 1, y: 3, color: redMain)
            canvas.set(x: ex, y: 4, color: redMain)
            canvas.fillRect(x: ex, y: 7, width: 2, height: 2, color: redMain)
            canvas.set(x: ex, y: 7, color: redHi)

        case .freeing:
            // Twinkling golden & cyan liberation sparkles
            let gold = RGBA(hex: 0xFDE047)
            let cyan = RGBA(hex: 0x67E8F9)
            let white = RGBA(hex: 0xFFFFFF)

            if frame == 0 {
                drawSparkle(onto: &canvas, cx: 4, cy: 4, color: gold, core: white)
                drawSparkle(onto: &canvas, cx: 20, cy: 5, color: cyan, core: white)
                canvas.set(x: 2, y: 12, color: gold)
                canvas.set(x: 22, y: 11, color: cyan)
            } else {
                drawSparkle(onto: &canvas, cx: 3, cy: 6, color: cyan, core: white)
                drawSparkle(onto: &canvas, cx: 20, cy: 3, color: gold, core: white)
                canvas.set(x: 4, y: 2, color: white)
                canvas.set(x: 21, y: 9, color: gold)
            }

        case .sleeping:
            // Floating zZ in upper right corner
            let zColor = source == .codex ? RGBA(hex: 0x94A3B8) : RGBA(hex: 0xA5B4FC)
            let zSoft = source == .codex ? RGBA(hex: 0xCBD5E1) : RGBA(hex: 0xE0E7FF)
            let zOff = frame == 0 ? 0 : -1

            // Small z
            canvas.fillRect(x: 17, y: 4 + zOff, width: 3, height: 1, color: zColor)
            canvas.set(x: 18, y: 5 + zOff, color: zColor)
            canvas.fillRect(x: 17, y: 6 + zOff, width: 3, height: 1, color: zColor)

            // Larger Z
            let by = max(0, 1 + zOff)
            canvas.fillRect(x: 20, y: by, width: 4, height: 1, color: zSoft)
            canvas.set(x: 22, y: by + 1, color: zSoft)
            canvas.set(x: 21, y: by + 2, color: zSoft)
            canvas.fillRect(x: 20, y: by + 3, width: 4, height: 1, color: zSoft)

        case .idle:
            break
        }
    }

    private static func drawSparkle(
        onto canvas: inout PixelCanvas,
        cx: Int,
        cy: Int,
        color: RGBA,
        core: RGBA
    ) {
        canvas.set(x: cx, y: cy - 1, color: color)
        canvas.set(x: cx, y: cy + 1, color: color)
        canvas.set(x: cx - 1, y: cy, color: color)
        canvas.set(x: cx + 1, y: cy, color: color)
        canvas.set(x: cx, y: cy, color: core)
    }
}

// MARK: - Pixel Buffer Helper

private struct RGBA {
    let r: UInt8
    let g: UInt8
    let b: UInt8
    let a: UInt8

    init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(hex: UInt32, alpha: UInt8 = 255) {
        self.r = UInt8((hex >> 16) & 0xFF)
        self.g = UInt8((hex >> 8) & 0xFF)
        self.b = UInt8(hex & 0xFF)
        self.a = alpha
    }
}

private struct PixelCanvas {
    let width: Int
    let height: Int
    private var pixels: [UInt8] // straight RGBA

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    mutating func set(x: Int, y: Int, color: RGBA) {
        guard x >= 0, x < width, y >= 0, y < height else { return }
        let idx = (y * width + x) * 4
        pixels[idx] = color.r
        pixels[idx + 1] = color.g
        pixels[idx + 2] = color.b
        pixels[idx + 3] = color.a
    }

    mutating func blend(x: Int, y: Int, color: RGBA) {
        guard x >= 0, x < width, y >= 0, y < height, color.a > 0 else { return }
        let idx = (y * width + x) * 4
        let srcA = Double(color.a) / 255.0
        let dstA = Double(pixels[idx + 3]) / 255.0
        let outA = srcA + dstA * (1.0 - srcA)
        guard outA > 0 else { return }

        let outR = (Double(color.r) * srcA + Double(pixels[idx]) * dstA * (1.0 - srcA)) / outA
        let outG = (Double(color.g) * srcA + Double(pixels[idx + 1]) * dstA * (1.0 - srcA)) / outA
        let outB = (Double(color.b) * srcA + Double(pixels[idx + 2]) * dstA * (1.0 - srcA)) / outA

        pixels[idx] = UInt8(min(max(outR.rounded(), 0), 255))
        pixels[idx + 1] = UInt8(min(max(outG.rounded(), 0), 255))
        pixels[idx + 2] = UInt8(min(max(outB.rounded(), 0), 255))
        pixels[idx + 3] = UInt8(min(max((outA * 255.0).rounded(), 0), 255))
    }

    mutating func fillRect(x: Int, y: Int, width rectW: Int, height rectH: Int, color: RGBA) {
        guard rectW > 0, rectH > 0 else { return }
        for py in y..<(y + rectH) {
            for px in x..<(x + rectW) {
                if color.a == 255 {
                    set(x: px, y: py, color: color)
                } else {
                    blend(x: px, y: py, color: color)
                }
            }
        }
    }

    func makeNSImage(pointSize: NSSize) -> NSImage {
        // Convert straight RGBA into premultiplied RGBA8888 for CoreGraphics.
        var premultiplied = [UInt8](repeating: 0, count: pixels.count)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = UInt16(pixels[i + 3])
            if a == 255 {
                premultiplied[i] = pixels[i]
                premultiplied[i + 1] = pixels[i + 1]
                premultiplied[i + 2] = pixels[i + 2]
                premultiplied[i + 3] = 255
            } else if a > 0 {
                premultiplied[i] = UInt8((UInt16(pixels[i]) * a + 127) / 255)
                premultiplied[i + 1] = UInt8((UInt16(pixels[i + 1]) * a + 127) / 255)
                premultiplied[i + 2] = UInt8((UInt16(pixels[i + 2]) * a + 127) / 255)
                premultiplied[i + 3] = UInt8(a)
            }
        }

        let data = Data(premultiplied) as CFData
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
        guard
            let provider = CGDataProvider(data: data),
            let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        else {
            let fallback = NSImage(size: pointSize)
            fallback.isTemplate = false
            return fallback
        }

        let image = NSImage(cgImage: cgImage, size: pointSize)
        image.isTemplate = false
        return image
    }
}

// MARK: - SwiftUI Views

struct PixelSpriteView: View {
    let source: AgentSource
    let status: AgentStatus?
    var sleeping: Bool = false
    var size: CGFloat = 36

    init(
        source: AgentSource,
        status: AgentStatus?,
        sleeping: Bool = false,
        size: CGFloat = 36
    ) {
        self.source = source
        self.status = status
        self.sleeping = sleeping
        self.size = size
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.45, paused: false)) { context in
            let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45)
            let frame = tick & 1
            let motion = motionOffset(for: frame)

            Image(
                nsImage: PixelBrownieRenderer.makeBrownieImage(
                    source: source,
                    status: status,
                    sleeping: sleeping,
                    frame: frame
                )
            )
            .resizable()
            .interpolation(.none)
            .antialiased(false)
            .frame(width: size, height: size)
            .offset(y: motion.offsetY)
            .rotationEffect(.degrees(motion.rotationDegrees))
        }
        .accessibilityLabel(accessibilityText)
    }

    private func motionOffset(for frame: Int) -> (offsetY: CGFloat, rotationDegrees: Double) {
        if sleeping || status == .ended {
            return (frame == 0 ? 0 : 0.7, 0)
        }
        switch status {
        case .waiting:
            return (frame == 0 ? 0 : -1.5, frame == 0 ? -3.0 : 3.0)
        case .running:
            return (frame == 0 ? 0 : -0.8, 0)
        case .freeing:
            return (frame == 0 ? 0 : -2.2, frame == 0 ? -4.0 : 4.0)
        case .done:
            return (frame == 0 ? 0 : -1.0, 0)
        case .error:
            return (0, frame == 0 ? -2.0 : 2.0)
        case .ended, .none:
            return (0, 0)
        }
    }

    private var accessibilityText: String {
        if sleeping {
            return "\(source.displayName) sleeping"
        }
        if let status {
            return "\(source.displayName) \(status.rawValue)"
        }
        return source.displayName
    }
}

struct BrownieAvatarView: View {
    let source: AgentSource
    let status: AgentStatus
    let isSquished: Bool
    let onPoke: () -> Void

    @State private var sockLift: CGFloat = 0
    @State private var sockOpacity: Double = 0
    @State private var sockScale: CGFloat = 0.65
    @State private var dotPulse: Bool = false

    init(
        source: AgentSource,
        status: AgentStatus,
        isSquished: Bool,
        onPoke: @escaping () -> Void
    ) {
        self.source = source
        self.status = status
        self.isSquished = isSquished
        self.onPoke = onPoke
    }

    var body: some View {
        Button(action: onPoke) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(containerBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(containerBorder, lineWidth: 1)
                    )
                    .frame(width: 44, height: 44)
                    .overlay {
                        PixelSpriteView(
                            source: source,
                            status: status,
                            sleeping: status == .ended,
                            size: 36
                        )
                        .scaleEffect(
                            x: isSquished ? 1.18 : 1.0,
                            y: isSquished ? 0.80 : 1.0,
                            anchor: .bottom
                        )
                        .animation(
                            .spring(response: 0.24, dampingFraction: 0.42),
                            value: isSquished
                        )
                    }

                cornerBadge
                    .offset(x: 3, y: -3)
                    .allowsHitTesting(false)

                if status == .freeing {
                    Image(nsImage: PixelBrownieRenderer.makeSockImage())
                        .resizable()
                        .interpolation(.none)
                        .antialiased(false)
                        .frame(width: 22, height: 22)
                        .scaleEffect(sockScale)
                        .rotationEffect(.degrees(Double(sockLift) * -0.45))
                        .opacity(sockOpacity)
                        .offset(x: -11, y: 6 + sockLift)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .onAppear {
            if status == .freeing {
                triggerSockAnimation()
            }
            if status == .running {
                dotPulse = true
            }
        }
        .onChange(of: status) { _, newStatus in
            if newStatus == .freeing {
                triggerSockAnimation()
            } else {
                sockLift = 0
                sockOpacity = 0
                sockScale = 0.65
            }
            dotPulse = (newStatus == .running)
        }
    }

    private func triggerSockAnimation() {
        sockLift = 4
        sockOpacity = 1.0
        sockScale = 0.72
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 1.05)) {
                sockLift = -30
                sockScale = 1.12
                sockOpacity = 0.0
            }
        }
    }

    private var containerBackground: Color {
        switch status {
        case .waiting:
            return Color.orange.opacity(0.14)
        case .running:
            return source == .codex
                ? Color.green.opacity(0.11)
                : Color.cyan.opacity(0.11)
        case .done:
            return Color.green.opacity(0.14)
        case .error:
            return Color.red.opacity(0.14)
        case .freeing:
            return Color.yellow.opacity(0.16)
        case .ended:
            return Color.secondary.opacity(0.08)
        }
    }

    private var containerBorder: Color {
        switch status {
        case .waiting:
            return Color.orange.opacity(0.45)
        case .running:
            return source == .codex
                ? Color.green.opacity(0.32)
                : Color.cyan.opacity(0.34)
        case .done:
            return Color.green.opacity(0.42)
        case .error:
            return Color.red.opacity(0.45)
        case .freeing:
            return Color.yellow.opacity(0.48)
        case .ended:
            return Color.secondary.opacity(0.20)
        }
    }

    @ViewBuilder
    private var cornerBadge: some View {
        switch status {
        case .waiting:
            Circle()
                .fill(Color.orange)
                .frame(width: 14, height: 14)
                .overlay(
                    Text("!")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                )
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                )

        case .running:
            let accent = source == .codex ? Color.green : Color.cyan
            Circle()
                .fill(accent)
                .frame(width: 10, height: 10)
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                )
                .scaleEffect(dotPulse ? 1.18 : 0.85)
                .opacity(dotPulse ? 1.0 : 0.65)
                .animation(
                    .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                    value: dotPulse
                )
                .offset(x: -1, y: 1)

        case .done:
            Circle()
                .fill(Color.green)
                .frame(width: 14, height: 14)
                .overlay(
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundStyle(.white)
                )
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                )

        case .error:
            Circle()
                .fill(Color.red)
                .frame(width: 14, height: 14)
                .overlay(
                    Text("!")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                )
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                )

        case .freeing, .ended:
            EmptyView()
        }
    }
}
