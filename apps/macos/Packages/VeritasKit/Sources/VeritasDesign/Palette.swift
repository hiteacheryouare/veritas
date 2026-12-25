import SwiftUI

public extension ColorToken {
	static let surfaceWindow = ColorToken(light: RGBA(0xf3f3f6), dark: RGBA(0x1e1e22))
	static let surfaceSidebar = ColorToken(light: RGBA(0xeceef3, alpha: 0.78), dark: RGBA(0x2c2d34, alpha: 0.72))
	static let surfaceGrouped = ColorToken(light: RGBA(0xfcfcfd), dark: RGBA(0x27272c))
	static let surfaceRaised = ColorToken(light: RGBA(0xfbfbfc), dark: RGBA(0x2e2e34))
	static let surfaceField = ColorToken(light: RGBA(0xfdfdfe), dark: RGBA(0x1a1a1e))
	static let surfacePaper = ColorToken(light: RGBA(0xfcfcfa), dark: RGBA(0xf4f4f1))
	static let surfaceScrim = ColorToken(light: RGBA(0x000000, alpha: 0.5), dark: RGBA(0x000000, alpha: 0.65))
	static let surfaceHover = ColorToken(light: RGBA(0x14161e, alpha: 0.04), dark: RGBA(0xf0f0fa, alpha: 0.05))
	static let surfaceControl = ColorToken(light: RGBA(0xfafafc, alpha: 0.85), dark: RGBA(0x3c3d44, alpha: 0.8))
	static let edgeWindow = ColorToken(light: RGBA(0x14161e, alpha: 0.12), dark: RGBA(0xf0f0fa, alpha: 0.12))
	static let edgeSidebar = ColorToken(light: RGBA(0xfafafc, alpha: 0.7), dark: RGBA(0xf0f0fa, alpha: 0.08))
	static let edgeGrouped = ColorToken(light: RGBA(0x14161e, alpha: 0.07), dark: RGBA(0xf0f0fa, alpha: 0.06))
	static let edgeControl = ColorToken(light: RGBA(0x14161e, alpha: 0.1), dark: RGBA(0xf0f0fa, alpha: 0.1))
	static let separator = ColorToken(light: RGBA(0x14161e, alpha: 0.08), dark: RGBA(0xf0f0fa, alpha: 0.08))
	static let textPrimary = ColorToken(light: RGBA(0x1c1c21), dark: RGBA(0xececf0))
	static let textSecondary = ColorToken(light: RGBA(0x5d5d66), dark: RGBA(0xb0b0b9))
	static let textTertiary = ColorToken(light: RGBA(0x5f5f68), dark: RGBA(0xafafb7))
	static let textPaper = ColorToken(light: RGBA(0x23232a), dark: RGBA(0x23232a))
	/// The accent as text, a symbol or a link: `accent-ink`, the app's root tint.
	static var accent: ColorToken { AccentSelection.shared.palette.ink }
	static var accentFill: ColorToken { AccentSelection.shared.palette.fill }
	static var accentGlassFill: ColorToken { AccentSelection.shared.palette.glassFill }
	static let dangerGlassFill = ColorToken.tone(.danger, .fill).underGlass
	static var accentSoft: ColorToken { AccentSelection.shared.palette.soft }
	static let surfaceSelected = ColorToken(light: RGBA(0x14161e, alpha: 0.08), dark: RGBA(0xf0f0fa, alpha: 0.12))
	static let surfaceScrimOpaque = ColorToken(light: RGBA(0x000000, alpha: 0.65), dark: RGBA(0x000000, alpha: 0.8))
	static var focusRing: ColorToken { AccentSelection.shared.palette.ink }
	/// `accent-on-fill`.
	static let textOnAccent = AccentPalette.onFill
	static let brandSecondary = ColorToken(light: RGBA(0x00688b), dark: RGBA(0x59bbe6))
	static let brandSecondaryFill = ColorToken(light: RGBA(0x007ea7), dark: RGBA(0x007ea7))
	static let brand = ColorToken(light: RGBA(0x23169c), dark: RGBA(0x23169c))
	static let textOnBrand = ColorToken(light: RGBA(0xf5f5f7), dark: RGBA(0xf5f5f7))
	static let brandDeep = ColorToken(light: RGBA(0x1b107e), dark: RGBA(0x120a4e))
	static let textOnBrandSecondary = ColorToken(light: RGBA(0xcfcbf2), dark: RGBA(0xcfcbf2))
	static let toBudgetOver = ColorToken(light: RGBA(0x8e0b20), dark: RGBA(0x8e0b20))
	static let toBudgetDone = ColorToken(light: RGBA(0x007ea7), dark: RGBA(0x007ea7))
	static let textOnToBudgetDone = ColorToken(light: RGBA(0xffffff), dark: RGBA(0xffffff))
	static let shadow = ColorToken(light: RGBA(0x000000, alpha: 0.18), dark: RGBA(0x000000, alpha: 0.4))
	static let shadowSoft = ColorToken(light: RGBA(0x000000, alpha: 0.06), dark: RGBA(0x000000, alpha: 0.28))
	/// `danger-ink`, for form errors and destructive labels. Never an amount: amounts use `moneyOverspent`.
	static var danger: ColorToken { ToneSlots.danger.ink }
	static let track = ColorToken(light: RGBA(0x14161e, alpha: 0.08), dark: RGBA(0xf0f0fa, alpha: 0.09))
	static let moneyAvailable = ColorToken(light: RGBA(0x036f46), dark: RGBA(0x56e39f))
	static let moneyAvailableFill = ColorToken(light: RGBA(0x56e39f), dark: RGBA(0x56e39f))
	static let moneyLow = ColorToken(light: RGBA(0x7c5b02), dark: RGBA(0xf5b700))
	static let moneyLowFill = ColorToken(light: RGBA(0xf5b700), dark: RGBA(0xf5b700))
	static let moneyOverspent = ColorToken(light: RGBA(0xc30225), dark: RGBA(0xff908a))
	static let moneyOverspentFill = ColorToken(light: RGBA(0xdb162f), dark: RGBA(0xdb162f))
	static let moneyIncome = ColorToken(light: RGBA(0x00688b), dark: RGBA(0x59bbe6))
	static let moneyIncomeFill = ColorToken(light: RGBA(0x007ea7), dark: RGBA(0x007ea7))
	static let moneyNeutral = ColorToken(light: RGBA(0x5f5f68), dark: RGBA(0xafafb7))
	static let chartExpense = ColorToken(light: RGBA(0x6e6e78), dark: RGBA(0xa5a5ae))
	static let chartExpenseSoft = ColorToken(light: RGBA(0x6e6e78, alpha: 0.28), dark: RGBA(0xa5a5ae, alpha: 0.3))
	static let chartSavings = ColorToken(light: RGBA(0x56e39f), dark: RGBA(0x56e39f))
	static let chartDebtPaydown = ColorToken(light: RGBA(0x8b5e34), dark: RGBA(0xc99a6b))
	static let chartUnallocated = ColorToken(light: RGBA(0x007ea7, alpha: 0.35), dark: RGBA(0x007ea7, alpha: 0.4))
	static let chartBand = ColorToken(light: RGBA(0x3a3a42, alpha: 0.2), dark: RGBA(0xe2e2e8, alpha: 0.2))
	static let chartGrid = ColorToken(light: RGBA(0x14161e, alpha: 0.07), dark: RGBA(0xf0f0fa, alpha: 0.07))
	static let chartBaseline = ColorToken(light: RGBA(0x3a3a42), dark: RGBA(0xe2e2e8))
	static let chartSeries1 = ColorToken(light: RGBA(0xb83f6a), dark: RGBA(0xc24973))
	static let chartSeries2 = ColorToken(light: RGBA(0x15bdfc), dark: RGBA(0x12ace6))
	static let chartSeries3 = ColorToken(light: RGBA(0xab5803), dark: RGBA(0xb75f0b))
	static let chartSeries4 = ColorToken(light: RGBA(0x1cc6c2), dark: RGBA(0x02b5b2))
	static let chartSeries5 = ColorToken(light: RGBA(0x3a6cce), dark: RGBA(0x4376d8))
	static let chartSeries6 = ColorToken(light: RGBA(0x9dbd37), dark: RGBA(0x8ead20))
	/// Decoration only, for the seasonal layers: never text, never money.
	static let seasonalSnow = ColorToken(light: RGBA(0xffffff), dark: RGBA(0xeef1ff))
	static let seasonalSnowEdge = ColorToken(light: RGBA(0x2e3656, alpha: 0.3), dark: RGBA(0x000000, alpha: 0))
	static let seasonalLeafRust = ColorToken(light: RGBA(0xb4532a), dark: RGBA(0xb4532a))
	static let seasonalLeafOchre = ColorToken(light: RGBA(0xc8901e), dark: RGBA(0xc8901e))
	static let seasonalLeafUmber = ColorToken(light: RGBA(0x8a5a2b), dark: RGBA(0x8a5a2b))
	static let seasonalLeafOlive = ColorToken(light: RGBA(0x8c8a32), dark: RGBA(0x8c8a32))
	static let confettiSky = ColorToken(light: RGBA(0x59bbe6), dark: RGBA(0x59bbe6))
	static let seasonalSpark = ColorToken(light: RGBA(0xd4931c), dark: RGBA(0xf5c04a))
	static let seasonalLeaves: [ColorToken] = [.seasonalLeafRust, .seasonalLeafOchre, .seasonalLeafUmber, .seasonalLeafOlive]
}

