import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// No word or figure about interest is shortened or runs past its edge, in any state, from the smallest window up.
@MainActor
@Suite(.serialized)
struct InterestFitTests {
	@Test(arguments: StubInterest.Scene.allCases)
	func anAccountsPage(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let page = AccountRegisterScreen(workspace: workspace, accountID: InterestScreens.account(scene))
			try await expectWhole(widths: InterestScreens.widths, "\(scene) account", page)
			try await expectWhole(widths: [InterestScreens.smallest.width], "\(scene) account in the smallest window", page, height: InterestScreens.smallest.height)
		}
	}

	/// However much waits, the table keeps some rows and the rest scrolls.
	@Test(arguments: StubInterest.Scene.allCases)
	func theTableKeepsItsRows(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			for (size, least) in [(InterestScreens.smallest, 2.0), (InterestScreens.usual, 4.0)] {
				let rows = try await wholeRows(AccountRegisterScreen(workspace: workspace, accountID: InterestScreens.account(scene)), size: size)
				#expect(rows >= least, "\(scene) at \(Int(size.width))×\(Int(size.height)) shows \(rows) rows")
			}
		}
	}

	@Test func reconcilingKeepsTheTablesRows() async throws {
		try await InterestScreens.on {
			for scene in [StubInterest.Scene.waiting, .mayBeThere, .reconciledPast, .unpaidWaiting, .unpaidReconciledPast] {
				let workspace = try await InterestScreens.workspace(scene), account = InterestScreens.account(scene)
				let page = AccountRegisterScreen(workspace: workspace, accountID: account, reconcile: ReconcileModel(workspace: workspace, accountID: account))
				let rows = try await wholeRows(page, size: InterestScreens.smallest)
				#expect(rows >= 2, "\(scene) shows \(rows) rows")
			}
		}
	}

	/// How many rows fit in the part of the table that is inside the window.
	private func wholeRows(_ page: some View, size: CGSize) async throws -> Double {
		let host = NSHostingView(rootView: page)
		host.sizingOptions = []
		let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFront(nil)
		defer { window.close() }
		var last = -1.0, settled = 0
		for _ in 0..<200 where settled < 20 {
			try await Task.sleep(for: .milliseconds(20))
			host.layoutSubtreeIfNeeded()
			let now = Self.wholeRows(in: host)
			settled = now == last && now >= 0 ? settled + 1 : 0
			last = now
		}
		try #require(settled >= 20, "the table settles")
		#expect(host.frame.size == size, "the page is held at \(size), not \(host.frame.size)")
		return last
	}

	static func wholeRows(in host: NSView) -> Double {
		guard let table = TakeoverWindow.views(in: host, of: NSTableView.self).first, let scroll = table.enclosingScrollView else { return -1 }
		let clip = scroll.contentView
		let shown = clip.convert(clip.bounds, to: host).intersection(host.bounds)
		guard !shown.isNull else { return 0 }
		return max(0, ((shown.height - clip.contentInsets.top) / (table.rowHeight + table.intercellSpacing.height)).rounded(.down))
	}

	@Test(arguments: [StubInterest.Scene.waiting, .several, .many, .mayBeThere, .balanceDue, .failing, .stillPaying, .payingAgain, .partlyPaid, .allPaid, .unpaidWaiting, .unpaidMayBeThere])
	func accounts(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			try await expectWhole(widths: InterestScreens.widths, "\(scene) Accounts", AccountsScreen(workspace: workspace, model: AccountsModel(workspace: workspace)))
			try await expectWhole(widths: [Size.sidebar], "\(scene) sidebar", SidebarView(model: workspace))
		}
	}

	@Test(arguments: [StubInterest.Scene.waiting, .mayBeThere, .reconciledPast, .unpaidWaiting, .unpaidReconciledPast])
	func reconciling(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let account = InterestScreens.account(scene), interest = await InterestScreens.page(workspace, account)
			let bar = ReconcileBar(model: ReconcileModel(workspace: workspace, accountID: account), format: MoneyFormat(), updateValue: nil, interest: interest) {}
			try await expectWhole(widths: InterestScreens.widths, "\(scene) reconciling", bar, height: 200)
		}
	}

	@Test func dialogsAndPopovers() async throws {
		try await InterestScreens.on {
			for dialog in try await InterestScreens.dialogs() { try await expectWhole(widths: [dialog.width], dialog.name, dialog.view, height: 1_400) }
		}
	}

	@Test func importing() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			try await expectWhole(widths: [560], "import", try await InterestScreens.importChoices(workspace), height: 900)
		}
	}

	@Test func theTaxPage() async throws {
		try await InterestScreens.on {
			for scene in [StubInterest.Scene.waiting, .several] {
				let workspace = try await InterestScreens.workspace(scene)
				try await expectWhole(widths: InterestScreens.widths, "\(scene) Tax", TaxScreen(workspace: workspace, model: TaxSummaryModel(workspace: workspace, thisYear: 2026)))
			}
		}
	}

	private func expectWhole(widths: [CGFloat], _ name: String, _ view: some View, height: CGFloat = 1_600) async throws {
		for width in widths {
			let problems = try await ClippedTextTests.problems("\(name), \(Int(width)) pt", view, width: width, height: height)
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}
}
