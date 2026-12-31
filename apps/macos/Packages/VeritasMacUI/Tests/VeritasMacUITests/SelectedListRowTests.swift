import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The lists and the table in dialogs mark their current row the way the sidebar does: no system
/// highlight, the neutral `surface-selected` fill, and the row's own ink. Each dialog is the real one, in
/// a window that is really ordered in, because SwiftUI builds a list's table again then. Its table is
/// focused in a window that counts as key, where the system's highlight would be at its strongest.
@MainActor
@Suite(.serialized, .processGlobals)
struct SelectedListRowTests {
	@Test(arguments: [false, true])
	func thePacketsCurrentPageIsTheNeutralFillWithItsOwnInk(dark: Bool) async throws {
		try await PictureHousehold.open { workspace in
			let statements = StatementsModel(workspace: workspace, today: PictureHousehold.today)
			await statements.load()
			let packet = StatementPacketModel(workspace: workspace, year: statements.packetYear, first: statements.setFirstDay, last: statements.effectiveEnd, periodTitle: statements.setPeriodTitle)
			let income = try #require(packet.packet.pages.first { $0.title == "Income statement" }, "the packet has the income statement")
			packet.selection = income.id
			let dialog = try await Dialog(dark: dark, identities: workspace.identities, size: .large) { StatementPacketSheet(model: packet) {} }
			defer { dialog.close() }
			try await dialog.expectNeutralSelection(ink: .textPrimary, words: 36...150) { packet.selection }
		}
	}

