#!/usr/bin/env swift
// Generates Resources/AppIcon.icns from the SwiftUI artwork below.
// Usage: swift scripts/generate-icon.swift [output-icns-path]
//
// The artwork is one object: a phone that is also a padlock. Its screen shows SimlockBar's slot bar
// as three rows, two leased and one free. Every size is drawn from vectors. The small sizes have
// their own geometry on whole pixels, because a scaled-down master turns to mush there.

import AppKit
import SwiftUI

// MARK: - Geometry

/// Lengths are in points of the 1024 pt canvas, with the origin at the top left.
struct IconLayout {
    var tile: CGRect
    var body: CGRect
    var bodyRadius: CGFloat
    var bezel: CGFloat
    var shackleWidth: CGFloat
    var shackleRise: CGFloat
    var shackleStroke: CGFloat
    /// Corner radius of the center line.
    var shackleRadius: CGFloat
    /// Slot rows from top to bottom. `true` is a leased slot.
    var slots: [Bool]
    var slotInset: CGFloat
    var slotTop: CGFloat
    var slotHeight: CGFloat
    var slotGap: CGFloat
    var slotRadius: CGFloat
    var rim: CGFloat
    /// Camera island, side buttons and shackle sockets. They need at least 128 px.
    var hasFineDetail: Bool

    var screen: CGRect { body.insetBy(dx: bezel, dy: bezel) }
    var tileRadius: CGFloat { tile.width * 0.225 }

    /// Apple's macOS grid: an 824 pt tile centered in 1024 pt. The lock sits on multiples of 8 pt,
    /// which are whole pixels at 128 px. The shackle is as wide as the slots.
    static let master = IconLayout(
        tile: CGRect(x: 100, y: 100, width: 824, height: 824),
        body: CGRect(x: 336, y: 336, width: 352, height: 504),
        bodyRadius: 84, bezel: 24,
        shackleWidth: 240, shackleRise: 144, shackleStroke: 56, shackleRadius: 92,
        slots: [true, true, false],
        slotInset: 32, slotTop: 88, slotHeight: 96, slotGap: 24, slotRadius: 28,
        rim: 4, hasFineDetail: true
    )

    static func forPixels(_ pixels: Int) -> IconLayout {
        switch pixels {
        case 16:
            return onGrid(
                pixels, tile: CGRect(x: 1, y: 1, width: 14, height: 14),
                body: CGRect(x: 4, y: 6, width: 8, height: 7), bodyRadius: 1.75, bezel: 1,
                shackleWidth: 6, shackleRise: 3, shackleStroke: 1, shackleRadius: 1.25,
                slots: [true, true], slotInset: 1, slotTop: 1, slotHeight: 1, slotGap: 1, slotRadius: 0.25
            )
        case 32:
            return onGrid(
                pixels, tile: CGRect(x: 3, y: 3, width: 26, height: 26),
                body: CGRect(x: 10, y: 10, width: 12, height: 16), bodyRadius: 3, bezel: 2,
                shackleWidth: 8, shackleRise: 5, shackleStroke: 2, shackleRadius: 3,
                slots: [true, true, false], slotInset: 1, slotTop: 2, slotHeight: 2, slotGap: 1, slotRadius: 0.5
            )
        case 64:
            return onGrid(
                pixels, tile: CGRect(x: 6, y: 6, width: 52, height: 52),
                body: CGRect(x: 21, y: 21, width: 22, height: 32), bodyRadius: 5.5, bezel: 2,
                shackleWidth: 16, shackleRise: 9, shackleStroke: 3, shackleRadius: 6.5,
                slots: [true, true, false], slotInset: 2, slotTop: 4, slotHeight: 6, slotGap: 2, slotRadius: 1.75
            )
        default:
            return master
        }
    }

    /// Takes lengths in output pixels, so whole numbers land on pixel edges.
    private static func onGrid(
        _ pixels: Int, tile: CGRect, body: CGRect, bodyRadius: CGFloat, bezel: CGFloat,
        shackleWidth: CGFloat, shackleRise: CGFloat, shackleStroke: CGFloat, shackleRadius: CGFloat,
        slots: [Bool], slotInset: CGFloat, slotTop: CGFloat, slotHeight: CGFloat, slotGap: CGFloat, slotRadius: CGFloat
    ) -> IconLayout {
        let unit = 1024 / CGFloat(pixels)
        func scaled(_ rect: CGRect) -> CGRect { rect.applying(CGAffineTransform(scaleX: unit, y: unit)) }
        return IconLayout(
            tile: scaled(tile), body: scaled(body), bodyRadius: bodyRadius * unit, bezel: bezel * unit,
            shackleWidth: shackleWidth * unit, shackleRise: shackleRise * unit, shackleStroke: shackleStroke * unit,
            shackleRadius: shackleRadius * unit,
            slots: slots, slotInset: slotInset * unit, slotTop: slotTop * unit, slotHeight: slotHeight * unit,
            slotGap: slotGap * unit, slotRadius: slotRadius * unit,
            rim: unit / 2, hasFineDetail: false
        )
    }
}

