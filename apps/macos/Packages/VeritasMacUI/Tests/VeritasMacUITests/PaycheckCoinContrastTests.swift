import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// The lesson's draggable paycheck coin, drawn on the To Budget card in every
/// accent, light and dark: its figures read at 4.5:1 on the coin as drawn.
@MainActor
@Suite(.serialized)
struct PaycheckCoinContrastTests {
	static let choices = AccentChoice.samples + [.custom(RGBA(0xffe066)), .custom(RGBA(0x98acff)), .custom(RGBA(0x10101a)), .custom(RGBA(0xffffff))]

	private static func name(_ choice: AccentChoice) -> String {
		switch choice {
		case .preset(let preset): preset.title
		case .custom(let pick): "custom \(pick.hexString)"
		}
	}

	@Test func theCoinsFiguresAreTheCardsFillOnItsOnFill() {
		for choice in Self.choices {
			for dark in [false, true] {
				let figures = choice.palette.fill.value(dark: dark)
				let coin = AccentPalette.onFill.value(dark: dark)
				let ratio = Contrast.ratio(figures, coin)
				#expect(ratio >= 4.5, "\(Self.name(choice)) \(dark ? "dark" : "light"): \(figures.hexString) on \(coin.hexString) is \(String(format: "%.2f", ratio)):1")
			}
		}
	}

	@Test func theCoinReadsInEveryAccentAsDrawn() async throws {
		defer { AccentSelection.shared.choice = .default }
		var failures: [String] = []
		for choice in Self.choices {
			for dark in [false, true] {
				var drawn: (coin: RGBA, figures: RGBA)?
				// Other suites reset the shared accent in parallel, so a drawing counts only if the accent held still.
				for _ in 0..<3 where drawn == nil {
					AccentSelection.shared.choice = choice
					let found = try measure(dark: dark)
					if AccentSelection.shared.choice == choice { drawn = found }
				}
				let (coin, figures) = try #require(drawn, "\(Self.name(choice)) held still for one drawing")
				let ratio = Contrast.ratio(figures, coin)
				if ratio < 4.5 {
					failures.append("\(Self.name(choice)) \(dark ? "dark" : "light"): \(figures.hexString) on \(coin.hexString) is \(String(format: "%.2f", ratio)):1")
				}
			}
		}
		#expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
	}

	/// The coin's own color is the commonest one inside its capsule; the figures are what stands furthest from it.
	/// Only the coin's middle is read, so the card around it can't stand in for the figures.
	private func measure(dark: Bool) throws -> (coin: RGBA, figures: RGBA) {
		let size = CGSize(width: 200, height: 80)
		let card = ZStack {
			Color.accentFill
			PaycheckCoin(amount: "$2,400")
		}
		.frame(width: size.width, height: size.height)
		let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		let host = NSHostingView(rootView: card)
		host.frame.size = size
		window.contentView = host
		window.orderFrontRegardless()
		for _ in 0..<5 {
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
			host.layoutSubtreeIfNeeded()
		}
		let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: rep)
		let pixels = try #require(rep.converting(to: .sRGB, renderingIntent: .default))
		let midY = pixels.pixelsHigh / 2
		var counts: [UInt32: Int] = [:]
		var row: [RGBA] = []
		for y in (midY - pixels.pixelsHigh / 8)...(midY + pixels.pixelsHigh / 8) {
			for x in (pixels.pixelsWide * 7 / 20)..<(pixels.pixelsWide * 13 / 20) {
				guard let color = pixels.colorAt(x: x, y: y) else { continue }
				let value = UInt32(color.redComponent * 255) << 16 | UInt32(color.greenComponent * 255) << 8 | UInt32(color.blueComponent * 255)
				counts[value, default: 0] += 1
				row.append(RGBA(value))
			}
		}
		let coin = RGBA(try #require(counts.max { $0.value < $1.value }).key)
		let figures = try #require(row.max { Contrast.ratio($0, coin) < Contrast.ratio($1, coin) })
		return (coin, figures)
	}
}
