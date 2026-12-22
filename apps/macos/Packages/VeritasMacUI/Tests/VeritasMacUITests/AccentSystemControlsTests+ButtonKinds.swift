import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// A prominent button that the system would drain (an inactive window, or disabled in
/// an active one) draws as a solid capsule instead. Disabled, its label must still show
/// on the capsule (the drained glass left it at about 1:1); in either state it takes
/// exactly the glass button's size, so nothing moves when the window changes focus.
/// An extension of `AccentSystemControlsTests` so it runs serialized with the other tests that change the shared accent.
extension AccentSystemControlsTests {
	fileprivate struct DisabledPrimary: View {
		var body: some View {
			Button("Add Transaction") {}
				.buttonStyle(.primary)
				.controlSize(.large)
				.disabled(true)
				.padding(4)
				.background(.surfaceWindow)
				.veritasRootTint()
				.environment(\.appearsActive, true)
		}
	}

	fileprivate func keyWindowBitmap(of view: some View, dark: Bool) async throws -> NSBitmapImageRep {
		let host = NSHostingView(rootView: view)
		host.frame.size = host.fittingSize
		let window = KeyWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFrontRegardless()
		window.makeKey()
		defer { window.orderOut(nil); window.close() }
		for _ in 0..<30 {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(10))
		}
		let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: rep)
		return rep
	}

	/// The capsule is the commonest color inside the button; the label is the color that
	/// stands furthest from it.
	fileprivate func labelContrast(_ rep: NSBitmapImageRep) -> (fill: RGBA, label: RGBA, ratio: Double) {
		var bins: [Int: [RGBA]] = [:]
		var pixels: [RGBA] = []
		let inset = rep.pixelsHigh / 4
		for y in inset..<(rep.pixelsHigh - inset) {
			for x in inset..<(rep.pixelsWide - inset) {
				guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
				let pixel = Self.flat(color)
				pixels.append(pixel)
				let key = Int(pixel.red * 15) << 8 | Int(pixel.green * 15) << 4 | Int(pixel.blue * 15)
				bins[key, default: []].append(pixel)
			}
		}
		let common = bins.values.max { $0.count < $1.count } ?? []
		let fill = common.isEmpty ? RGBA(0) : Self.mean(common)
		let label = pixels.max { Contrast.ratio($0, fill) < Contrast.ratio($1, fill) } ?? fill
		return (fill, label, Contrast.ratio(label, fill))
	}

	fileprivate static func flat(_ color: NSColor) -> RGBA {
		let channels = [color.redComponent, color.greenComponent, color.blueComponent].map { UInt32(min(max(($0 * 255).rounded(), 0), 255)) }
		return RGBA(channels[0] << 16 | channels[1] << 8 | channels[2])
	}

	fileprivate static func mean(_ pixels: [RGBA]) -> RGBA {
		func channel(_ value: (RGBA) -> Double) -> UInt32 {
			UInt32((pixels.map(value).reduce(0, +) / Double(pixels.count) * 255).rounded())
		}
		return RGBA(channel(\.red) << 16 | channel(\.green) << 8 | channel(\.blue))
	}

	@Test func aDisabledPrimaryStillShowsInAnActiveWindow() async throws {
		defer { AccentSelection.shared.choice = .default }
		var failures: [String] = []
		for preset in [AccentPreset.amethyst, .marigold, .graphite] {
			AccentSelection.shared.choice = .preset(preset)
			for dark in [false, true] {
				let found = labelContrast(try await keyWindowBitmap(of: DisabledPrimary(), dark: dark))
				if found.ratio < 2 {
					failures.append("\(preset.title) \(dark ? "dark" : "light"): \(found.label.hexString) on \(found.fill.hexString) is \(String(format: "%.2f", found.ratio)):1")
				}
			}
		}
		#expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
	}

	@Test func theInactivePrimaryTakesTheGlassButtonsSize() {
		for size in [ControlSize.small, .regular, .large, .extraLarge] {
			for title in ["Approve", "Open Read-Only"] {
				let glass = NSHostingView(rootView: Button(title) {}.buttonStyle(.glassProminent).fontWeight(.semibold).controlSize(size)).fittingSize
				let inactive = NSHostingView(rootView: Button(title) {}.buttonStyle(.primary).environment(\.appearsActive, false).controlSize(size)).fittingSize
				let disabled = NSHostingView(rootView: Button(title) {}.buttonStyle(.primary).disabled(true).controlSize(size)).fittingSize
				#expect(inactive == glass, "\(size) \(title): inactive \(inactive), glass \(glass)")
				#expect(disabled == glass, "\(size) \(title): disabled \(disabled), glass \(glass)")
			}
		}
	}
}
