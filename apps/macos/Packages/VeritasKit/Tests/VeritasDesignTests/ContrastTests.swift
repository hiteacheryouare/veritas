import Foundation
import Testing
import VeritasDesign

/// WCAG AA for every token pair the app draws: 4.5:1 for text and small icons,
/// 3:1 for focus rings, selection marks and other UI. Translucent surfaces are
/// composited over what they sit on, and rows that tint with the accent when
/// selected count as surfaces of their own.
struct ContrastTests {
	enum Use: Double {
		case text = 4.5
		case ui = 3
	}

	struct Pair: CustomStringConvertible {
		let name: String
		let foreground: RGBA
		let background: RGBA
		let use: Use
		var ratio: Double { Contrast.ratio(foreground, background) }
		var description: String { "\(name): \(String(format: "%.2f", ratio)) (needs \(use.rawValue))" }
	}

	static let opaqueSurfaces: [(String, ColorToken)] = [
		("window", .surfaceWindow), ("grouped", .surfaceGrouped), ("raised", .surfaceRaised), ("field", .surfaceField)
	]

	static let textTokens: [(String, ColorToken)] = [
		("text-primary", .textPrimary), ("text-secondary", .textSecondary), ("text-tertiary", .textTertiary),
		("money-neutral", .moneyNeutral), ("money-available", .moneyAvailable), ("money-low", .moneyLow),
		("money-overspent", .moneyOverspent), ("money-income", .moneyIncome), ("brand-secondary", .brandSecondary), ("accent", .accent)
	]

	static func surfaces(dark: Bool) -> [(String, RGBA)] {
		var result: [(String, RGBA)] = []
		for (name, token) in opaqueSurfaces {
			let surface = token.value(dark: dark)
			result.append((name, surface))
			result.append(("\(name) selected", Contrast.over(ColorToken.accentSoft.value(dark: dark), surface)))
			result.append(("\(name) hover", Contrast.over(ColorToken.surfaceHover.value(dark: dark), surface)))
		}
		return result
	}

