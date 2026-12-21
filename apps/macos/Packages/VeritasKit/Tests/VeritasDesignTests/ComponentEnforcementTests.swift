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

	/// Each `.takeoverConfirm` whose actions hold more than one button that is neither
	/// `role: .cancel` nor `.confirmSecondary()`, as the line it starts on.
	static func confirmsWithSeveralPrimaries(in source: String) -> [Int] {
		let text = Array(source)
		var found: [Int] = []
		var searchFrom = source.startIndex
		while let call = source.range(of: ".takeoverConfirm(", range: searchFrom..<source.endIndex) {
			searchFrom = call.upperBound
			var index = source.distance(from: source.startIndex, to: call.upperBound)
			var depth = 1
			while depth > 0, index < text.count {
				if text[index] == "(" { depth += 1 } else if text[index] == ")" { depth -= 1 }
				index += 1
			}
			while index < text.count, text[index] != "{" { index += 1 }
			let open = index
			depth = 0
			repeat {
				guard index < text.count else { break }
				if text[index] == "{" { depth += 1 } else if text[index] == "}" { depth -= 1 }
				index += 1
			} while depth > 0
			guard open < index else { continue }
			let actions = String(text[open..<index])
			let buttons = actions.ranges(of: /\bButton\s*[({]/)
			var primaries = 0
			for (position, button) in buttons.enumerated() {
				let end = position + 1 < buttons.count ? buttons[position + 1].lowerBound : actions.endIndex
				let chunk = actions[button.lowerBound..<end]
				guard !chunk.contains("role: .cancel"), !chunk.contains(".confirmSecondary()") else { continue }
				let before = String(actions[..<button.lowerBound])
				let loop = before.components(separatedBy: "ForEach(").dropFirst().last
				let inLoop = loop.map { $0.filter { $0 == "{" }.count > $0.filter { $0 == "}" }.count } ?? false
				primaries += inLoop ? 2 : 1
			}
			if primaries > 1 {
				found.append(source[..<call.lowerBound].filter { $0 == "\n" }.count + 1)
			}
		}
		return found
	}

	@Test func everyConfirmHasOnePrimary() throws {
		var found: [String] = []
		for folder in Self.sources {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
			for file in files.compactMap({ $0 as? URL }) where file.pathExtension == "swift" {
				let source = try String(contentsOf: file, encoding: .utf8)
				found += Self.confirmsWithSeveralPrimaries(in: source).map { "\(file.lastPathComponent):\($0)" }
			}
		}
		#expect(found.isEmpty, "mark the actions that aren't the confirm's point .confirmSecondary(): \(found.joined(separator: ", "))")
	}

	@Test func theScanCatchesAConfirmWithTwoPrimaries() {
		let two = """
		.takeoverConfirm("Open?", isPresented: $x) {
			Button("Open Anyway") { open() }
			Button("Open Read-Only") { read() }
		}
		"""
		let one = """
		.takeoverConfirm("Open?", isPresented: $x) {
			Button("Open Anyway") { open() }
				.confirmSecondary()
			Button("Not Now", role: .cancel) {}
			Button("Open Read-Only") { read() }
		}
		"""
		let loop = """
		.takeoverConfirm("Merge into which payee?", isPresented: $x) {
			ForEach(payees) { payee in
				Button("Keep \\(payee.name)") { merge(payee) }
			}
		}
		"""
		let loopOfSecondaries = """
		.takeoverConfirm("Merge into which payee?", isPresented: $x, cancelTakesReturn: true) {
			ForEach(payees) { payee in
				Button("Keep \\(payee.name)") { merge(payee) }
					.confirmSecondary()
			}
		}
		"""
		#expect(Self.confirmsWithSeveralPrimaries(in: two) == [1])
		#expect(Self.confirmsWithSeveralPrimaries(in: one).isEmpty)
		#expect(Self.confirmsWithSeveralPrimaries(in: loop) == [1], "a button built in a loop is as many primaries as the loop makes")
		#expect(Self.confirmsWithSeveralPrimaries(in: loopOfSecondaries).isEmpty)
		let labelForm = """
		.takeoverConfirm("Open?", isPresented: $x) {
			Button { open() } label: { Text("Open Anyway") }
			Button { read() } label: { Text("Open Read-Only") }
		}
		"""
		let labelFormMarked = """
		.takeoverConfirm("Open?", isPresented: $x) {
			Button { open() } label: { Text("Open Anyway") }
				.confirmSecondary()
			Button { read() } label: { Text("Open Read-Only") }
		}
		"""
		#expect(Self.confirmsWithSeveralPrimaries(in: labelForm) == [1], "Button { } label: { } counts too")
		#expect(Self.confirmsWithSeveralPrimaries(in: labelFormMarked).isEmpty)
	}

	/// Glass in a key window fills with the environment's tint, and the window root tints
	/// with the ink, so glass that doesn't set its own tint draws as an ink capsule. Lines
	/// where `.buttonStyle(.glass…)` isn't followed by a `.tint(` on the next line.
	static func untintedGlass(in source: String) -> [Int] {
		let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
		return lines.indices.filter { index in
			guard let code = code(Substring(lines[index])), code.contains(".buttonStyle(.glass") else { return false }
			let next = lines.index(after: index) < lines.endIndex ? lines[index + 1] : ""
			return !code.contains(".tint(") && !next.contains(".tint(")
		}.map { $0 + 1 }
	}

	@Test func everyGlassButtonSetsItsOwnTint() throws {
		let folders = Self.sources + ["VeritasKit/Sources/VeritasDesign"]
		var found: [String] = []
		for folder in folders {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
			for file in files.compactMap({ $0 as? URL }) where file.pathExtension == "swift" {
				let source = try String(contentsOf: file, encoding: .utf8)
				found += Self.untintedGlass(in: source).map { "\(file.lastPathComponent):\($0)" }
			}
		}
		#expect(found.isEmpty, "set .tint(nil) or the fill the kind needs: \(found.joined(separator: ", "))")
	}

	@Test func theScanCatchesGlassThatTakesTheWindowsInk() {
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t.buttonStyle(.glass)\n\t.foregroundStyle(.textPrimary)") == [2])
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t.buttonStyle(.glass)\n\t.tint(nil)").isEmpty)
		#expect(Self.untintedGlass(in: "\t.buttonStyle(.glassProminent)\n\t.tint(Color.accentFill)").isEmpty)
		#expect(Self.untintedGlass(in: "Button(configuration)\r\n\t.buttonStyle(.glass)\r\n\t.tint(nil)").isEmpty, "a CRLF checkout reads the same")
		#expect(Self.untintedGlass(in: "Button(configuration)\r\n\t.buttonStyle(.glass)\r\n\t.foregroundStyle(.textPrimary)") == [2])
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
