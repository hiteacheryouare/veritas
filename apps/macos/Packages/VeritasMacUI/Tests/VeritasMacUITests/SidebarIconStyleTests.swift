import Foundation
import Testing

/// Grievance 10: in a `.sidebar` list, a Label's icon left to the list's
/// automatic tint follows the window's key state and flickers while Mission
/// Control scales the window. Every such icon gets an explicit style. A
/// menu's own label isn't a list row, so it's left alone.
struct SidebarIconStyleTests {
	static let sources = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../Sources/VeritasMacUI")
		.standardizedFileURL

	static let styled = ["SidebarIconLabelStyle()", ".foregroundStyle("]

	/// The `Label(…, systemImage:)` lines in `text` with no explicit style within the next three lines.
	static func unstyledLabels(in text: String) -> [Int] {
		let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
		return lines.indices.filter { index in
			guard lines[index].contains("Label("), lines[index].contains("systemImage:") else { return false }
			if index > 0, lines[index - 1].contains("label: {") { return false }
			let following = lines[index...min(index + 3, lines.count - 1)].joined(separator: "\n")
			return !styled.contains { following.contains($0) }
		}
	}

	@Test func everySidebarListIconHasAnExplicitStyle() throws {
		let files = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
			.compactMap { $0 as? URL }
			.filter { $0.pathExtension == "swift" }
		var sidebarFiles = 0
		var problems: [String] = []
		for file in files {
			let text = try String(contentsOf: file, encoding: .utf8)
			guard text.contains(".listStyle(.sidebar)") else { continue }
			sidebarFiles += 1
			problems += Self.unstyledLabels(in: text).map { "\(file.lastPathComponent):\($0 + 1)" }
		}
		#expect(sidebarFiles >= 2, "the scan found the sidebar and the packet's page list")
		#expect(problems.isEmpty, "Give these icons SidebarIconLabelStyle or a foregroundStyle: \(problems)")
	}

	@Test func theScanCatchesAnIconLeftToTheListTint() {
		#expect(Self.unstyledLabels(in: "Label(\"Budget\", systemImage: \"tray\")\n\t.tag(1)") == [0])
		#expect(Self.unstyledLabels(in: "Label(\"Budget\", systemImage: \"tray\")\n\t.labelStyle(SidebarIconLabelStyle())").isEmpty)
	}
}
