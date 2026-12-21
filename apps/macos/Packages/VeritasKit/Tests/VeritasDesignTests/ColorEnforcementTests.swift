import Foundation
import Testing

/// Screens take their colors from the tokens in VeritasDesign and never write
/// their own (design/tokens.md). This reads every Swift file outside
/// VeritasDesign and fails on a hard-coded color.
struct ColorEnforcementTests {
	/// Wrapped draws its own spreads and is designed on its own (design/wrapped-editorial.md).
	/// A tag's color is the user's data, so the tag views read it into an `NSColor`.
	static let exempt: Set<String> = ["Wrapped", "TagChip.swift", "TagColorPicker.swift", "TagNotesField.swift"]

	static var forbidden: [(pattern: Regex<Substring>, name: String)] {
		[
			(/Color\(\s*(?:red|white|hue|\.sRGB|\.displayP3|hex)/, "a Color built from numbers"),
			(/(?:Color|\.foregroundStyle\(|\.fill\(|\.background\(|\.tint\(|\.stroke\()\s*\.?(?:white|black|red|green|blue|orange|yellow|purple|gray|grey|pink|teal|indigo|mint|cyan|brown|primary|secondary)\b/, "a system color"),
			(/\.(?:white|black)\.opacity/, "white or black with an opacity"),
			(/NSColor\.\w+Color\b|NSColor\(\s*(?:red|white|calibrated|deviceRed)/, "an NSColor not from a token"),
			(/\.(?:\w+(?:Label|Control|Separator|Background|Accent|Selected|Highlight|Link)\w*|label|separator|link|highlight)Color\b/, "an AppKit system color written without its NSColor prefix"),
			(/0x[0-9a-fA-F]{6}\b/, "a hex color")
		]
	}

	static let packages = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../..")
		.standardizedFileURL

	static let sources = ["VeritasMacUI/Sources", "VeritasKit/Sources/VeritasKit", "../Veritas"]

	/// A cheap filter so the patterns only run on lines that could hold a color.
	static let hints = ["Color", "0x", "white", "black", ".red", ".green", ".blue", ".orange", ".yellow", ".purple", ".gray", ".grey", ".pink", ".teal", ".indigo", ".mint", ".cyan", ".brown", ".primary", ".secondary"]

	static func violations(in line: Substring) -> [String] {
		guard hints.contains(where: { line.contains($0) }), !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return [] }
		return forbidden.filter { line.contains($0.pattern) }.map(\.name)
	}

	@Test func noScreenWritesItsOwnColor() throws {
		var found: [String] = []
		for folder in Self.sources {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil), "\(folder) doesn't resolve")
			let swift = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
			try #require(!swift.isEmpty, "\(folder) has no Swift files")
			for file in swift where Self.exempt.isDisjoint(with: file.pathComponents) {
				let lines = ComponentEnforcementTests.normalised(try String(contentsOf: file, encoding: .utf8)).split(separator: "\n", omittingEmptySubsequences: false)
				for (index, line) in lines.enumerated() {
					found += Self.violations(in: line).map { "\(file.lastPathComponent):\(index + 1) uses \($0)" }
				}
			}
		}
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func theScanCatchesAHardCodedColor() {
		let dodges = [
			"Color(red: 0.1, green: 0.2, blue: 0.3)", ".foregroundStyle(.white)", ".background(Color.black)",
			"x.fill(.red)", "Color.white.opacity(0.2)", "NSColor.labelColor", "let c = 0x23169c", ".tint(.blue)",
			"label.textColor = .secondaryLabelColor", "button.contentTintColor = .tertiaryLabelColor", "view.layer?.borderColor = .controlAccentColor",
			"x.textColor = .labelColor"
		]
		for dodge in dodges {
			#expect(!Self.violations(in: Substring(dodge)).isEmpty, "\(dodge)")
		}
		#expect(Self.violations(in: ".foregroundStyle(.textPrimary)").isEmpty)
		#expect(Self.violations(in: ".foregroundStyle(.accent)").isEmpty)
		#expect(Self.violations(in: "// Color.white").isEmpty)
		#expect(Self.violations(in: "label.textColor = ColorToken.textSecondary.nsColor").isEmpty)
		#expect(Self.violations(in: "button.contentTintColor = row.cleared ? ColorToken.accent.nsColor : ColorToken.textTertiary.nsColor").isEmpty)
	}
}
