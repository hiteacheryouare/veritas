import Foundation
import Testing
@testable import VeritasDesign

/// design/tokens.css is the source of truth. These tests fail when the Swift
/// tokens drift from it.
struct TokenParityTests {
	/// Fonts map to system designs, weights to `Font.Weight`, and macOS draws its own shadows.
	/// The desktop colors only paint the mockups' backdrop.
	static let notMirrored: Set<String> = [
		"color-desktop-1", "color-desktop-2",
		"font-text", "font-display", "font-figures", "font-mono", "font-paper",
		"weight-regular", "weight-medium", "weight-semibold", "weight-bold",
		"shadow-window", "shadow-popover", "shadow-control"
	]

	static let metrics: [String: CGFloat] = [
		"space-0": Spacing.s0, "space-1": Spacing.s1, "space-2": Spacing.s2, "space-3": Spacing.s3, "space-4": Spacing.s4,
		"space-5": Spacing.s5, "space-6": Spacing.s6, "space-7": Spacing.s7, "space-8": Spacing.s8,
		"size-row": Size.row, "size-row-dense": Size.rowDense, "size-control": Size.control,
		"size-control-small": Size.controlSmall, "size-control-large": Size.controlLarge, "size-control-xl": Size.controlXL,
		"size-sidebar": Size.sidebar, "size-bar": Size.bar,
		"size-ring": Size.ring, "size-ring-large": Size.ringLarge, "size-symbol": Size.symbol,
		"size-dialog-confirm": Size.dialogConfirm, "size-dialog-small": Size.dialogSmall, "size-dialog-medium": Size.dialogMedium,
		"size-dialog-large": Size.dialogLarge, "size-dialog-large-height": Size.dialogLargeHeight, "size-palette": Size.palette, "size-popover": Size.popover,
		"size-conversation": Size.conversation, "size-onboarding-pane": Size.onboardingPane,
		"size-budget-envelope-column": Size.budgetEnvelopeColumn, "size-budget-month-column": Size.budgetMonthColumn,
		"size-budget-month-row": Size.budgetMonthRow, "size-budget-month-header": Size.budgetMonthHeader, "size-budget-month-bar": Size.budgetMonthBar, "size-pinned-header": Size.pinnedHeader,
		"size-calendar-row": Size.calendarRow, "size-icon-tile-large": Size.iconTileLarge, "size-icon-tile": Size.iconTile, "size-icon-tile-small": Size.iconTileSmall,
		"size-card-strip": Size.cardStrip, "size-card-mini": Size.cardMini, "size-card-header": Size.cardHeader,
		"size-card-header-narrow": Size.cardHeaderNarrow, "size-card-small": Size.cardSmall,
		"radius-window": Radius.window, "radius-panel": Radius.panel, "radius-dialog": Radius.dialog,
		"radius-section": Radius.section, "radius-control": Radius.control, "radius-field": Radius.field,
		"radius-bar": Radius.bar, "blur-scrim": Blur.scrim,
		"text-caption": TextSize.caption.rawValue, "text-body": TextSize.body.rawValue,
		"text-heading": TextSize.heading.rawValue, "text-title": TextSize.title.rawValue, "text-headline": TextSize.headline.rawValue,
		"text-display": TextSize.display.rawValue, "text-showcase": TextSize.showcase.rawValue, "text-hero": TextSize.hero.rawValue
	]

	/// Each motion token and the motion whose duration it mirrors, normally and with Reduce Motion.
	static let motions: [String: Motion] = [
		"duration-instant": .instant, "duration-fast": .fast, "duration-sheet": .sheet,
		"duration-overlay": .overlay, "duration-page": .pageIn, "duration-page-exit": .pageOut, "duration-story": .turn, "duration-launch": .launch, "duration-launch-draw-on": .launchDrawOn,
		"spring-settle": .settle, "spring-press": .press, "spring-morph": .morph, "spring-push": .push, "spring-turn": .turn
	]

	static let otherMirrored: Set<String> = Set(motions.keys).union([
		"delay-page", "duration-stage", "duration-highlight", "duration-confetti", "easing-standard", "easing-exit", "easing-overlay", "line-tight", "line-body",
		"duration-fireworks", "duration-leaves", "period-snowfall-far", "period-snowfall-mid", "period-snowfall-near", "duration-snow-settle", "duration-goal-reached", "delay-loading-line", "period-loading-line", "duration-seal", "period-wait-rosette", "shadow-card", "shadow-card-raised", "shadow-dialog"
	])

