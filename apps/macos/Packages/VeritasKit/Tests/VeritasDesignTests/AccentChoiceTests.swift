import Foundation
import Observation
import Testing
@testable import VeritasDesign

struct AccentChoiceTests {
	@Test func theDefaultIsRyansPrimaryAndMatchesTheTokenSheet() {
		#expect(AccentChoice.default == .indigo)
		#expect(AccentChoice.indigo.ink.light == RGBA(0x23169c))
		#expect(AccentChoice.indigo.fill.dark == RGBA(0x3b2fc0))
		#expect(AccentChoice.indigo.ink == ColorToken.byName["accent"])
		#expect(AccentChoice.indigo.fill == ColorToken.byName["accent-fill"])
		#expect(AccentChoice.indigo.soft == ColorToken.byName["accent-soft"])
	}

	@Test func everyChoiceIsReadableInBothAppearances() {
		for choice in AccentChoice.allCases {
			for dark in [false, true] {
				let mode = dark ? "dark" : "light"
				let ink = choice.ink.value(dark: dark)
				var grounds = ContrastTests.surfaces(dark: dark).map { ($0.0, $0.1) }.filter { !$0.0.contains("selected") }
				for (name, token) in ContrastTests.opaqueSurfaces {
					let surface = token.value(dark: dark)
					grounds.append(("\(name) selected", Contrast.over(choice.soft.value(dark: dark), surface)))
				}
				let sidebar = ContrastTests.sidebar(dark: dark)
				grounds.append(("sidebar", sidebar))
				for (name, ground) in grounds {
					let ratio = Contrast.ratio(ink, ground)
					#expect(ratio >= 4.5, "\(choice) ink on \(name), \(mode): \(ratio)")
				}
				let onFill = Contrast.ratio(ColorToken.textOnAccent.value(dark: dark), choice.fill.value(dark: dark))
				#expect(onFill >= 4.5, "\(choice) text on its fill, \(mode): \(onFill)")
			}
			for (name, token) in ContrastTests.opaqueSurfaces {
				#expect(Contrast.ratio(choice.fill.light, token.light) >= 3, "\(choice) fill on \(name), light")
				#expect(Contrast.ratio(choice.ink.dark, token.dark) >= 3, "\(choice) focus ring on \(name), dark")
			}
		}
	}

	/// Secondary, ghost and destructive buttons put their ink on their own tint
	/// (8% on a ghost's hover, 12% otherwise), on every surface a button sits on.
	@Test func tintedButtonsStayReadableInEveryAccent() {
		let strengths = [0.08, 0.12]
		for dark in [false, true] {
			var inks = AccentChoice.allCases.map { ("\($0) secondary", $0.ink.value(dark: dark)) }
			inks.append(("destructive", ColorToken.danger.value(dark: dark)))
			for (name, ink) in inks {
				for (surfaceName, token) in ContrastTests.opaqueSurfaces {
					for strength in strengths {
						let ground = Contrast.over(ink.with(alpha: strength), token.value(dark: dark))
						let ratio = Contrast.ratio(ink, ground)
						#expect(ratio >= 4.5, "\(name) on \(surfaceName) at \(strength), \(dark ? "dark" : "light"): \(ratio)")
					}
				}
			}
		}
	}

	/// The parts of a text field that follow the accent: the selection (the fill at 40%
	/// over the field, under the text) and the caret and focus ring, which are marks of their own.
	@Test func selectionCaretAndFocusRingStayLegibleInEveryAccent() {
		for choice in AccentChoice.allCases {
			for dark in [false, true] {
				let mode = dark ? "dark" : "light"
				for (name, token) in ContrastTests.opaqueSurfaces {
					let field = token.value(dark: dark)
					let selection = Contrast.over(choice.fill.value(dark: dark).with(alpha: 0.4), field)
					let text = ColorToken.textPrimary.value(dark: dark)
					#expect(Contrast.ratio(text, selection) >= 4.5, "\(choice) selected text on \(name), \(mode)")
					#expect(Contrast.ratio(choice.ink.value(dark: dark), field) >= 3, "\(choice) caret and focus ring on \(name), \(mode)")
				}
			}
		}
	}

	@Test func theChoiceIsKeptAsAnAppPreference() throws {
		let name = "veritas-accent-test-\(UUID().uuidString)"
		let suite = try #require(UserDefaults(suiteName: name))
		defer { suite.removePersistentDomain(forName: name) }
		let selection = AccentSelection(defaults: suite)
		#expect(selection.choice == .indigo)
		selection.choice = .pine
		#expect(suite.string(forKey: AccentSelection.storageKey) == "pine")
		#expect(AccentSelection(defaults: suite).choice == .pine, "the next launch reads it back")
		suite.set("not-a-color", forKey: AccentSelection.storageKey)
		#expect(AccentSelection(defaults: suite).choice == .indigo, "an unknown value falls back to the default")
	}

	@Test func aViewReadingTheChoiceIsToldWhenItChanges() throws {
		let name = "veritas-accent-observe-test-\(UUID().uuidString)"
		let suite = try #require(UserDefaults(suiteName: name))
		defer { suite.removePersistentDomain(forName: name) }
		let selection = AccentSelection(defaults: suite)
		let changed = Changed()
		withObservationTracking { _ = selection.choice } onChange: { changed.fire() }
		selection.choice = .cerulean
		#expect(changed.didFire)
	}
}

private final class Changed: @unchecked Sendable {
	private let lock = NSLock()
	private var fired = false
	func fire() { lock.withLock { fired = true } }
	var didFire: Bool { lock.withLock { fired } }
}