	@Test(arguments: [false, true])
	func openBudgetsCurrentBudgetIsTheNeutralFillWithItsOwnInk(dark: Bool) async throws {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "Cabin Fund", document: URL(filePath: "/Users/Shared/Household/Cabin Fund.veritas"))
		recents.opened(name: "Our Budget", document: URL(filePath: "/Users/Shared/Household/Our Budget.veritas"))
		try #require(recents.entries.count == 2, "the made-up budgets are listed")
		let dialog = try await Dialog(dark: dark, identities: IdentityDirectory(accounts: [], categories: []), size: .medium) {
			OpenBudgetSheet(recents: recents) { _ in } openOther: {} delete: { _ in }
		}
		defer { dialog.close() }
		try await dialog.expectNeutralSelection(ink: .textSecondary, words: nil) { nil as Int? }
	}

	@Test(arguments: [false, true])
	func aSelectedPayeeIsTheNeutralFillWithItsOwnInk(dark: Bool) async throws {
		try await PictureHousehold.open { workspace in
			let model = PayeesModel(workspace: workspace)
			await model.load()
			let shown = model.shown
			let first = try #require(shown.indices.first { shown[$0].transferAccountId == nil && $0 + 1 < shown.count && shown[$0 + 1].transferAccountId != nil }, "a payee with an account's payee after it")
			model.selection = [shown[first].id]
			let dialog = try await Dialog(dark: dark, identities: workspace.identities, size: .large) { PayeesSheet(model: model) }
			defer { dialog.close() }
			try await dialog.expectNeutralSelection(ink: .textPrimary, words: 12...200, then: .textSecondary) { model.selection }
		}
	}

	@Test func aSelectedPayeeKeepsItsFillWhenItsRowIsReused() async throws {
		// Merge acts on the selected payees, so a row that came back without its mark would hide one.
		try await PictureHousehold.open { workspace in
			let model = PayeesModel(workspace: workspace)
			await model.load()
			model.selection = [try #require(model.shown.first { $0.transferAccountId == nil }, "a payee").id]
			let dialog = try await Dialog(dark: false, identities: workspace.identities, size: .large) { PayeesSheet(model: model) }
			defer { dialog.close() }
			try await dialog.expectFillSurvivesScrolling(ink: .textPrimary, words: 12...200)
		}
	}

	@Test func thePayeesTableFillsItsDialogAtEveryWindowSize() async throws {
		try await PictureHousehold.open { workspace in
			let model = PayeesModel(workspace: workspace)
			await model.load()
			var below: [CGFloat] = []
			for size in [ScreenPicture.size, WorkspaceWindow.minimumSize] {
				let window = TakeoverWindow(size: size) {
					PresentedOnce(size: .large) { PayeesSheet(model: model).environment(\.identities, workspace.identities) }.tint(Color.accentFill).background(.surfaceWindow)
				}
				defer { window.close() }
				try #require(await window.until { Self.table(in: window.host) != nil }, "the payees open")
				await window.settle(1)
				let scroll = try #require(Self.table(in: window.host)?.enclosingScrollView)
				var table = window.host.convert(scroll.bounds, from: scroll)
				if !window.host.isFlipped { table.origin.y = window.host.bounds.height - table.maxY }
				let card = try Picture.card(in: try await Picture.settled(window.host))
				#expect(table.minY > card.minY + 60 && table.maxY < card.maxY - 40, "\(size): the table \(table) sits inside the card \(card) under the title and above the footer")
				below.append(card.maxY - table.maxY)
			}
			#expect(abs(below[0] - below[1]) <= 1, "the footer under the table is the same at both sizes, so the table takes the rest: \(below)")
		}
	}

	@MainActor
	private struct Dialog {
		let window: TakeoverWindow
		let parked: ParkedWindow
		let dark: Bool

		init(dark: Bool, identities: IdentityDirectory, size: TakeoverSize, content: @escaping () -> some View) async throws {
			let window = TakeoverWindow(size: ScreenPicture.size) {
				PresentedOnce(size: size) { content().environment(\.identities, identities) }.tint(Color.accentFill).background(.surfaceWindow)
			}
			let opened = await window.until { SelectedListRowTests.table(in: window.host) != nil }
			if !opened { window.close() }
			try #require(opened, "the dialog opens with its list")
			await window.settle(1)
			self.window = window
			parked = ParkedWindow.park(window.host, appearance: dark ? .darkAqua : .aqua)
			self.dark = dark
			await window.settle(1)
		}

		func close() {
			parked.remove()
			window.close()
		}

		var host: NSView { window.host }

		/// The selected row, then the one below it after the down arrow moves the selection there.
		func expectNeutralSelection<ID: Equatable>(ink: ColorToken, words: ClosedRange<CGFloat>?, then nextInk: ColorToken? = nil, selection: () -> ID?) async throws {
			let table = try live()
			try #require(parked.makeFirstResponder(table), "the list takes focus")
			let first = table.selectedRow
			try #require(first >= 0 && first + 1 < table.numberOfRows, "a row is selected and one follows it")
			let before = selection()
			try await expectOneFill(at: first, ink: ink, words: words)

			for type in [NSEvent.EventType.keyDown, .keyUp] {
				parked.sendEvent(NSEvent.keyEvent(
					with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: parked.windowNumber,
					context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125
				)!)
			}
			try #require(await window.until { table.selectedRow == first + 1 }, "the down arrow moves the selection")
			_ = try live()
			if before != nil { #expect(selection() != before, "the model follows the list") }
			try await expectOneFill(at: first + 1, ink: nextInk ?? ink, words: words)
		}

		/// Scrolls the selected row out of view until the table has given its row view up, and back.
		func expectFillSurvivesScrolling(ink: ColorToken, words: ClosedRange<CGFloat>) async throws {
			let table = try live()
			try #require(parked.makeFirstResponder(table), "the list takes focus")
			let selected = table.selectedRow
			try #require(selected >= 0, "a row is selected")
			try await expectOneFill(at: selected, ink: ink, words: words)
			table.scrollRowToVisible(table.numberOfRows - 1)
			let released = await window.until {
				let away = table.rows(in: table.visibleRect)
				return !(away.lowerBound..<away.upperBound).contains(selected) && table.rowView(atRow: selected, makeIfNecessary: false) == nil
			}
			try #require(released, "the selected row leaves the view and its row view is given up: \(table.rows(in: table.visibleRect))")
			table.scrollRowToVisible(selected)
			try #require(await window.until { table.rowView(atRow: selected, makeIfNecessary: false) != nil }, "the selected row is drawn again")
			try #require(table.selectedRow == selected, "the selection is still the table's")
			try await expectOneFill(at: selected, ink: ink, words: words)
		}

		/// Every table SwiftUI has built has its highlight off, and so do the rows of the one on top. After the
		/// window's appearance changes, SwiftUI can leave the table it replaced underneath the new one.
		private func live() throws -> NSTableView {
			let tables = SelectedListRowTests.tables(in: host)
			#expect(!tables.isEmpty && tables.allSatisfy { $0.selectionHighlightStyle == .none }, "dark \(dark): every table's highlight is off: \(tables.map { $0.selectionHighlightStyle.rawValue })")
			let table = try #require(tables.last)
			let rows = table.rows(in: table.visibleRect)
			let styles = (rows.lowerBound..<rows.upperBound).compactMap { table.rowView(atRow: $0, makeIfNecessary: false)?.selectionHighlightStyle }
			#expect(!styles.isEmpty && styles.allSatisfy { $0 == .none }, "dark \(dark): its row views agree: \(styles.map { $0.rawValue })")
			return table
		}

		/// The selected row is surface-selected over what the other rows draw, every other row is
		/// unfilled, and the selected row's words are `ink`.
		private func expectOneFill(at selected: Int, ink: ColorToken, words: ClosedRange<CGFloat>?) async throws {
			let table = try live()
			let selection = dark ? ColorToken.surfaceSelected.dark : ColorToken.surfaceSelected.light
			var drawn: [Int: Drawn] = [:]
			var filled: [Int] = []
			func base() -> RGBA? {
				drawn.keys.sorted().first { $0 != selected }.flatMap { drawn[$0]?.background }
			}
			// The fill follows the selection a frame or more after the table's own selection changes.
			let end = ContinuousClock.now + .seconds(60)
			repeat {
				let bitmap = try await Picture.settled(host)
				let rows = table.rows(in: table.visibleRect)
				drawn = [:]
				for row in rows.lowerBound..<rows.upperBound { drawn[row] = try Drawn(bitmap, host: host, from: table, rect: table.rect(ofRow: row)) }
				filled = drawn.compactMap { row, picture in
					base().flatMap { distance(picture.background, Contrast.over(selection, $0)) < 0.02 ? row : nil }
				}
				if filled == [selected] { break }
				try await Task.sleep(for: .milliseconds(200))
			} while ContinuousClock.now < end
			let current = try #require(drawn[selected])
			let under = try #require(base())
			#expect(filled.sorted() == [selected], "dark \(dark): only row \(selected) has the fill, \(current.background.name) over \(under.name); filled: \(filled.sorted())")
			let region = words ?? (current.widthInPoints * 0.6)...current.widthInPoints
			let found = current.furthest(from: current.background, in: region)
			let expected = dark ? ink.dark : ink.light
			#expect(distance(found, expected) < 0.03, "dark \(dark): row \(selected)'s words are \(found.name), its own ink is \(expected.name)")
			let ratio = Contrast.ratio(expected, current.background)
			#expect(ratio >= 4.5, "dark \(dark): row \(selected)'s ink \(expected.name) on its fill \(current.background.name) reads at \(ratio)")
		}
	}

	@MainActor
	private struct Drawn {
		let width: Int
		let height: Int
		let scale: CGFloat
		let bytes: [UInt8]

		init(_ bitmap: NSBitmapImageRep, host: NSView, from table: NSTableView, rect: CGRect) throws {
			var area = host.convert(rect, from: table)
			if !host.isFlipped { area.origin.y = host.bounds.height - area.maxY }
			scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
			let pixels = CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale).integral
			let image = try #require(bitmap.cgImage?.cropping(to: pixels))
			(width, height) = (image.width, image.height)
			var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
			try bytes.withUnsafeMutableBytes { buffer in
				let context = try #require(CGContext(
					data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
					space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
				))
				context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
			}
			self.bytes = bytes
		}

		var widthInPoints: CGFloat { CGFloat(width) / scale }

		func color(_ x: Int, _ y: Int) -> RGBA {
			let i = (y * width + x) * 4
			return RGBA(UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]))
		}

		/// The commonest colour in the middle third of the row: its background, whatever sits on it.
		var background: RGBA {
			var counts: [UInt32: Int] = [:]
			for y in height / 3..<height * 2 / 3 {
				for x in 0..<width {
					let i = (y * width + x) * 4
					counts[UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]), default: 0] += 1
				}
			}
			return RGBA(counts.max { $0.value < $1.value }!.key)
		}

		/// The colour furthest from `background` in the middle third of the row, between where the background starts and ends
		/// along its middle line, so the surface around a rounded, inset fill is never taken for words.
		func furthest(from background: RGBA, in points: ClosedRange<CGFloat>) -> RGBA {
			let middle = (0..<width).filter { color($0, height / 2) == background }
			guard let first = middle.first, let last = middle.last else { return background }
			let columns = max(first, Int(points.lowerBound * scale))..<min(last + 1, Int(points.upperBound * scale))
			var furthest = background
			for y in height / 3..<height * 2 / 3 {
				for x in columns where distance(color(x, y), background) > distance(furthest, background) {
					furthest = color(x, y)
				}
			}
			return furthest
		}
	}

	static func tables(in view: NSView) -> [NSTableView] {
		TakeoverWindow.views(in: view, of: NSTableView.self)
	}

	static func table(in view: NSView) -> NSTableView? {
		tables(in: view).first
	}
}

private func distance(_ a: RGBA, _ b: RGBA) -> Double {
	((a.red - b.red) * (a.red - b.red) + (a.green - b.green) * (a.green - b.green) + (a.blue - b.blue) * (a.blue - b.blue)).squareRoot()
}

private extension RGBA {
	var name: String {
		String(format: "#%02x%02x%02x", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
	}
}