	let css: String

	init() throws {
		let root = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
		css = try String(contentsOf: root.appending(path: "design/tokens.css"), encoding: .utf8)
	}

	@Test func everyTokenIsMirroredOrListedAsNotMirrored() {
		let names = Set(css.matches(of: /--([a-z0-9-]+):/).map { String($0.1) })
		let mirrored = Set(ColorToken.byName.keys.map { "color-" + $0 })
			.union(Self.metrics.keys)
			.union(Self.otherMirrored)
		#expect(mirrored.isDisjoint(with: Self.notMirrored))
		#expect(names.subtracting(mirrored).subtracting(Self.notMirrored).isEmpty, "tokens.css has tokens Swift doesn't mirror")
		#expect(mirrored.union(Self.notMirrored).subtracting(names).isEmpty, "Swift mirrors tokens tokens.css no longer has")
	}

	@Test func everyColorMatchesItsLightAndDarkValue() throws {
		let light = colors(in: try block(from: ":root,", to: "[data-theme=\"dark\"]"))
		let dark = colors(in: try block(from: "[data-theme=\"dark\"]", to: ":root {"))
		let names = Set(ColorToken.byName.keys)
		for name in names {
			let token = try #require(ColorToken.byName[name])
			#expect(token.light == light[name], "light --color-\(name)")
			#expect(token.dark == dark[name], "dark --color-\(name)")
		}
	}

	@Test func spacingSizesAndRadiiMatch() {
		let expected = Self.metrics
		for (name, value) in expected {
			#expect(pixels(name) == value, "--\(name)")
		}
		#expect(number("line-tight") == LineHeight.tight)
		#expect(number("line-body") == LineHeight.body)
	}

	@Test func motionMatches() throws {
		let reduced = try block(from: "@media (prefers-reduced-motion: reduce)", to: "}")
		for (name, motion) in Self.motions {
			#expect(value(name) == milliseconds(motion.duration), "--\(name)")
			#expect(value(name, in: reduced) == milliseconds(motion.duration(reduceMotion: true)), "--\(name) with Reduce Motion")
		}
		#expect(value("delay-page") == milliseconds(Motion.pageIn.curve.delay))
		#expect(value("delay-page", in: reduced) == milliseconds(Motion.pageIn.reduced?.delay ?? 0))
		#expect(value("duration-stage") == milliseconds(Motion.Duration.stage))
		#expect(value("duration-story") == milliseconds(Motion.Duration.story))
		#expect(value("duration-highlight") == milliseconds(Motion.Duration.highlight))
		#expect(value("duration-confetti") == milliseconds(Motion.Duration.confetti))
		#expect(value("duration-fireworks") == milliseconds(Motion.Duration.fireworks))
		for (name, seconds) in [("duration-leaves", Motion.Duration.leaves), ("period-snowfall-far", Motion.Duration.snowfallFar), ("period-snowfall-mid", Motion.Duration.snowfallMid),
			("period-snowfall-near", Motion.Duration.snowfallNear), ("duration-snow-settle", Motion.Duration.snowSettle), ("duration-goal-reached", Motion.Duration.goalReached),
			("duration-seal", Motion.Duration.seal), ("period-wait-rosette", Motion.Duration.waitRosette)] {
			#expect(value(name) == milliseconds(seconds), "--\(name)")
			#expect(value(name, in: reduced) == "0ms", "--\(name) draws nothing that moves with Reduce Motion")
		}
		#expect(value("delay-loading-line") == milliseconds(Motion.Duration.loadingLineDelay))
		#expect(value("period-loading-line") == milliseconds(Motion.Duration.loadingLinePeriod))
		#expect(value("easing-standard") == bezier(.standard))
		#expect(value("easing-exit") == bezier(.exit))
		#expect(value("easing-overlay") == bezier(.overlay))
	}

	@Test func shadowsMatch() throws {
		let light = try block(from: ":root,", to: "[data-theme=\"dark\"]")
		let dark = try block(from: "[data-theme=\"dark\"]", to: ":root {")
		for (name, shadow) in [("card", Shadow.card), ("dialog", Shadow.dialog)] {
			for (text, expected) in [(light, shadow.color.light), (dark, shadow.color.dark)] {
				let declared = try #require(value("shadow-\(name)", in: text))
				let match = try #require(declared.firstMatch(of: /0 (\d+)px (\d+)px (rgba\([^)]*\))/))
				#expect(CGFloat(Int(match.1) ?? -1) == shadow.y, "--shadow-\(name) offset")
				#expect(CGFloat(Int(match.2) ?? -1) == shadow.radius, "--shadow-\(name) blur")
				#expect(rgba(String(match.3)) == expected, "--shadow-\(name) color")
			}
		}
	}