	static func pairs() -> [Pair] {
		var pairs: [Pair] = []
		for dark in [false, true] {
			let mode = dark ? "dark" : "light"
			for (textName, text) in textTokens {
				for (surfaceName, surface) in surfaces(dark: dark) {
					pairs.append(Pair(name: "\(textName) on \(surfaceName), \(mode)", foreground: text.value(dark: dark), background: surface, use: .text))
				}
			}
			for (surfaceName, token) in opaqueSurfaces {
				let surface = token.value(dark: dark)
				pairs.append(Pair(name: "focus-ring on \(surfaceName), \(mode)", foreground: ColorToken.focusRing.value(dark: dark), background: surface, use: .ui))
				if !dark {
					pairs.append(Pair(name: "accent-fill on \(surfaceName), \(mode)", foreground: ColorToken.accentFill.value(dark: dark), background: surface, use: .ui))
				}
			}
			let sidebar = Self.sidebar(dark: dark)
			let sidebarSelected = Contrast.over(ColorToken.surfaceSelected.value(dark: dark), sidebar)
			for (textName, text) in textTokens {
				pairs.append(Pair(name: "\(textName) on the sidebar, \(mode)", foreground: text.value(dark: dark), background: sidebar, use: .text))
				pairs.append(Pair(name: "\(textName) on the selected sidebar row, \(mode)", foreground: text.value(dark: dark), background: sidebarSelected, use: .text))
			}
			// A selected row in a dialog's list or table is surface-selected over its card or over the dialog.
			// On the dialog a selected row's words are text-primary; the other inks fall under 4.5:1 there in dark.
			for (surfaceName, token) in [("grouped", ColorToken.surfaceGrouped), ("raised", .surfaceRaised)] {
				let selected = Contrast.over(ColorToken.surfaceSelected.value(dark: dark), token.value(dark: dark))
				for (textName, text) in textTokens where surfaceName == "grouped" || textName == "text-primary" {
					pairs.append(Pair(name: "\(textName) on a selected row over \(surfaceName), \(mode)", foreground: text.value(dark: dark), background: selected, use: .text))
				}
			}
			// RuleApplySheet tints a row that changes a reconciled balance with money-low at 8%.
			for (surfaceName, token) in [("raised", ColorToken.surfaceRaised), ("window", .surfaceWindow)] {
				let tinted = Contrast.over(Self.tint(ColorToken.moneyLow.value(dark: dark), 0.08), token.value(dark: dark))
				for (textName, text) in textTokens {
					pairs.append(Pair(name: "\(textName) on a reconciled-warning row over \(surfaceName), \(mode)", foreground: text.value(dark: dark), background: tinted, use: .text))
				}
			}
			for fill in ColorToken.chartEdges.map(\.fill) + [.chartSavings, .brandSecondaryFill] {
				for surface in ColorToken.chartSurfaces {
					pairs.append(Pair(name: "chart edge of \(fill) on \(surface), \(mode)", foreground: fill.chartEdge.value(dark: dark), background: surface.value(dark: dark), use: .ui))
					pairs.append(Pair(name: "chart mark of \(fill) on \(surface), \(mode)", foreground: fill.chartMark.value(dark: dark), background: surface.value(dark: dark), use: .ui))
				}
			}
			pairs.append(Pair(name: "text-on-accent on accent-fill, \(mode)", foreground: ColorToken.textOnAccent.value(dark: dark), background: ColorToken.accentFill.value(dark: dark), use: .text))
			pairs.append(Pair(name: "text-on-accent on to-budget-over, \(mode)", foreground: ColorToken.textOnAccent.value(dark: dark), background: ColorToken.toBudgetOver.value(dark: dark), use: .text))
			pairs.append(Pair(name: "text-on-to-budget-done on to-budget-done, \(mode)", foreground: ColorToken.textOnToBudgetDone.value(dark: dark), background: ColorToken.toBudgetDone.value(dark: dark), use: .text))
			pairs.append(Pair(name: "text-on-brand on brand, \(mode)", foreground: ColorToken.textOnBrand.value(dark: dark), background: ColorToken.brand.value(dark: dark), use: .text))
		}
		for dark in [false, true] {
			let mode = dark ? "dark" : "light"
			for (groundName, ground) in [("brand", ColorToken.brand), ("brand-deep", .brandDeep)] {
				let surface = ground.value(dark: dark)
				for (textName, text) in [("text-on-brand", ColorToken.textOnBrand), ("text-on-brand-secondary", .textOnBrandSecondary)] {
					pairs.append(Pair(name: "\(textName) on \(groundName) (the splash), \(mode)", foreground: text.value(dark: dark), background: surface, use: .text))
				}
				// The splash buttons' labels are text-on-brand; the secondary sentence never sits on a button.
				for alpha in [0.14, 0.24] {
					let button = Contrast.over(RGBA(0xffffff, alpha: alpha), surface)
					pairs.append(Pair(name: "text-on-brand on a splash button (\(alpha)) over \(groundName), \(mode)", foreground: ColorToken.textOnBrand.value(dark: dark), background: button, use: .text))
				}
			}
		}
		for paper in [ColorToken.surfacePaper.light, ColorToken.surfacePaper.dark] {
			pairs.append(Pair(name: "money-overspent (light) on paper", foreground: ColorToken.moneyOverspent.light, background: paper, use: .text))
		}
		pairs.append(Pair(name: "money-available-fill on brand (Wrapped's highlight bar)", foreground: ColorToken.moneyAvailableFill.light, background: ColorToken.brand.light, use: .ui))
		return pairs
	}

	@Test func everyTokenPairMeetsItsThreshold() {
		for pair in Self.pairs() {
			#expect(pair.ratio >= pair.use.rawValue, "\(pair)")
		}
	}

	static func tint(_ color: RGBA, _ alpha: Double) -> RGBA {
		let channels = [color.red, color.green, color.blue].map { UInt32(($0 * 255).rounded()) }
		return RGBA(channels[0] << 16 | channels[1] << 8 | channels[2], alpha: alpha)
	}

	static func sidebar(dark: Bool) -> RGBA {
		Contrast.over(ColorToken.surfaceSidebar.value(dark: dark), dark ? ColorToken.surfaceWindow.dark : RGBA(0xffffff))
	}

	@Test func theSelectedSidebarRowKeepsPrimaryTextAt7To1() {
		for dark in [false, true] {
			let sidebar = Self.sidebar(dark: dark)
			let selected = Contrast.over(ColorToken.surfaceSelected.value(dark: dark), sidebar)
			#expect(Contrast.ratio(ColorToken.textPrimary.value(dark: dark), selected) >= 7, "dark \(dark)")
		}
	}

	/// Chart marks keep Ryan's exact fill wherever it reaches 3:1 and fall back to the edge only where it doesn't.
	@Test func chartMarksKeepTheBrandFillWhereItReaches3To1() {
		#expect(ColorToken.moneyIncomeFill.chartMark.light == RGBA(0x007ea7))
		#expect(ColorToken.moneyIncomeFill.chartMark.dark == ColorToken.moneyIncome.dark, "dashboard cards are raised, where #007ea7 is under 3:1 in dark mode")
		#expect(ColorToken.moneyAvailableFill.chartMark.dark == RGBA(0x56e39f))
		#expect(ColorToken.moneyLowFill.chartMark.dark == RGBA(0xf5b700))
		#expect(ColorToken.moneyAvailableFill.chartMark.light == ColorToken.moneyAvailable.light)
		#expect(ColorToken.chartExpense.chartEdge == .chartExpense)
	}