public extension ShapeStyle where Self == Color {
	static var surfaceWindow: Color { Color(ColorToken.surfaceWindow) }
	static var surfaceSidebar: Color { Color(ColorToken.surfaceSidebar) }
	static var surfaceGrouped: Color { Color(ColorToken.surfaceGrouped) }
	static var surfaceRaised: Color { Color(ColorToken.surfaceRaised) }
	static var surfaceField: Color { Color(ColorToken.surfaceField) }
	static var surfacePaper: Color { Color(ColorToken.surfacePaper) }
	static var surfaceScrim: Color { Color(ColorToken.surfaceScrim) }
	static var surfaceHover: Color { Color(ColorToken.surfaceHover) }
	static var surfaceControl: Color { Color(ColorToken.surfaceControl) }
	static var edgeWindow: Color { Color(ColorToken.edgeWindow) }
	static var edgeSidebar: Color { Color(ColorToken.edgeSidebar) }
	static var edgeGrouped: Color { Color(ColorToken.edgeGrouped) }
	static var edgeControl: Color { Color(ColorToken.edgeControl) }
	static var separator: Color { Color(ColorToken.separator) }
	static var textPrimary: Color { Color(ColorToken.textPrimary) }
	static var textSecondary: Color { Color(ColorToken.textSecondary) }
	static var textTertiary: Color { Color(ColorToken.textTertiary) }
	static var textPaper: Color { Color(ColorToken.textPaper) }
	static var accent: Color { Color(ColorToken.accent) }
	static var accentFill: Color { Color(ColorToken.accentFill) }
	static var accentGlassFill: Color { Color(ColorToken.accentGlassFill) }
	static var dangerGlassFill: Color { Color(ColorToken.dangerGlassFill) }
	static var accentSoft: Color { Color(ColorToken.accentSoft) }
	static var surfaceSelected: Color { Color(ColorToken.surfaceSelected) }
	static var surfaceScrimOpaque: Color { Color(ColorToken.surfaceScrimOpaque) }
	static var focusRing: Color { Color(ColorToken.focusRing) }
	static var textOnAccent: Color { Color(ColorToken.textOnAccent) }
	static var brandSecondary: Color { Color(ColorToken.brandSecondary) }
	static var brandSecondaryFill: Color { Color(ColorToken.brandSecondaryFill) }
	static var brand: Color { Color(ColorToken.brand) }
	static var textOnBrand: Color { Color(ColorToken.textOnBrand) }
	static var brandDeep: Color { Color(ColorToken.brandDeep) }
	static var textOnBrandSecondary: Color { Color(ColorToken.textOnBrandSecondary) }
	static var toBudgetOver: Color { Color(ColorToken.toBudgetOver) }
	static var toBudgetDone: Color { Color(ColorToken.toBudgetDone) }
	static var textOnToBudgetDone: Color { Color(ColorToken.textOnToBudgetDone) }
	static var shadow: Color { Color(ColorToken.shadow) }
	static var shadowSoft: Color { Color(ColorToken.shadowSoft) }
	static var danger: Color { Color(ColorToken.danger) }
	static var track: Color { Color(ColorToken.track) }
	static var moneyAvailable: Color { Color(ColorToken.moneyAvailable) }
	static var moneyAvailableFill: Color { Color(ColorToken.moneyAvailableFill) }
	static var moneyLow: Color { Color(ColorToken.moneyLow) }
	static var moneyLowFill: Color { Color(ColorToken.moneyLowFill) }
	static var moneyOverspent: Color { Color(ColorToken.moneyOverspent) }
	static var moneyOverspentFill: Color { Color(ColorToken.moneyOverspentFill) }
	static var moneyIncome: Color { Color(ColorToken.moneyIncome) }
	static var moneyIncomeFill: Color { Color(ColorToken.moneyIncomeFill) }
	static var moneyNeutral: Color { Color(ColorToken.moneyNeutral) }
	static var chartExpense: Color { Color(ColorToken.chartExpense) }
	static var chartExpenseSoft: Color { Color(ColorToken.chartExpenseSoft) }
	static var chartSavings: Color { Color(ColorToken.chartSavings) }
	static var chartDebtPaydown: Color { Color(ColorToken.chartDebtPaydown) }
	static var chartUnallocated: Color { Color(ColorToken.chartUnallocated) }
	static var chartBand: Color { Color(ColorToken.chartBand) }
	static var chartGrid: Color { Color(ColorToken.chartGrid) }
	static var chartBaseline: Color { Color(ColorToken.chartBaseline) }
	static var chartSeries1: Color { Color(ColorToken.chartSeries1) }
	static var chartSeries2: Color { Color(ColorToken.chartSeries2) }
	static var chartSeries3: Color { Color(ColorToken.chartSeries3) }
	static var chartSeries4: Color { Color(ColorToken.chartSeries4) }
	static var chartSeries5: Color { Color(ColorToken.chartSeries5) }
	static var chartSeries6: Color { Color(ColorToken.chartSeries6) }
	static var seasonalSnow: Color { Color(ColorToken.seasonalSnow) }
	static var seasonalSnowEdge: Color { Color(ColorToken.seasonalSnowEdge) }
	static var seasonalSpark: Color { Color(ColorToken.seasonalSpark) }
	static var confettiSky: Color { Color(ColorToken.confettiSky) }
}