// MARK: - Artwork

private func rgb(_ hex: UInt32, _ opacity: Double = 1) -> Color {
    Color(
        .sRGB,
        red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
        opacity: opacity
    )
}

private func vertical(_ stops: (Color, CGFloat)...) -> LinearGradient {
    LinearGradient(stops: stops.map { .init(color: $0.0, location: $0.1) }, startPoint: .top, endPoint: .bottom)
}

private extension View {
    func place(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

private func squircle(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

struct AppIconArtwork: View {
    let layout: IconLayout

    var body: some View {
        ZStack {
            tileShape
                .fill(rgb(0x2678FF))
                .place(layout.tile)
                .shadow(color: .black.opacity(0.28), radius: 10, y: 10)
            ZStack {
                tileFill
                deviceShadow
                shackle
                device
            }
            .mask(tileShape.place(layout.tile))
            tileRim
        }
        .frame(width: 1024, height: 1024)
    }

    private var tileShape: RoundedRectangle { squircle(layout.tileRadius) }

    private var tileFill: some View {
        ZStack {
            vertical((rgb(0x4AA4FF), 0), (rgb(0x2272FF), 0.45), (rgb(0x1537C8), 1))
            // Light pools behind the shackle and falls off toward the lower corners.
            RadialGradient(
                colors: [rgb(0xBDEBFF, 0.42), rgb(0x7CC8FF, 0)],
                center: UnitPoint(x: 0.5, y: 0.2), startRadius: 0, endRadius: 430
            )
            RadialGradient(
                colors: [rgb(0x0A1A80, 0), rgb(0x0A1A80, 0.42)],
                center: UnitPoint(x: 0.5, y: 0.35), startRadius: 330, endRadius: 720
            )
        }
        .place(layout.tile)
    }

    private var tileRim: some View {
        tileShape
            .strokeBorder(
                vertical((.white.opacity(0.75), 0), (.white.opacity(0.16), 0.3), (.white.opacity(0.05), 0.75), (.white.opacity(0.24), 1)),
                lineWidth: layout.rim
            )
            .place(layout.tile)
    }

    // MARK: Lock

    private var shacklePath: Path {
        let half = layout.shackleStroke / 2
        let left = layout.body.midX - layout.shackleWidth / 2 + half
        let right = layout.body.midX + layout.shackleWidth / 2 - half
        let top = layout.body.minY - layout.shackleRise + half
        let radius = layout.shackleRadius
        // The legs end inside the body, which covers them.
        let bottom = layout.body.minY + layout.bezel
        return Path { path in
            path.move(to: CGPoint(x: left, y: bottom))
            path.addLine(to: CGPoint(x: left, y: top + radius))
            path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: right, y: top), radius: radius)
            path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: bottom), radius: radius)
            path.addLine(to: CGPoint(x: right, y: bottom))
        }
    }

    private var shackle: some View {
        let width = layout.shackleStroke
        return ZStack {
            if layout.hasFineDetail {
                // Concentric strokes shade the bar as a round tube.
                shacklePath.stroke(rgb(0x8FA6CC), lineWidth: width)
                shacklePath.stroke(rgb(0xC3D3EC), lineWidth: width * 0.86).blur(radius: 3)
                shacklePath.stroke(rgb(0xF2F7FF), lineWidth: width * 0.52).blur(radius: 6)
                shacklePath.stroke(.white, lineWidth: width * 0.16).blur(radius: 3)
                // The body blocks light where the legs enter it.
                vertical((rgb(0x1B2F6B, 0), 0), (rgb(0x1B2F6B, 0.08), 0.3), (rgb(0x1B2F6B, 0.3), 0.6), (rgb(0x1B2F6B, 0.7), 0.88))
                    .frame(width: layout.shackleWidth, height: 96)
                    .position(x: layout.body.midX, y: layout.body.minY - 32)
            } else {
                shacklePath.stroke(rgb(0xF4F8FF), lineWidth: width)
            }
        }
        .mask(shacklePath.stroke(lineWidth: width))
    }

    private var deviceShadow: some View {
        ZStack {
            shacklePath.stroke(lineWidth: layout.shackleStroke)
            squircle(layout.bodyRadius).place(layout.body)
        }
        .foregroundColor(rgb(0x06124F))
        .compositingGroup()
        .blur(radius: 26)
        .offset(y: 26)
        .opacity(0.55)
    }

    // MARK: Phone

    private var device: some View {
        ZStack {
            if layout.hasFineDetail { sideButtons }
            squircle(layout.bodyRadius)
                .fill(vertical((.white, 0), (rgb(0xEAF1FC), 0.5), (rgb(0xBCCBE6), 1)))
                .place(layout.body)
            if layout.hasFineDetail {
                squircle(layout.bodyRadius)
                    .strokeBorder(vertical((.white, 0), (rgb(0xFFFFFF, 0.5), 0.5), (rgb(0x7F95C2, 0.8), 1)), lineWidth: 5)
                    .place(layout.body)
            }
            screen
        }
    }

    private var sideButtons: some View {
        let fill = LinearGradient(colors: [rgb(0x8398C2), rgb(0xD5E0F3), rgb(0x8398C2)], startPoint: .leading, endPoint: .trailing)
        return ZStack {
            squircle(5).fill(fill).place(CGRect(x: layout.body.minX - 8, y: 476, width: 16, height: 58))
            squircle(5).fill(fill).place(CGRect(x: layout.body.minX - 8, y: 550, width: 16, height: 58))
            squircle(5).fill(fill).place(CGRect(x: layout.body.maxX - 8, y: 500, width: 16, height: 96))
        }
    }

    private var screen: some View {
        let rect = layout.screen
        let shape = squircle(layout.bodyRadius - layout.bezel)
        return ZStack {
            shape.fill(vertical((rgb(0x15214F), 0), (rgb(0x070C24), 1))).place(rect)
            if layout.hasFineDetail {
                shape.strokeBorder(vertical((rgb(0x000000, 0.7), 0), (rgb(0x3A4F96, 0.7), 1)), lineWidth: 4).place(rect)
                Capsule().fill(.black).place(CGRect(x: rect.midX - 48, y: rect.minY + 30, width: 96, height: 28))
            }
            ForEach(layout.slots.indices, id: \.self) { index in
                slot(leased: layout.slots[index]).place(slotRect(index))
            }
        }
    }

    private func slotRect(_ index: Int) -> CGRect {
        CGRect(
            x: layout.screen.minX + layout.slotInset,
            y: layout.screen.minY + layout.slotTop + CGFloat(index) * (layout.slotHeight + layout.slotGap),
            width: layout.screen.width - layout.slotInset * 2,
            height: layout.slotHeight
        )
    }

    @ViewBuilder
    private func slot(leased: Bool) -> some View {
        let shape = squircle(layout.slotRadius)
        if !layout.hasFineDetail {
            shape.fill(leased ? rgb(0x52C4FF) : rgb(0x44548C))
        } else if leased {
            shape
                .fill(vertical((rgb(0x8BE3FF), 0), (rgb(0x35A6FF), 0.55), (rgb(0x1F7DFF), 1)))
                .overlay(shape.strokeBorder(vertical((.white.opacity(0.8), 0), (.white.opacity(0.05), 0.6)), lineWidth: 3))
                .shadow(color: rgb(0x2E9BFF, 0.6), radius: 16)
        } else {
            shape
                .fill(rgb(0x33427A, 0.75))
                .overlay(shape.strokeBorder(vertical((rgb(0x8FA5E8, 0.2), 0), (rgb(0x8FA5E8, 0.45), 1)), lineWidth: 3))
        }
    }
}