	/// The To Budget card's text at the strengths it is drawn: full strength everywhere, for every
	/// accent's fill (derived fills sit near 4.65:1, so 85% would fail), and every strength over the card's
	/// hover wash, which darkens the fill (the scrim at 20%) so the light ink gains contrast. The all-assigned teal draws full strength only: 85% is 3.79:1 there.
	static func toBudgetCardPairs() -> [Pair] {
		var cards: [(String, ColorToken, ColorToken, [Double])] = AccentPreset.allCases.map { ("\($0.title) card", $0.palette.fill, .textOnAccent, [1]) }
		cards.append(("overbudgeted card", .toBudgetOver, .textOnAccent, [1]))
		cards.append(("all-assigned card", .toBudgetDone, .textOnToBudgetDone, [1]))
		var pairs: [Pair] = []
		for dark in [false, true] {
			let mode = dark ? "dark" : "light"
			for (name, fill, ink, strengths) in cards {
				let base = fill.value(dark: dark)
				let wash = ColorToken.surfaceScrim.value(dark: dark)
				let hovered = Contrast.over(wash.with(alpha: wash.alpha * 0.2), base)
				for (state, ground) in [("", base), (" hovered", hovered)] {
					for strength in strengths {
						let text = Contrast.over(ink.value(dark: dark).with(alpha: strength), ground)
						pairs.append(Pair(name: "ink at \(strength) on the \(name)\(state), \(mode)", foreground: text, background: ground, use: .text))
					}
				}
			}
		}
		return pairs
	}

	@Test func theToBudgetCardTextMeetsAAAtEveryStrengthItIsDrawn() {
		for pair in Self.toBudgetCardPairs() {
			#expect(pair.ratio >= pair.use.rawValue, "\(pair)")
		}
	}

	@Test func theAllAssignedTealWouldFailAtTheOldReducedStrengths() {
		for strength in [0.85, 0.9] {
			let ink = Contrast.over(ColorToken.textOnToBudgetDone.value(dark: false).with(alpha: strength), ColorToken.toBudgetDone.light)
			#expect(Contrast.ratio(ink, ColorToken.toBudgetDone.light) < Use.text.rawValue, "\(strength)")
		}
	}

	static let seriesNames = ["raspberry", "sky", "copper", "aqua", "cobalt", "lime"]

	/// Chart series and every accent's fill against the surfaces they sit on, at 3:1.
	static func graphicPairs() -> [Pair] {
		var pairs: [Pair] = []
		for dark in [false, true] {
			let mode = dark ? "dark" : "light"
			for (index, series) in ChartPalette.series.enumerated() {
				for (surfaceName, surface) in [("window", ColorToken.surfaceWindow), ("grouped", .surfaceGrouped), ("raised", .surfaceRaised)] {
					pairs.append(Pair(name: "\(Self.seriesNames[index]) on \(surfaceName), \(mode)", foreground: series.value(dark: dark), background: surface.value(dark: dark), use: .ui))
				}
			}
			for preset in AccentPreset.allCases {
				for (surfaceName, surface) in Self.opaqueSurfaces {
					pairs.append(Pair(name: "\(preset.title) accent fill on \(surfaceName), \(mode)", foreground: preset.palette.fill.value(dark: dark), background: surface.value(dark: dark), use: .ui))
				}
			}
		}
		return pairs
	}

	/// The pairs that are under 3:1 by decision. Light sky, aqua and lime, and dark copper and
	/// raspberry on the raised surface, are the approved palette's (design/tokens.md, Chart palette):
	/// charts name them in legends and tables. A dark accent fill needs no 3:1 against a surface,
	/// because what sits on it is text at 4.5:1 or better.
	static let approvedGraphicExceptions: Set<String> = [
		"aqua on grouped, light",
		"aqua on raised, light",
		"aqua on window, light",
		"lime on grouped, light",
		"lime on raised, light",
		"lime on window, light",
		"sky on grouped, light",
		"sky on raised, light",
		"sky on window, light",
		"copper on raised, dark",
		"raspberry on raised, dark"
	]

	@Test func everyChartSeriesAndAccentFillReaches3To1OrIsAnApprovedException() {
		var below: Set<String> = []
		for pair in Self.graphicPairs() where pair.ratio < pair.use.rawValue && !Self.isDarkAccentFill(pair.name) {
			below.insert(pair.name)
		}
		#expect(below.subtracting(Self.approvedGraphicExceptions).isEmpty, "\(below.subtracting(Self.approvedGraphicExceptions).sorted())")
		#expect(Self.approvedGraphicExceptions.subtracting(below).isEmpty, "an exception that now passes should be removed: \(Self.approvedGraphicExceptions.subtracting(below).sorted())")
	}

