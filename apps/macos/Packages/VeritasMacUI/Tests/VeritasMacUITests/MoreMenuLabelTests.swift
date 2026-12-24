import AppKit
import Foundation
import SwiftUI
import Testing
import VeritasDesign

/// A `…` menu draws its symbol and keeps its name for VoiceOver and the tooltip,
/// so "Actions for New couch" never shows as text beside the symbol. Only a menu
/// whose name is its point (a register's Filters) shows its title.
@MainActor
@Suite(.serialized)
struct MoreMenuLabelTests {
	static let titled: Set<String> = ["register.filters"]

	private func size(_ view: some View) -> CGSize {
		let host = NSHostingView(rootView: view)
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		return host.fittingSize
	}

	private func width(_ view: some View) -> CGFloat { size(view).width }

	/// Connect's `…` sits in a row of glass buttons and draws at their height.
	@Test(arguments: [ControlSize.small, .regular, .large])
	func aGlassMoreMenuIsAsTallAsTheButtonsBesideIt(controlSize: ControlSize) {
		let menu = size(MoreMenu(identifier: "test.more", isGlass: true) { Button("Copy JSON") {} }.controlSize(controlSize))
		let button = size(Button("Paste Reply") {}.buttonStyle(.secondary).controlSize(controlSize))
		#expect(menu.height == button.height, "\(controlSize): the menu is \(menu.height) tall, the button \(button.height)")
		#expect(menu.width < 64, "only the symbol: \(menu.width)")
	}

	@Test func aMoreMenuDrawsOnlyItsSymbol() {
		let long = "Actions for $0.00 on January 1, 2026, Checking"
		let menu = width(MoreMenu(long, identifier: "test.more") { Button("Rename…") {} })
		let titled = width(MoreMenu(long, identifier: "test.more", showsTitle: true) { Button("Rename…") {} })
		let bare = width(MoreMenu("…", identifier: "test.more") { Button("Rename…") {} })
		#expect(menu == bare, "the label's length changes nothing on screen: \(menu) vs \(bare)")
		#expect(menu < 48, "only the symbol: \(menu)")
		#expect(titled > menu + 100, "the opt-out shows its title: \(titled)")
	}

	@Test func onlyAllowedMenusShowTheirTitle() throws {
		let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
		let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
		var titled: [String] = []
		for case let file as URL in files where file.pathExtension == "swift" {
			let source = try String(contentsOf: file, encoding: .utf8)
			for match in source.matches(of: /MoreMenu\((?<arguments>[^{]*?)\)\s*\{/) where match.arguments.contains("showsTitle: true") {
				let id = match.arguments.firstMatch(of: /identifier:\s*"(?<id>[^"]+)"/)?.id
				titled.append(id.map(String.init) ?? "\(file.lastPathComponent): \(match.arguments)")
			}
		}
		#expect(Set(titled) == Self.titled, "a … menu shows its title only when the name is the point: \(titled)")
	}
}