	private func milliseconds(_ seconds: Double) -> String {
		"\(Int((seconds * 1000).rounded()))ms"
	}

	private func block(from start: String, to end: String) throws -> Substring {
		let from = try #require(css.range(of: start))
		let to = try #require(css.range(of: end, range: from.upperBound..<css.endIndex))
		return css[from.upperBound..<to.lowerBound]
	}

	private func colors(in block: Substring) -> [String: RGBA] {
		var result: [String: RGBA] = [:]
		for match in block.matches(of: /--color-([a-z0-9-]+):\s*([^;]+);/) {
			result[String(match.1)] = rgba(String(match.2))
		}
		return result
	}

	private func rgba(_ text: String) -> RGBA? {
		if text.hasPrefix("#"), let hex = UInt32(text.dropFirst(), radix: 16) {
			return RGBA(hex)
		}
		guard let match = text.firstMatch(of: /rgba\((\d+),\s*(\d+),\s*(\d+),\s*([\d.]+)\)/),
			let red = UInt32(match.1), let green = UInt32(match.2), let blue = UInt32(match.3),
			let alpha = Double(match.4)
		else { return nil }
		return RGBA(red << 16 | green << 8 | blue, alpha: alpha)
	}

	private func value(_ name: String, in text: Substring? = nil) -> String? {
		let pattern = try? Regex("--\(name):\\s*([^;]+);")
		guard let pattern, let match = (text ?? css[...]).firstMatch(of: pattern) else { return nil }
		return match.output[1].substring.map { String($0).trimmingCharacters(in: .whitespaces) }
	}

	private func pixels(_ name: String) -> CGFloat? {
		value(name).flatMap { Double($0.replacing("px", with: "")) }.map { CGFloat($0) }
	}

	private func number(_ name: String) -> CGFloat? {
		value(name).flatMap(Double.init).map { CGFloat($0) }
	}

	private func bezier(_ easing: Easing) -> String {
		let points = easing.controlPoints
		let parts = [points.x1, points.y1, points.x2, points.y2].map { $0.formatted(.number.grouping(.never)) }
		return "cubic-bezier(\(parts.joined(separator: ", ")))"
	}
}

/// macOS draws with the AccentColor asset before the chosen accent applies, so it's a gray that goes with all of them.
struct AccentAssetTests {
	@Test func theAppsAccentColorIsANeutralGray() throws {
		let asset = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../Veritas/Assets.xcassets/AccentColor.colorset/Contents.json")
			.standardizedFileURL
		let json = try JSONSerialization.jsonObject(with: Data(contentsOf: asset)) as? [String: Any]
		let colors = try #require(json?["colors"] as? [[String: Any]])
		var byAppearance: [String: RGBA] = [:]
		for entry in colors {
			let isDark = (entry["appearances"] as? [[String: String]])?.contains { $0["value"] == "dark" } == true
			let components = try #require((entry["color"] as? [String: Any])?["components"] as? [String: String])
			let channel = { (name: String) -> UInt32 in
				UInt32(components[name]?.dropFirst(2) ?? "", radix: 16) ?? 0
			}
			byAppearance[isDark ? "dark" : "light"] = RGBA(channel("red") << 16 | channel("green") << 8 | channel("blue"))
		}
		for appearance in ["light", "dark"] {
			let gray = try #require(byAppearance[appearance])
			#expect(gray.red == gray.green && gray.green == gray.blue, "\(appearance) has no color of its own")
		}
		let (light, dark) = try (#require(byAppearance["light"]), #require(byAppearance["dark"]))
		#expect(contrast(light, RGBA(0xffffff)) >= 4.5)
		#expect(contrast(dark, ColorToken.surfaceWindow.dark) >= 4.5)
	}

	private func contrast(_ one: RGBA, _ other: RGBA) -> Double {
		let levels = [one, other].map { color in
			zip([0.2126, 0.7152, 0.0722], [color.red, color.green, color.blue]).reduce(0) { sum, part in
				sum + part.0 * (part.1 <= 0.03928 ? part.1 / 12.92 : pow((part.1 + 0.055) / 1.055, 2.4))
			}
		}
		return (levels.max()! + 0.05) / (levels.min()! + 0.05)
	}
}