// MARK: - Export

struct IconError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
private func writePNG(pixels: Int, to url: URL) throws {
    let renderer = ImageRenderer(content: AppIconArtwork(layout: .forPixels(pixels)))
    renderer.scale = CGFloat(pixels) / 1024
    guard let image = renderer.cgImage, image.width == pixels, image.height == pixels else {
        throw IconError("Failed to render the \(pixels) px image")
    }
    // Redraw into sRGB so the PNGs do not depend on the color space of this Mac's display.
    guard
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    else { throw IconError("Failed to allocate the \(pixels) px bitmap") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    guard
        let output = context.makeImage(),
        let data = NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:])
    else { throw IconError("Failed to encode the \(pixels) px PNG") }
    try data.write(to: url)
}

@MainActor
private func generateIcon(at output: URL) throws {
    let files = FileManager.default
    let temporary = files.temporaryDirectory.appendingPathComponent("SimlockBarIcon-\(UUID().uuidString)", isDirectory: true)
    let iconset = temporary.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try files.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temporary) }

    for points in [16, 32, 128, 256, 512] {
        try writePNG(pixels: points, to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
        try writePNG(pixels: points * 2, to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
    }

    try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    let iconutil = try Process.run(
        URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", output.path]
    )
    iconutil.waitUntilExit()
    guard iconutil.terminationStatus == 0 else {
        throw IconError("iconutil exited with status \(iconutil.terminationStatus)")
    }
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : root.appendingPathComponent("Resources/AppIcon.icns")

do {
    try MainActor.assumeIsolated { try generateIcon(at: output) }
    print("Generated: \(output.path)")
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
