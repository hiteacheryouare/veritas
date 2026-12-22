import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// Both kinds of checkbox Veritas draws, in every accent including Graphite, light and dark:
/// on a page under the window root, in a dialog whose presenter carries the root tint, and in
/// a dialog whose presenter carries nothing. The box must be drawn on the accent's fill and
/// its check must reach 3:1 on it. The box is found by drawing the checkbox on and then off,
/// so a neutral accent is measured the same way as a colored one. Switches aren't measured:
/// in a test process AppKit always draws them inactive, grey in both appearances.
extension AccentSystemControlsTests {
	enum Kind: String, CaseIterable {
		case unstyledCheckbox = "a checkbox with no style"
		case checkbox = "a checkbox with .veritasToggle()"
	}

	enum Place: String, CaseIterable {
		case page = "on a page"
		case dialogFromTintedPresenter = "in a dialog from a tinted view"
		case dialogFromBarePresenter = "in a dialog from the window's outermost view"
	}

	fileprivate struct Control: View {
		let kind: Kind
		let isOn: Bool

		var body: some View {
			let toggle = Toggle("Show balance", isOn: .constant(isOn))
			switch kind {
			case .unstyledCheckbox: toggle
			case .checkbox: toggle.toggleStyle(.checkbox).veritasToggle()
			}
		}
	}

	fileprivate struct Placed: View {
		let kind: Kind
		let place: Place
		let isOn: Bool
		@State private var center = TakeoverCenter()

		var body: some View {
			switch place {
			case .page:
				Control(kind: kind, isOn: isOn)
					.padding(24)
					.frame(width: 520, height: 260)
					.background(.surfaceWindow)
					.veritasRootTint()
			case .dialogFromTintedPresenter:
				TakeoverHost(center: center) {
					PresentedOnce(size: .small) { TakeoverDialog("Widget") { Control(kind: kind, isOn: isOn) } }
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.veritasRootTint()
				}
				.frame(width: 520, height: 260)
			case .dialogFromBarePresenter:
				TakeoverHost(center: center) {
					PresentedOnce(size: .small) { TakeoverDialog("Widget") { Control(kind: kind, isOn: isOn) } }
						.frame(maxWidth: .infinity, maxHeight: .infinity)
				}
				.frame(width: 520, height: 260)
			}
		}
	}

