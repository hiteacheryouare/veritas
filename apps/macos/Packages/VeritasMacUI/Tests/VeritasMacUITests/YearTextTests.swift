import Foundation
import Testing
import VeritasKit

/// A year interpolated into a `LocalizedStringKey` is formatted as a number,
/// so "Watch \(year) Wrapped" read "Watch 2,026 Wrapped". This reads every
/// view for a year handed straight to a localized title.
struct YearTextTests {
	static var titled: Regex<Substring> { /(?:Text|Button|Label|Toggle|Section|Menu|MoreMenu|Link|SectionTitle|Picker|\.help|\.navigationTitle|\.accessibilityLabel|\.accessibilityValue|\.accessibilityHint|LocalizedStringKey)\("[^"]*\\\((?:[A-Za-z_]+\.)*[A-Za-z_]*[Yy]ear\)/ }

	static let sources = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../Sources/VeritasMacUI")
		.standardizedFileURL

	@Test func noViewInterpolatesAYearIntoALocalizedTitle() throws {
		let files = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
		let swift = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
		try #require(!swift.isEmpty)
		var found: [String] = []
		for file in swift {
			let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
			for (index, line) in lines.enumerated() where line.contains(Self.titled) {
				found.append("\(file.lastPathComponent):\(index + 1)")
			}
		}
		#expect(found.isEmpty, "\(found.joined(separator: "\n"))")
	}

	@Test func theScanCatchesAYearAndLetsAFormattedOneThrough() {
		for caught in [#"Button("Watch \(year) Wrapped")"#, #"Text("Packet for \(model.year)")"#, #".help("Wrapped \(report.year)")"#] {
			#expect(caught.contains(Self.titled), "\(caught)")
		}
		for allowed in [#"Text(String(year))"#, #"Text("Wrapped no longer counts it in \(String(year)).")"#, #"Button(WrappedWords.watch(year))"#] {
			#expect(!allowed.contains(Self.titled), "\(allowed)")
		}
	}

	@Test func theWatchButtonReadsTheYearWithoutASeparator() {
		#expect(WrappedWords.watch(2026) == "Watch 2026 Wrapped")
	}
}
