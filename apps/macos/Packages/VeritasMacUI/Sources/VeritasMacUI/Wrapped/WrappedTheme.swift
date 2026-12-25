import SwiftUI
import VeritasDesign
import VeritasKit

/// A moment's colors. This file is the only place Wrapped reaches for a
/// color token, so a new chart palette later changes `surface` and `marks`
/// and nothing else. A card is a solid surface in the brand's own colors, the
/// same in light and dark, so a saved image looks the same wherever it opens.
struct WrappedTheme {
	let background: Color
	let ink: Color
	/// The one highlighted mark per chart.
	let accent: Color
	/// What the chart draws in: ink at three strengths, then the accent.
	let marks: [Color]
	/// December's snow behind the figure: the snow token's dark form on the
	/// brand's indigo, its light form with an edge on the mint.
	let snow: Color
	let snowEdge: Color

	var mark: Color { marks[0] }
	var markSoft: Color { marks[1] }
	var track: Color { marks[2] }

	/// A categorical step: strong ink first, fading, so neighbors stay apart.
	func series(_ index: Int) -> Color { index == 0 ? accent : marks[min(index, marks.count - 1)] }

	private struct Surface {
		let background: ColorToken
		let ink: ColorToken
		let accent: ColorToken
	}

	private static func surface(_ kind: WrappedMoment.Kind) -> Surface {
		let indigo = Surface(background: .brand, ink: .textOnBrand, accent: .moneyAvailableFill)
		let deep = Surface(background: .brandDeep, ink: .textOnBrand, accent: .moneyAvailableFill)
		let mint = Surface(background: .moneyAvailableFill, ink: .textPaper, accent: .brand)
		return switch kind {
		case .opening, .category, .shape: indigo
		case .ledger, .payee, .quietDays, .netWorth: deep
		case .paidDown, .goals: mint
		}
	}

	static func of(_ kind: WrappedMoment.Kind) -> WrappedTheme {
		let surface = surface(kind)
		let ink = Color(rgba: surface.ink.light)
		let isLight = surface.ink == .textPaper
		return WrappedTheme(
			background: Color(rgba: surface.background.light),
			ink: ink,
			accent: Color(rgba: surface.accent.light),
			marks: [ink, ink.opacity(0.55), ink.opacity(0.22)],
			snow: Color(rgba: isLight ? ColorToken.seasonalSnow.light : ColorToken.seasonalSnow.dark),
			snowEdge: Color(rgba: isLight ? ColorToken.seasonalSnowEdge.light : ColorToken.seasonalSnowEdge.dark)
		)
	}

	/// The surface and ink as tokens, for the contrast check.
	static func tokens(_ kind: WrappedMoment.Kind) -> (background: ColorToken, ink: ColorToken, accent: ColorToken) {
		let surface = surface(kind)
		return (surface.background, surface.ink, surface.accent)
	}
}

extension Color {
	init(rgba: RGBA) {
		self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
	}
}

/// Wrapped's type: rounded figures for the numbers, SF for the words.
enum WrappedType {
	static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .rounded).monospacedDigit() }
	static func line(_ size: CGFloat) -> Font { .system(size: size, weight: .bold) }
	static func detail(_ size: CGFloat) -> Font { .system(size: size, weight: .medium) }
	static func chart(_ size: CGFloat = 13) -> Font { .system(size: size, weight: .medium, design: .rounded).monospacedDigit() }
}
