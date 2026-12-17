import Foundation
import Testing

/// Screens draw buttons, forms and fields with Veritas's components
/// (design/components.md), never the stock bordered looks. This reads every
/// Swift file outside VeritasDesign and fails on one.
struct ComponentEnforcementTests {
	static var forbidden: [(pattern: Regex<Substring>, name: String)] {
		[
			(/\.buttonStyle\(\s*\.(?:borderedProminent|bordered|borderless|link)\s*\)/, "a stock button style; use .primary, .secondary, .ghost, .destructive or .icon"),
			(/\b(?:BorderedProminent|Bordered|Borderless|Link)ButtonStyle\(\)/, "a stock button style type"),
			(/\.formStyle\(\s*\.grouped\s*\)/, "a stock grouped form; use GroupedRows or a Card"),
			(/\.textFieldStyle\(\s*\.(?:roundedBorder|squareBorder)\s*\)/, "a stock bordered field; use .veritasField()")
		]
	}

	static let packages = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../..")
		.standardizedFileURL

	static let sources = ["VeritasMacUI/Sources", "VeritasKit/Sources/VeritasKit", "../Veritas"]

	static func violations(in line: Substring) -> [String] {
		guard line.contains("Style"), !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return [] }
		return forbidden.filter { line.contains($0.pattern) }.map(\.name)
	}

	@Test func noScreenUsesAStockLook() throws {
		var found: [String] = []
		for folder in Self.sources {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil), "\(folder) doesn't resolve")
			let swift = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
			try #require(!swift.isEmpty, "\(folder) has no Swift files")
			for file in swift {
				let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
				for (index, line) in lines.enumerated() {
					found += Self.violations(in: Substring(line)).map { "\(file.lastPathComponent):\(index + 1) uses \($0)" }
				}
			}
		}
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func theScanCatchesEachStockLook() {
		let dodges = [
			".buttonStyle(.borderedProminent)", "Button(\"Go\") {}.buttonStyle(.bordered)", ".buttonStyle( .borderless )",
			".buttonStyle(.link)", ".buttonStyle(BorderedProminentButtonStyle())", ".formStyle(.grouped)",
			".textFieldStyle(.roundedBorder)"
		]
		for dodge in dodges {
			#expect(!Self.violations(in: Substring(dodge)).isEmpty, "\(dodge)")
		}
		for allowed in [".buttonStyle(.primary)", ".buttonStyle(.secondary)", ".buttonStyle(.plain)", ".buttonStyle(.accentLink)", ".textFieldStyle(.plain)", "// .buttonStyle(.bordered)"] {
			#expect(Self.violations(in: Substring(allowed)).isEmpty, "\(allowed)")
		}
	}
}
