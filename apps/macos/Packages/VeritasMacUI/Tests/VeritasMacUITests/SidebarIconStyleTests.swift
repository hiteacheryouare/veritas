import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// Grievance 10: in a `.sidebar` list, a Label's icon left to the list's
/// automatic tint follows the window's key state and flickers while Mission
/// Control scales the window. Every such icon gets an explicit style. A
/// menu's own label isn't a list row, so it's left alone.
@Suite(.processGlobals)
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

	/// design/system.md, Sidebar rows: the symbol is text-secondary whatever the accent,
	/// so a vivid accent leaves no colored pixel in the row.
	@MainActor @Test func theSymbolIsGreyWhateverTheAccent() throws {
		defer { AccentSelection.shared.choice = .default }
		AccentSelection.shared.choice = .preset(.bubblegum)
		let row = Label("Budget", systemImage: "tray.full.fill")
			.labelStyle(SidebarIconLabelStyle())
			.font(.system(.title))
			.padding(8)
			.background(Color.white)
			.environment(\.colorScheme, .light)
		let host = NSHostingView(rootView: row)
		host.frame.size = host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		var saturation: CGFloat = 0
		for y in 0..<bitmap.pixelsHigh {
			for x in 0..<bitmap.pixelsWide {
				guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.brightnessComponent < 0.95 else { continue }
				saturation = max(saturation, color.saturationComponent)
			}
		}
		#expect(saturation < 0.12, "the symbol takes no accent: saturation \(saturation)")
	}
}