	/// A dark accent fill needs no 3:1 against a surface: what sits on it is text at 4.5:1 or better.
	static func isDarkAccentFill(_ name: String) -> Bool {
		name.contains(" accent fill on ") && name.hasSuffix(", dark")
	}

	/// Every fixed tone's nine slots (design/system.md §7): ink 4.5:1 and ink-strong 7:1 on
	/// every surface, on-fill on fill, text and ink on both washes, ring and mark 3:1.
	@Test func everyToneFillsItsSlotsReadably() {
		var failures: [String] = []
		for tone in Tone.allCases where tone != .accent {
			let slots = tone.slots
			for dark in [false, true] {
				let mode = dark ? "dark" : "light"
				for surface in ContrastSurfaces.all(dark: dark, soft: ColorToken.accentSoft.value(dark: dark)) {
					let pairs: [(String, RGBA, Double)] = [
						("ink", slots.ink.value(dark: dark), 4.5), ("ink-strong", slots.inkStrong.value(dark: dark), 7), ("ring", slots.ring.value(dark: dark), 3)
					]
					for (slot, color, floor) in pairs where Contrast.ratio(color, surface.color) < floor {
						failures.append("\(tone) \(slot) on \(surface.name), \(mode)")
					}
				}
				for surface in Self.opaqueSurfaces.prefix(3) where Contrast.ratio(slots.mark.value(dark: dark), surface.1.value(dark: dark)) < 3 {
					failures.append("\(tone) mark on \(surface.0), \(mode)")
				}
				if Contrast.ratio(slots.onFill.value(dark: dark), slots.fill.value(dark: dark)) < 4.5 {
					failures.append("\(tone) on-fill, \(mode)")
				}
				for (wash, texts) in [(slots.wash, [ColorToken.textPrimary, .textSecondary, slots.ink]), (slots.washStrong, [ColorToken.textPrimary, .textSecondary, slots.ink])] {
					for text in texts where Contrast.ratio(text.value(dark: dark), wash.value(dark: dark)) < 4.5 {
						failures.append("\(tone) text \(text.value(dark: dark).hexString) on wash \(wash.value(dark: dark).hexString), \(mode)")
					}
				}
			}
		}
		#expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
	}

	/// A prominent button's label on its glass: `.glassProminent` lifts its tint by `glassLift` on
	/// every channel, so the label is measured on the lifted glass fill, for every preset, the
	/// custom samples and the edge picks, and for the destructive prominent button.
	@Test func everyProminentLabelReadsOnItsGlass() {
		let customs = AccentChoice.samples.filter { if case .custom = $0 { true } else { false } }.map { ("custom \($0.id)", $0.palette) }
		let buttons = (AccentEdgePickTests.palettes + customs).map { ("\($0.0) primary", $0.1.glassFill, ColorToken.textOnAccent) }
			+ [("destructive prominent", ColorToken.dangerGlassFill, ColorToken.tone(.danger, .onFill))]
		#expect(buttons.count == AccentPreset.allCases.count + AccentEdgePickTests.picks.count + 2 + 1)
		var failures: [String] = []
		for (name, glass, label) in buttons {
			for dark in [false, true] {
				let lit = glass.value(dark: dark).lifted(by: AccentDerivation.glassLift)
				let ratio = Contrast.ratio(label.value(dark: dark), lit)
				if ratio < 4.5 { failures.append("\(name), \(dark ? "dark" : "light"): \(lit.hexString) at \(ratio)") }
			}
		}
		#expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
	}

	/// Dark Marigold's primary measured 3.9:1 on screen at its flat fill; the glass model has to see that.
	@Test func theGlassCheckCatchesAFillThatOnlyPassesFlat() {
		let marigold = AccentPreset.marigold.palette
		#expect(Contrast.ratio(AccentPalette.onFill.dark, marigold.fill.dark) >= 4.5)
		#expect(Contrast.ratio(AccentPalette.onFill.dark, marigold.fill.dark.lifted(by: AccentDerivation.glassLift)) < 4.5)
		#expect(marigold.glassFill.dark != marigold.fill.dark)
		#expect(AccentPalette.amethyst.glassFill == AccentPalette.amethyst.fill, "a fill that already reads under glass stays as it is")
	}

	@Test func theCheckCatchesAPairBelowItsThreshold() {
		let mint = Pair(name: "good fill as text", foreground: ColorToken.moneyAvailableFill.light, background: ColorToken.surfaceGrouped.light, use: .text)
		#expect(mint.ratio < Use.text.rawValue)
	}
}

