import Foundation
import Testing

/// Screens draw with Veritas's components (design/components.md), never the
/// stock looks, and never a value of their own (design/system.md §12). This
/// reads every Swift file outside VeritasDesign and fails on a violation.
struct ComponentEnforcementTests {
	static var forbidden: [(pattern: Regex<Substring>, name: String)] {
		[
			(/\.buttonStyle\(\s*\.(?:borderedProminent|bordered|borderless|link|glass|glassProminent)\s*\)/, "a stock button style; use .primary, .secondary, .ghost, .destructive, .destructiveProminent or .icon"),
			(/\b(?:BorderedProminent|Bordered|Borderless|Link|Glass|GlassProminent)ButtonStyle\(\)/, "a stock button style type"),
			(/\.formStyle\(\s*\.grouped\s*\)/, "a stock grouped form; use GroupedRows or a Card"),
			(/\.textFieldStyle\(\s*\.(?:roundedBorder|squareBorder)\s*\)/, "a stock bordered field; use .veritasField()"),
			(/\.sheet\(\s*(?:isPresented|item)\s*:/, "a system sheet; use .takeover"),
			(/\.alert\(\s*(?:$|"|isPresented|item|[^)]*isPresented\s*:)/, "a system alert; use .takeoverConfirm"),
			(/\.confirmationDialog\(/, "a system confirmation dialog; use .takeoverConfirm"),
			(/@Environment\(\\\.dismiss\)/, "\\.dismiss, which can't close a takeover; use \\.dismissTakeover"),
			(/:\s*(?:Primitive)?ButtonStyle\s*\{/, "a ButtonStyle outside VeritasDesign"),
			(/\.pickerStyle\(\s*\.segmented\s*\)/, "a raw segmented picker; use .segmentedChoice()"),
			(/\.toggleStyle\(\s*\.(?:switch|checkbox|button)\s*\)(?!\s*\.veritasToggle\(\))/, "a switch, checkbox or toggle button without .veritasToggle(), which would draw its mark on the ink")
		]
	}

	/// A hard-coded point size, radius or gap (design/system.md §4). Wrapped is designed on its own
	/// (design/wrapped-editorial.md), and a symbol's size inside a chart mark is part of the mark.
	static var metrics: [(pattern: Regex<Substring>, name: String)] {
		[
			(/\.system\(size:\s*\d/, "a point size; use Font.text or Font.figures"),
			(/cornerRadius:\s*\d/, "a radius; use a Radius token"),
			(/spacing:\s*[1-9]\d*(?:\.\d+)?\s*[,)]/, "a gap; use a Spacing token")
		]
	}

	static let metricExempt: Set<String> = ["Wrapped", "Testing", "ReportCover.swift"]

	static let packages = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../..")
		.standardizedFileURL

	static let sources = ["VeritasMacUI/Sources", "VeritasKit/Sources/VeritasKit", "../Veritas"]

	static func code(_ line: Substring) -> Substring? {
		line.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? nil : line
	}

	static func violations(in line: Substring) -> [String] {
		guard let code = code(line) else { return [] }
		return forbidden.filter { code.contains($0.pattern) }.map(\.name)
	}

	static func metricViolations(in line: Substring) -> [String] {
		guard let code = code(line) else { return [] }
		return metrics.filter { code.contains($0.pattern) }.map(\.name)
	}

	static func scan(_ check: (Substring) -> [String], exempt: Set<String> = []) throws -> [String] {
		var found: [String] = []
		for folder in sources {
			let root = packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil), "\(folder) doesn't resolve")
			let swift = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
			try #require(!swift.isEmpty, "\(folder) has no Swift files")
			for file in swift where exempt.isDisjoint(with: file.pathComponents) {
				let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
				for (index, line) in lines.enumerated() {
					found += check(Substring(line)).map { "\(file.lastPathComponent):\(index + 1) uses \($0)" }
				}
			}
		}
		return found
	}

	@Test func noScreenUsesAStockLookOrASystemDialog() throws {
		let found = try Self.scan(Self.violations)
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func noScreenWritesItsOwnSizeRadiusOrGap() throws {
		let found = try Self.scan(Self.metricViolations, exempt: Self.metricExempt)
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func theScanCatchesEachStockLook() {
		let dodges = [
			".buttonStyle(.borderedProminent)", "Button(\"Go\") {}.buttonStyle(.bordered)", ".buttonStyle( .borderless )",
			".buttonStyle(.link)", ".buttonStyle(BorderedProminentButtonStyle())", ".formStyle(.grouped)",
			".textFieldStyle(.roundedBorder)", ".buttonStyle(.glassProminent)", ".sheet(isPresented: $x) {", ".sheet(item: $model.thing) { thing in",
			".alert(\"Title\", isPresented: $x) {", ".confirmationDialog(title, isPresented: $x)", "@Environment(\\.dismiss) private var dismiss",
			"struct PillStyle: ButtonStyle {", "private struct Tile: PrimitiveButtonStyle {", ".pickerStyle(.segmented)",
			".toggleStyle(.switch)", ".toggleStyle(.checkbox)", ".toggleStyle(.button)"
		]
		for dodge in dodges {
			#expect(!Self.violations(in: Substring(dodge)).isEmpty, "\(dodge)")
		}
		let allowed = [
			".buttonStyle(.primary)", ".buttonStyle(.secondary)", ".buttonStyle(.plain)", ".buttonStyle(.accentLink)", ".textFieldStyle(.plain)",
			"// .buttonStyle(.bordered)", ".takeover(isPresented: $x, size: .small) {", "@Environment(\\.dismissTakeover) private var dismiss", "self = .alert(ErrorAlert(title: message))", "case .alert(let content):",
			".toggleStyle(.switch).veritasToggle()", ".segmentedChoice()"
		]
		for allowed in allowed {
			#expect(Self.violations(in: Substring(allowed)).isEmpty, "\(allowed)")
		}
	}

	@Test func theScanCatchesAHardCodedMetric() {
		for dodge in [".font(.system(size: 12, weight: .semibold))", "RoundedRectangle(cornerRadius: 14)", "VStack(spacing: 2) {", "HStack(alignment: .top, spacing: 6)"] {
			#expect(!Self.metricViolations(in: Substring(dodge)).isEmpty, "\(dodge)")
		}
		for allowed in ["VStack(spacing: 0) {", "HStack(spacing: Spacing.s2)", "RoundedRectangle(cornerRadius: Radius.section)", ".font(.text(.caption))"] {
			#expect(Self.metricViolations(in: Substring(allowed)).isEmpty, "\(allowed)")
		}
	}
}
