import Foundation
import Testing

/// Screens take their colors from the tokens in VeritasDesign and never write
/// their own (design/tokens.md). This reads every Swift file outside
/// VeritasDesign and fails on a hard-coded color.
struct ColorEnforcementTests {
	/// Wrapped draws its own spreads and is designed on its own (design/wrapped-editorial.md).
	/// A tag's color is the user's data, so the tag views read it into an `NSColor`.
	static let exempt: Set<String> = ["Wrapped", "TagChip.swift", "TagColorPicker.swift", "TagNotesField.swift"]

	/// Compiled once and run over a whole file, which a debug build does far faster
	/// than Swift's Regex line by line. `[ \t]` keeps a match on one line.
	struct Rule: @unchecked Sendable {
		let regex: NSRegularExpression
		let name: String

		init(_ pattern: String, _ name: String) {
			regex = try! NSRegularExpression(pattern: pattern)
			self.name = name
		}
	}

	static let forbidden: [Rule] = [
		Rule(#"Color\([ \t]*(?:red|white|hue|\.sRGB|\.displayP3|hex)"#, "a Color built from numbers"),
		Rule(
			#"(?:Color|\.foregroundStyle\(|\.fill\(|\.background\(|\.tint\(|\.stroke\()[ \t]*\.?(?:white|black|red|green|blue|orange|yellow|purple|gray|grey|pink|teal|indigo|mint|cyan|brown|primary|secondary)\b"#,
			"a system color"
		),
		Rule(#"\.(?:white|black)\.opacity"#, "white or black with an opacity"),
		Rule(#"NSColor\.\w+Color\b|NSColor\([ \t]*(?:red|white|calibrated|deviceRed)"#, "an NSColor not from a token"),
		Rule(
			#"\.(?:\w+(?:Label|Control|Separator|Background|Accent|Selected|Highlight|Link)\w*|label|separator|link|highlight)Color\b"#,
			"an AppKit system color written without its NSColor prefix"
		),
		Rule(#"0x[0-9a-fA-F]{6}\b"#, "a hex color")
	]

	/// These hold everywhere, VeritasDesign and the exempt files included: each draws the system's accent.
	static let systemAccent: [Rule] = [
		Rule(#"Color\([ \t]*nsColor:[ \t]*\."#, "an AppKit color written short"),
		Rule(#"keyboardFocusIndicatorColor|controlAccentColor|\bselected\w+Color\b"#, "a color that follows the system's accent"),
		Rule(#"NSHosting(?:View|Controller)(?:<[^>\n]*>)?\((?![^\n]*\.veritasRootTint\(\))"#, "a hosting view without the root tint")
	]

	/// Every rule broken in `source`, by 1-based line, with comments not counting.
	static func violations(in source: String, of rules: [Rule] = forbidden) -> [(line: Int, name: String)] {
		let text = ComponentEnforcementTests.normalised(source) as NSString
		let whole = NSRange(location: 0, length: text.length)
		return rules.flatMap { rule in
			rule.regex.matches(in: text as String, range: whole).map { match in
				let before = text.substring(to: match.range.location)
				return (before.utf16.reduce(1) { $1 == 10 ? $0 + 1 : $0 }, rule.name)
			}
		}
	}

	static let packages = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../..")
		.standardizedFileURL

	static let sources = ["VeritasMacUI/Sources", "VeritasKit/Sources/VeritasKit", "../Veritas"]

	@Test func noScreenWritesItsOwnColor() throws {
		var found: [String] = []
		for folder in Self.sources {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil), "\(folder) doesn't resolve")
			let swift = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
			try #require(!swift.isEmpty, "\(folder) has no Swift files")
			for file in swift where Self.exempt.isDisjoint(with: file.pathComponents) {
				let source = try String(contentsOf: file, encoding: .utf8)
				found += Self.violations(in: source).map { "\(file.lastPathComponent):\($0.line) uses \($0.name)" }
			}
		}
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func nothingDrawsTheSystemAccent() throws {
		var found: [String] = []
		for folder in Self.sources + ["VeritasKit/Sources/VeritasDesign"] {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil), "\(folder) doesn't resolve")
			for file in files.compactMap({ $0 as? URL }) where file.pathExtension == "swift" {
				let source = try String(contentsOf: file, encoding: .utf8)
				found += Self.violations(in: source, of: Self.systemAccent).map { "\(file.lastPathComponent):\($0.line) uses \($0.name)" }
			}
		}
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func theAccentScanCatchesEachLeak() {
		let leaks = [
			"Color(nsColor: .keyboardFocusIndicatorColor)", "Color(nsColor: .labelColor)", "NSColor.controlAccentColor",
			"view.color = .selectedContentBackgroundColor", "NSHostingView(rootView: content)", "NSHostingController<Root>(rootView: root)"
		]
		for leak in leaks {
			#expect(!Self.violations(in: leak, of: Self.systemAccent).isEmpty, "\(leak)")
		}
		#expect(Self.violations(in: "NSHostingView(rootView: content.veritasRootTint())", of: Self.systemAccent).isEmpty)
		#expect(Self.violations(in: "Color(nsColor: paint.label)", of: Self.systemAccent).isEmpty)
	}

	@Test func theScanCatchesAHardCodedColor() {
		let dodges = [
			"Color(red: 0.1, green: 0.2, blue: 0.3)", ".foregroundStyle(.white)", ".background(Color.black)",
			"x.fill(.red)", "Color.white.opacity(0.2)", "NSColor.labelColor", "let c = 0x23169c", ".tint(.blue)",
			"label.textColor = .secondaryLabelColor", "button.contentTintColor = .tertiaryLabelColor", "view.layer?.borderColor = .controlAccentColor",
			"x.textColor = .labelColor"
		]
		for dodge in dodges {
			#expect(!Self.violations(in: dodge).isEmpty, "\(dodge)")
		}
		#expect(Self.violations(in: ".foregroundStyle(.textPrimary)").isEmpty)
		#expect(Self.violations(in: ".foregroundStyle(.accent)").isEmpty)
		#expect(Self.violations(in: "// Color.white").isEmpty)
		#expect(Self.violations(in: "let a = 1\n/* .fill(.red)\n */ let b = 2\nx.fill(.red)").map(\.line) == [4], "a commented color is skipped and the real one is on line 4")
		#expect(Self.violations(in: "label.textColor = ColorToken.textSecondary.nsColor").isEmpty)
		#expect(Self.violations(in: "button.contentTintColor = row.cleared ? ColorToken.accent.nsColor : ColorToken.textTertiary.nsColor").isEmpty)
	}
}
