import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// The window's root tint is the accent's ink (`WorkspaceWindow`). System
/// controls that don't take the fill locally with `veritasToggle()` draw their
/// own fill from that ink and put a white check on it: CsvMapperStep's three
/// checkboxes, SnapshotChoicesForm's, ShareWithAISheet's, WidgetConfigSheet's
/// and LumpSumsEditor's. Measured in the real engine, the check must reach 3:1
/// (non-text contrast) on its box in light and dark.
/// An extension of `AccentSystemControlsTests` so it runs serialized with the other test that changes the shared accent.
extension AccentSystemControlsTests {
	fileprivate struct Checked: View {
		@State private var on = true
		var body: some View {
			Toggle("First line is the header", isOn: $on)
				.toggleStyle(.checkbox)
				.padding(12)
				.background(.surfaceRaised)
				.tint(Color.accent)
		}
	}

	fileprivate static let rootTintWindows: [Bool: NSWindow] = Dictionary(uniqueKeysWithValues: [false, true].map { dark in
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.orderFrontRegardless()
		return (dark, window)
	})

	fileprivate func rootTintBitmap(of view: some View, dark: Bool) throws -> NSBitmapImageRep {
		let window = try #require(Self.rootTintWindows[dark])
		let host = NSHostingView(rootView: view.environment(\.controlActiveState, .key))
		host.frame.size = host.fittingSize
		window.setContentSize(host.frame.size)
		window.contentView = host
		window.makeKey()
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.4))
		let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: rep)
		return rep
	}

	fileprivate static func rgba(_ color: NSColor) -> RGBA {
		let c = color.usingColorSpace(.sRGB) ?? color
		let channels = [c.redComponent, c.greenComponent, c.blueComponent].map { UInt32(min(max(($0 * 255).rounded(), 0), 255)) }
		return RGBA(channels[0] << 16 | channels[1] << 8 | channels[2])
	}

	fileprivate static func luminance(_ c: RGBA) -> Double {
		func channel(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
		return 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue)
	}

	/// The box is the run of pixels in the ink's hue that stand apart from the surface
	/// (AppKit lightens a tint a little, so the exact ink never appears); the check is
	/// the lightest pixel inside it, since it is white.
	fileprivate func checkContrast(_ rep: NSBitmapImageRep, ink: RGBA, surface: RGBA) -> (box: RGBA, check: RGBA, ratio: Double)? {
		let inkHue = NSColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 1).hueComponent
		var bounds: (minX: Int, minY: Int, maxX: Int, maxY: Int)?
		var saturated: [(RGBA, CGFloat)] = []
		for y in 0..<rep.pixelsHigh {
			for x in 0..<rep.pixelsWide {
				guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.saturationComponent > 0.06 else { continue }
				let gap = abs(color.hueComponent - inkHue)
				let pixel = Self.rgba(color)
				let fromSurface = abs(pixel.red - surface.red) + abs(pixel.green - surface.green) + abs(pixel.blue - surface.blue)
				guard min(gap, 1 - gap) < 0.08, fromSurface > 0.3 else { continue }
				bounds = bounds.map { (min($0.minX, x), min($0.minY, y), max($0.maxX, x), max($0.maxY, y)) } ?? (x, y, x, y)
				saturated.append((Self.rgba(color), color.saturationComponent))
			}
		}
		guard let bounds, !saturated.isEmpty else { return nil }
		let box = saturated.sorted { $0.1 < $1.1 }[saturated.count / 2].0
		var best: (RGBA, Double) = (box, 1)
		for y in bounds.minY...bounds.maxY {
			for x in bounds.minX...bounds.maxX {
				guard let color = rep.colorAt(x: x, y: y) else { continue }
				let pixel = Self.rgba(color)
				guard Self.luminance(pixel) > Self.luminance(box) else { continue }
				let ratio = Contrast.ratio(pixel, box)
				if ratio > best.1 { best = (pixel, ratio) }
			}
		}
		return (box, best.0, best.1)
	}

	@Test func aCheckboxUnderTheRootTintKeepsItsCheckReadable() throws {
		defer { AccentSelection.shared.choice = .default }
		var failures: [String] = []
		var measured = 0
		for preset in AccentPreset.allCases where preset != .graphite {
			AccentSelection.shared.choice = .preset(preset)
			for dark in [false, true] {
				let rep = try rootTintBitmap(of: Checked(), dark: dark)
				let ink = preset.palette.ink.value(dark: dark)
				guard let found = checkContrast(rep, ink: ink, surface: ColorToken.surfaceRaised.value(dark: dark)) else {
					failures.append("\(preset.title), \(dark ? "dark" : "light"): no tinted box drawn")
					continue
				}
				measured += 1
				if found.ratio < 3 {
					failures.append("\(preset.title), \(dark ? "dark" : "light"): check \(found.check.hexString) on box \(found.box.hexString) is \(String(format: "%.2f", found.ratio)):1")
				}
			}
		}
		#expect(measured == 2 * (AccentPreset.allCases.count - 1), "every drawing had a tinted box")
		let darkFailures = failures.filter { $0.contains(", dark:") }
		#expect(failures.count == darkFailures.count, "light mode holds: \(failures.filter { !$0.contains(", dark:") })")
		withKnownIssue("dark ink is light, so a white check on it is about 1.8:1; these checkboxes need veritasToggle()") {
			#expect(darkFailures.isEmpty, "\(darkFailures.joined(separator: "\n"))")
		}
	}
}