extension ColorToken {
	static let byName: [String: ColorToken] = toneNames.merging(fixedNames) { $1 }

	static var toneNames: [String: ColorToken] {
		var names: [String: ColorToken] = [:]
		for tone in Tone.allCases {
			let slots = tone == .accent ? AccentPalette.amethyst.slots : tone.slots
			for slot in ToneSlot.allCases {
				names["\(tone.rawValue)-\(slot.rawValue)"] = slots[slot]
			}
		}
		return names
	}

	static let fixedNames: [String: ColorToken] = [
		"surface-window": .surfaceWindow,
		"surface-sidebar": .surfaceSidebar,
		"surface-grouped": .surfaceGrouped,
		"surface-raised": .surfaceRaised,
		"surface-field": .surfaceField,
		"surface-paper": .surfacePaper,
		"surface-scrim": .surfaceScrim,
		"surface-hover": .surfaceHover,
		"surface-control": .surfaceControl,
		"edge-window": .edgeWindow,
		"edge-sidebar": .edgeSidebar,
		"edge-grouped": .edgeGrouped,
		"edge-control": .edgeControl,
		"separator": .separator,
		"text-primary": .textPrimary,
		"text-secondary": .textSecondary,
		"text-tertiary": .textTertiary,
		"text-paper": .textPaper,
		"surface-selected": .surfaceSelected,
		"surface-scrim-opaque": .surfaceScrimOpaque,
		"focus-ring": AccentPalette.amethyst.ink,
		"accent-soft": AccentPalette.amethyst.soft,
		"accent-fill-glass": AccentPalette.amethyst.glassFill,
		"danger-fill-glass": .dangerGlassFill,
		"brand-secondary": .brandSecondary,
		"brand-secondary-fill": .brandSecondaryFill,
		"brand": .brand,
		"text-on-brand": .textOnBrand,
		"brand-deep": .brandDeep,
		"text-on-brand-secondary": .textOnBrandSecondary,
		"to-budget-over": .toBudgetOver,
		"to-budget-done": .toBudgetDone,
		"text-on-to-budget-done": .textOnToBudgetDone,
		"shadow": .shadow,
		"shadow-soft": .shadowSoft,
		"track": .track,
		"money-available": .moneyAvailable,
		"money-available-fill": .moneyAvailableFill,
		"money-low": .moneyLow,
		"money-low-fill": .moneyLowFill,
		"money-overspent": .moneyOverspent,
		"money-overspent-fill": .moneyOverspentFill,
		"money-income": .moneyIncome,
		"money-income-fill": .moneyIncomeFill,
		"money-neutral": .moneyNeutral,
		"chart-expense": .chartExpense,
		"chart-expense-soft": .chartExpenseSoft,
		"chart-savings": .chartSavings,
		"chart-debt-paydown": .chartDebtPaydown,
		"chart-unallocated": .chartUnallocated,
		"chart-band": .chartBand,
		"chart-grid": .chartGrid,
		"chart-baseline": .chartBaseline,
		"chart-series-1": .chartSeries1,
		"chart-series-2": .chartSeries2,
		"chart-series-3": .chartSeries3,
		"chart-series-4": .chartSeries4,
		"chart-series-5": .chartSeries5,
		"chart-series-6": .chartSeries6,
		"seasonal-snow": .seasonalSnow,
		"seasonal-snow-edge": .seasonalSnowEdge,
		"seasonal-leaf-rust": .seasonalLeafRust,
		"seasonal-leaf-ochre": .seasonalLeafOchre,
		"seasonal-leaf-umber": .seasonalLeafUmber,
		"seasonal-leaf-olive": .seasonalLeafOlive,
		"seasonal-spark": .seasonalSpark,
		"confetti-sky": .confettiSky,
	]
}