	fileprivate static let markWindows: [Bool: NSWindow] = Dictionary(uniqueKeysWithValues: [false, true].map { dark in
		let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 260), styleMask: [.borderless], backing: .buffered, defer: false)
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.orderFrontRegardless()
		return (dark, window)
	})

	fileprivate func host(_ view: some View, dark: Bool, size: CGSize) throws -> NSHostingView<AnyView> {
		let window = try #require(Self.markWindows[dark])
		let host = NSHostingView(rootView: AnyView(view.environment(\.controlActiveState, .key)))
		host.frame.size = size
		window.setContentSize(size)
		window.contentView = host
		window.makeKey()
		host.layoutSubtreeIfNeeded()
		return host
	}

	/// A drawing as 8-bit sRGB, read straight from memory: `colorAt` per pixel is too slow
	/// for a full window drawn several hundred times.
	fileprivate struct Pixels {
		let width: Int
		let height: Int
		let bytes: [UInt8]

		init(_ rep: NSBitmapImageRep) {
			let width = rep.pixelsWide, height = rep.pixelsHigh
			self.width = width
			self.height = height
			var bytes = [UInt8](repeating: 0, count: width * height * 4)
			bytes.withUnsafeMutableBytes { buffer in
				let context = CGContext(
					data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
					space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
				)!
				context.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: width, height: height))
			}
			self.bytes = bytes
		}

		func matches(_ other: Pixels) -> Bool {
			bytes.count == other.bytes.count && bytes.withUnsafeBytes { a in
				other.bytes.withUnsafeBytes { b in memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 }
			}
		}

		func channels(_ x: Int, _ y: Int) -> (Int, Int, Int) {
			let i = (y * width + x) * 4
			return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
		}

		func color(_ x: Int, _ y: Int) -> RGBA {
			let (r, g, b) = channels(x, y)
			return RGBA(UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b))
		}
	}

	/// Drawn every 20 ms until three drawings in a row match, so a drawing waits only as
	/// long as AppKit takes to settle, up to a second.
	fileprivate func snapshot(_ host: NSView) throws -> Pixels {
		host.layoutSubtreeIfNeeded()
		var last: Pixels?
		var unchanged = 0
		for _ in 0..<50 {
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
			let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: rep)
			let pixels = Pixels(rep)
			unchanged = last.map(pixels.matches) == true ? unchanged + 1 : 0
			if unchanged == 2 { return pixels }
			last = pixels
		}
		return try #require(last)
	}

	fileprivate static func lum(_ c: RGBA) -> Double { Contrast.ratio(c, RGBA(0x000000)) }

	/// The mark's contrast on its box, from the same control drawn on and off. The box is the
	/// largest compact patch of one color among what changed (text that changes with the
	/// control is spread out, and the white mark itself is never the box).
	fileprivate func markContrast(on: Pixels, off: Pixels) -> (box: RGBA, mark: RGBA, ratio: Double)? {
		guard on.width == off.width, on.height == off.height else { return nil }
		var groups: [Int: [(x: Int, y: Int)]] = [:]
		for y in 0..<on.height {
			for x in 0..<on.width {
				let (r, g, b) = on.channels(x, y)
				let (r2, g2, b2) = off.channels(x, y)
				guard abs(r - r2) + abs(g - g2) + abs(b - b2) > 30, min(r, g, b) < 0xf0 else { continue }
				groups[(r >> 4) << 8 | (g >> 4) << 4 | (b >> 4), default: []].append((x, y))
			}
		}
		let patches = groups.values.compactMap { points -> (points: [(x: Int, y: Int)], xs: ClosedRange<Int>, ys: ClosedRange<Int>)? in
			let xs = points.map(\.x), ys = points.map(\.y)
			let (w, h) = (xs.max()! - xs.min()! + 1, ys.max()! - ys.min()! + 1)
			guard points.count >= 20, w <= 120, h <= 80, Double(points.count) / Double(w * h) >= 0.3 else { return nil }
			return (points, xs.min()!...xs.max()!, ys.min()!...ys.max()!)
		}
		guard let patch = patches.max(by: { $0.points.count < $1.points.count }) else { return nil }
		let colors = patch.points.map { on.color($0.x, $0.y) }.sorted { Self.lum($0) < Self.lum($1) }
		let box = colors[colors.count / 2]
		var mark = box
		for y in patch.ys {
			for x in patch.xs {
				let p = on.color(x, y)
				if Self.lum(p) > Self.lum(mark) { mark = p }
			}
		}
		return (box, mark, Contrast.ratio(mark, box))
	}

	/// The box was drawn on the accent's fill (AppKit shifts it a little), not on its ink or the
	/// grey of an inactive control. In light mode most accents' ink and fill nearly match.
	fileprivate static func isOnTheFill(_ box: RGBA, _ palette: AccentPalette, dark: Bool) -> Bool {
		let fill = palette.fill.value(dark: dark), ink = palette.ink.value(dark: dark)
		func distance(_ a: RGBA, _ b: RGBA) -> Double { abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue) }
		return distance(box, fill) < 0.2 && (distance(fill, ink) < 0.2 || distance(box, fill) < distance(box, ink))
	}

	@Test(arguments: Kind.allCases)
	func everyCheckboxIsDrawnOnTheFillWithAReadableCheckInEveryAccentAndPlace(_ kind: Kind) async throws {
		defer { AccentSelection.shared.choice = .default }
		var failures: [String] = []
		var measured = 0
		for preset in AccentPreset.allCases {
			for dark in [true, false] {
				for place in Place.allCases {
					let size = CGSize(width: 520, height: 260)
					var pair: (on: Pixels, off: Pixels)?
					// ToBudgetCardTests resets the shared accent in parallel, so each pair is drawn
					// right after the preset is set, and again if the accent changed under it.
					for _ in 0..<3 where pair == nil {
						AccentSelection.shared.choice = .preset(preset)
						let on = try snapshot(host(Placed(kind: kind, place: place, isOn: true), dark: dark, size: size))
						let off = try snapshot(host(Placed(kind: kind, place: place, isOn: false), dark: dark, size: size))
						if AccentSelection.shared.choice == .preset(preset) { pair = (on, off) }
					}
					await Task.yield()
					let (on, off) = try #require(pair, "\(preset.title) held still for one pair")
					let label = "\(preset.title), \(dark ? "dark" : "light"), \(place.rawValue)"
					guard let found = markContrast(on: on, off: off) else {
						failures.append("\(label): no box drawn")
						continue
					}
					measured += 1
					if !Self.isOnTheFill(found.box, preset.palette, dark: dark) {
						failures.append("\(label): box \(found.box.hexString) isn't on the fill \(preset.palette.fill.value(dark: dark).hexString)")
					}
					if found.ratio < 3 {
						failures.append("\(label): mark \(found.mark.hexString) on box \(found.box.hexString) is \(String(format: "%.2f", found.ratio)):1")
					}
				}
			}
		}
		#expect(measured == AccentPreset.allCases.count * 2 * Place.allCases.count, "every drawing had a box")
		#expect(failures.isEmpty, "\(kind.rawValue):\n\(failures.joined(separator: "\n"))")
	}
}
