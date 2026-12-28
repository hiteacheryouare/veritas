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
			(/\.popover\(\s*(?:isPresented|item)\s*:/, "a system popover, which is glass on macOS 27; use .veritasPopover so it sits on surface-raised"),
			(/\bNSPopover(?:\s*\(\s*\)|\.init\s*\()|:\s*NSPopover\s*=\s*\.init\(/, "a bare NSPopover, which is glass on macOS 27; use NSPopover.raised so it sits on surface-raised"),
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

	/// The source with CRLF made LF and every comment blanked to spaces, so line numbers
	/// still match the file and nothing commented out counts.
	static func normalised(_ source: String) -> String {
		let scalars = Array(source.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)
		enum Mode { case code, line, block(depth: Int), string(hashes: Int, multiline: Bool) }
		var mode = Mode.code
		var output = String.UnicodeScalarView()
		var index = 0
		func next(_ offset: Int = 1) -> Unicode.Scalar? { index + offset < scalars.count ? scalars[index + offset] : nil }
		func blank(_ count: Int) {
			for scalar in scalars[index..<min(index + count, scalars.count)] { output.append(scalar == "\n" ? "\n" : " ") }
			index += count
		}
		func keep(_ count: Int) {
			output.append(contentsOf: scalars[index..<min(index + count, scalars.count)])
			index += count
		}
		func closes(hashes: Int, multiline: Bool) -> Int? {
			let quotes = multiline ? 3 : 1
			let end = index + quotes + hashes
			guard end <= scalars.count else { return nil }
			let matches = scalars[index..<index + quotes].allSatisfy { $0 == "\"" } && scalars[index + quotes..<end].allSatisfy { $0 == "#" }
			return matches ? quotes + hashes : nil
		}
		while index < scalars.count {
			let scalar = scalars[index]
			switch mode {
			case .code:
				if scalar == "/", next() == "/" {
					mode = .line
					blank(2)
				} else if scalar == "/", next() == "*" {
					mode = .block(depth: 1)
					blank(2)
				} else if scalar == "\"" || scalar == "#" {
					var hashes = 0
					while index + hashes < scalars.count, scalars[index + hashes] == "#" { hashes += 1 }
					guard index + hashes < scalars.count, scalars[index + hashes] == "\"" else {
						keep(max(hashes, 1))
						continue
					}
					let multiline = next(hashes + 1) == "\"" && next(hashes + 2) == "\""
					mode = .string(hashes: hashes, multiline: multiline)
					keep(hashes + (multiline ? 3 : 1))
				} else {
					keep(1)
				}
			case .line:
				if scalar == "\n" { mode = .code }
				blank(1)
			case .block(let depth):
				if scalar == "/", next() == "*" {
					mode = .block(depth: depth + 1)
					blank(2)
				} else if scalar == "*", next() == "/" {
					mode = depth == 1 ? .code : .block(depth: depth - 1)
					blank(2)
				} else {
					blank(1)
				}
			case .string(let hashes, let multiline):
				if scalar == "\\", hashes == 0 {
					keep(2)
				} else if let length = closes(hashes: hashes, multiline: multiline) {
					mode = .code
					keep(length)
				} else {
					if scalar == "\n", !multiline { mode = .code }
					keep(1)
				}
			}
		}
		return String(output)
	}

	/// Text every forbidden pattern contains, checked first because a regex per line is slow.
	static let hints = ["Style", ".sheet", ".alert", ".confirmationDialog", "dismiss", ".popover", "NSPopover"]
	static let metricHints = ["size:", "cornerRadius:", "spacing:"]

	static func violations(in line: Substring) -> [String] {
		guard let code = code(line), hints.contains(where: { code.contains($0) }) else { return [] }
		return forbidden.filter { code.contains($0.pattern) }.map(\.name)
	}

	static func metricViolations(in line: Substring) -> [String] {
		guard let code = code(line), metricHints.contains(where: { code.contains($0) }) else { return [] }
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
				let lines = normalised(try String(contentsOf: file, encoding: .utf8)).split(separator: "\n", omittingEmptySubsequences: false)
				for (index, line) in lines.enumerated() {
					found += check(line).map { "\(file.lastPathComponent):\(index + 1) uses \($0)" }
				}
			}
		}
		return found
	}

	@Test func noScreenUsesAStockLookOrASystemDialog() throws {
		let found = try Self.scan(Self.violations)
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	/// Files that may still run an `NSAlert`, by name. Every dialog is a takeover (design/system.md §5).
	static let nsAlertAllowed: Set<String> = []

	static func nsAlertViolations(in line: Substring) -> [String] {
		guard let code = code(line), code.contains("NSAlert"), code.contains(/\bNSAlert\b/) else { return [] }
		return ["a system NSAlert; use .takeoverConfirm"]
	}

	@Test func noScreenRunsASystemAlert() throws {
		let found = try Self.scan(Self.nsAlertViolations, exempt: Self.nsAlertAllowed)
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func theScanCatchesAnNSAlert() {
		for dodge in ["let alert = NSAlert()", "NSAlert(error: error).runModal()", "let alert: NSAlert = .init()"] {
			#expect(!Self.nsAlertViolations(in: Substring(dodge)).isEmpty, "\(dodge)")
		}
		for allowed in ["// let alert = NSAlert()", "guard response == .alertFirstButtonReturn else { return }", ".takeoverConfirm(\"Delete?\", isPresented: $x) {"] {
			#expect(Self.nsAlertViolations(in: Substring(allowed)).isEmpty, "\(allowed)")
		}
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
			".toggleStyle(.switch)", ".toggleStyle(.checkbox)", ".toggleStyle(.button)",
			".popover(isPresented: $isShown, arrowEdge: .bottom) {", ".popover(item: $renaming) { account in", ".popover( isPresented : $x) {",
			"let popover = NSPopover()", "self.popover = NSPopover( )", "NSPopover.init()", "let popover: NSPopover = .init()"
		]
		for dodge in dodges {
			#expect(!Self.violations(in: Substring(dodge)).isEmpty, "\(dodge)")
		}
		let allowed = [
			".buttonStyle(.primary)", ".buttonStyle(.secondary)", ".buttonStyle(.plain)", ".buttonStyle(.accentLink)", ".textFieldStyle(.plain)",
			"// .buttonStyle(.bordered)", ".takeover(isPresented: $x, size: .small) {", "@Environment(\\.dismissTakeover) private var dismiss", "self = .alert(ErrorAlert(title: message))", "case .alert(let content):",
			".toggleStyle(.switch).veritasToggle()", ".segmentedChoice()",
			".veritasPopover(isPresented: $isShown, arrowEdge: .bottom) {", ".veritasPopover(item: $renaming) { account in",
			"let popover = NSPopover.raised { _ in", "center.addObserver(forName: NSPopover.didCloseNotification, object: nil, queue: .main) { _ in"
		]
		for allowed in allowed {
			#expect(Self.violations(in: Substring(allowed)).isEmpty, "\(allowed)")
		}
	}

	/// The actions closure of each `takeoverConfirm` call, with the line the call starts on.
	static func confirmActions(in source: String) -> [(line: Int, actions: String)] {
		let source = normalised(source)
		let text = Array(source)
		var found: [(line: Int, actions: String)] = []
		var searchFrom = source.startIndex
		while let call = source.range(of: "takeoverConfirm(", range: searchFrom..<source.endIndex) {
			searchFrom = call.upperBound
			guard !source[..<call.lowerBound].hasSuffix("func ") else { continue }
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
			found.append((source[..<call.lowerBound].filter { $0 == "\n" }.count + 1, String(text[open..<index])))
		}
		return found
	}

	/// Each `takeoverConfirm` whose actions hold more than one button that is neither
	/// `role: .cancel` nor `.confirmSecondary()`, as the line it starts on.
	static func confirmsWithSeveralPrimaries(in source: String) -> [Int] {
		confirmActions(in: source).compactMap { line, actions in
			let buttons = actions.ranges(of: /\b(?:Confirm)?Button\s*[({]/)
			let loops = actions.ranges(of: /\bForEach\s*\(/)
			var primaries = 0
			for (position, button) in buttons.enumerated() {
				let end = position + 1 < buttons.count ? buttons[position + 1].lowerBound : actions.endIndex
				let chunk = actions[button.lowerBound..<end]
				guard !chunk.contains("role: .cancel"), !chunk.contains(".confirmSecondary()") else { continue }
				let inLoop = loops.contains { loop in
					guard loop.upperBound <= button.lowerBound else { return false }
					let between = actions[loop.upperBound..<button.lowerBound]
					return between.filter { $0 == "{" }.count > between.filter { $0 == "}" }.count
				}
				primaries += inLoop ? 2 : 1
			}
			return primaries > 1 ? line : nil
		}
	}

	/// Each `takeoverConfirm` with a plain `Button` among its actions. A plain button
	/// closes the confirm only through its style, which an accessibility press skips.
	static func confirmsWithPlainButtons(in source: String) -> [Int] {
		confirmActions(in: source).compactMap { line, actions in
			actions.contains(/\bButton\s*[({]/) ? line : nil
		}
	}

	static func confirmScan(_ check: (String) -> [Int], exempt: Set<String> = []) throws -> [String] {
		var found: [String] = []
		for folder in Self.sources {
			let root = Self.packages.appending(path: folder).standardizedFileURL
			let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
			for file in files.compactMap({ $0 as? URL }) where file.pathExtension == "swift" && !exempt.contains(file.lastPathComponent) {
				let source = try String(contentsOf: file, encoding: .utf8)
				found += check(source).map { "\(file.lastPathComponent):\($0)" }
			}
		}
		return found
	}

	@Test func everyConfirmActionClosesTheConfirmItself() throws {
		let found = try Self.confirmScan(Self.confirmsWithPlainButtons)
		#expect(found.isEmpty, "use ConfirmButton for a confirm's actions: \(found.joined(separator: ", "))")
	}

	@Test func theScanCatchesAPlainButtonInAConfirm() {
		let plain = """
		content.takeoverConfirm(item: $x, title: { "Delete \\($0.name)?" }) { item in
			ConfirmButton("Keep") {}
				.confirmSecondary()
			Button("Delete", role: .destructive) { delete(item) }
		}
		"""
		let confirmed = """
		takeoverConfirm("Delete?", isPresented: $x) {
			ConfirmButton("Delete", role: .destructive) { delete() }
		}
		"""
		#expect(Self.confirmsWithPlainButtons(in: plain) == [1])
		#expect(Self.confirmsWithPlainButtons(in: confirmed).isEmpty)
		#expect(Self.confirmsWithSeveralPrimaries(in: "takeoverConfirm(\"A?\", isPresented: $x) {\n\tConfirmButton(\"A\") {}\n\tConfirmButton(\"B\") {}\n}") == [1], "ConfirmButtons count as primaries too")
	}

	/// Each `takeoverConfirm(item:)` whose actions ignore the item they are given. The
	/// confirm clears the item as it closes, so an action that reads it back finds nothing.
	static func confirmsIgnoringTheirItem(in source: String) -> [Int] {
		confirmActions(in: source).compactMap { line, actions in
			actions.contains(/^\{\s*_\s+in\b/) ? line : nil
		}
	}

	@Test func everyConfirmActsOnTheItemItIsGiven() throws {
		let found = try Self.confirmScan(Self.confirmsIgnoringTheirItem)
		#expect(found.isEmpty, "name the item in the actions closure and act on it: \(found.joined(separator: ", "))")
	}

	@Test func theScanCatchesAConfirmThatIgnoresItsItem() {
		func confirm(_ item: String) -> String {
			"""
			content.takeoverConfirm(
				item: $x,
				title: { _ in "Delete?" }
			) { \(item) in
				ConfirmButton("Delete", role: .destructive) { Task { await model.delete() } }
			}
			"""
		}
		#expect(Self.confirmsIgnoringTheirItem(in: confirm("_")) == [1])
		#expect(Self.confirmsIgnoringTheirItem(in: confirm("item")).isEmpty)
	}

	@Test func everyConfirmHasOnePrimary() throws {
		let found = try Self.confirmScan(Self.confirmsWithSeveralPrimaries)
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
		let afterAnInnerLoop = """
		.takeoverConfirm("Merge?", isPresented: $x) {
			ForEach(groups) { group in
				ForEach(group.payees) { payee in
					Button("Keep \\(payee.name)") { merge(payee) }
						.confirmSecondary()
				}
				Button("Keep \\(group.name)") { merge(group) }
			}
		}
		"""
		let spacedLoop = """
		.takeoverConfirm("Merge?", isPresented: $x) {
			ForEach (payees) { payee in
				Button("Keep \\(payee.name)") { merge(payee) }
			}
		}
		"""
		let commentedOut = """
		.takeoverConfirm("Open?", isPresented: $x) {
			Button("Open Anyway") { open() }
			// Button("Open Read-Only") { read() }
			/* Button("Open Copy") { copy() } */
		}
		"""
		let crlf = "\r\n\r\n.takeoverConfirm(\"Open?\", isPresented: $x) {\r\n\tButton(\"A\") {}\r\n\tButton(\"B\") {}\r\n}\r\n"
		#expect(Self.confirmsWithSeveralPrimaries(in: afterAnInnerLoop) == [1], "a button after a closed inner loop is still in the outer one")
		#expect(Self.confirmsWithSeveralPrimaries(in: spacedLoop) == [1], "ForEach (")
		#expect(Self.confirmsWithSeveralPrimaries(in: commentedOut).isEmpty, "commented-out buttons don't count")
		#expect(Self.confirmsWithSeveralPrimaries(in: crlf) == [3], "a CRLF checkout counts lines once")
	}

	/// Glass in a key window fills with the environment's tint, and the window root tints
	/// with the ink, so glass that doesn't set its own tint draws as an ink capsule. Lines
	/// where `.buttonStyle(.glass…)` sits in a modifier chain with no `.tint(`.
	static func untintedGlass(in source: String) -> [Int] {
		let lines = normalised(source).split(separator: "\n", omittingEmptySubsequences: false)
		let continues = { (line: Substring) in line.trimmingCharacters(in: .whitespaces).hasPrefix(".") }
		let blank = { (line: Substring) in line.allSatisfy(\.isWhitespace) }
		return lines.indices.filter { index in
			guard lines[index].contains(".buttonStyle("), lines[index].contains(/\.buttonStyle\(\s*\.glass(?:Prominent)?\s*\)/) else { return false }
			var first = index
			while continues(lines[first]), let previous = lines[..<first].lastIndex(where: { !blank($0) }) { first = previous }
			var last = index
			while let following = lines[(last + 1)...].firstIndex(where: { !blank($0) }), continues(lines[following]) { last = following }
			return !lines[first...last].contains { $0.contains(".tint(") }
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
		#expect(Self.untintedGlass(in: "Button(configuration)\r\n\t.buttonStyle(.glass)\r\n\t.tint(nil)\r\n").isEmpty, "a CRLF checkout")
		#expect(Self.untintedGlass(in: "Button(configuration)\r\n\t.buttonStyle(.glass)\r\n\t.bold()\r\n") == [2], "a CRLF checkout")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t.buttonStyle( .glass )\n\t.bold()") == [2], "spaced parentheses")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t.buttonStyle(.glass)\n\t.fontWeight(.medium)\n\n\t.tint(nil)").isEmpty, "a tint further down the chain")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t.tint(nil)\n\t.buttonStyle(.glass)").isEmpty, "a tint above the style")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t// .tint(nil)\n\t.buttonStyle(.glass)") == [3], "a commented-out tint")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t.buttonStyle(.glass) // .tint(nil)") == [2], "a tint in a trailing comment")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t// .buttonStyle(.glass)\n\t.bold()").isEmpty, "commented-out glass")
		#expect(Self.untintedGlass(in: "Button(configuration)\n\t/* .buttonStyle(.glass) */\n\t.bold()").isEmpty, "glass in a block comment")
		#expect(Self.untintedGlass(in: "Text(\"// not a comment\")\nButton(configuration)\n\t.buttonStyle(.glass)") == [3], "a string with slashes")
		#expect(Self.untintedGlass(in: "Button(a)\n\t.buttonStyle(.glass)\n\t.tint(nil)\nButton(b)\n\t.buttonStyle(.glass)") == [5], "the next button's tint isn't this one's")
	}

	@Test func normalisingKeepsLinesAndStrings() {
		#expect(Self.normalised("a\r\nb // c\r\n/* d\r\ne */ f") == "a\nb     \n    \n     f")
		#expect(Self.normalised("let s = \"a // b\"") == "let s = \"a // b\"")
		#expect(Self.normalised("let s = \"\\\"// b\" // c") == "let s = \"\\\"// b\"     ")
		#expect(Self.normalised("let s = #\"a \\\" // b\"#") == "let s = #\"a \\\" // b\"#")
		#expect(Self.normalised("let s = \"\"\"\n// b\n\"\"\" // c") == "let s = \"\"\"\n// b\n\"\"\"     ")
		#expect(Self.normalised("/* a /* b */ c */d") == "                 d")
		#expect(Self.normalised("#if DEBUG // x") == "#if DEBUG     ")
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
