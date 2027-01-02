import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Every interest screen on the stub budget, light and dark, into target/screenshots/interest.
@MainActor
@Suite(.serialized, .processGlobals)
struct InterestScreenshotTests {
	static var detaches = false
	static let shown = NSHashTable<NSObject>.weakObjects()
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/interest")
		.standardizedFileURL

	private static let pages = [(InterestScreens.usual, ""), (InterestScreens.smallest, "-smallest")]

	@Test(arguments: StubInterest.Scene.allCases)
	func anAccountsPage(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let account = InterestScreens.account(scene)
			for (size, suffix) in Self.pages {
				try await render(AccountRegisterScreen(workspace: workspace, accountID: account), named: "account-\(scene.rawValue)\(suffix)", size: size, settle: 0.8)
			}
		}
	}

	/// As it opens for someone experienced.
	@Test(arguments: [StubInterest.Scene.waiting, .many])
	func openDetails(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			for (size, suffix) in Self.pages {
				let page = AccountRegisterScreen(workspace: workspace, accountID: "savings").environment(\.experienceLevel, .experienced)
				try await render(page, named: "account-\(scene.rawValue)-details\(suffix)", size: size, settle: 0.8)
			}
		}
	}

	/// Every month, after Show Them, from the top and at the end of what scrolls.
	@Test func everyMonthShown() async throws {
		try await InterestScreens.on {
			for (size, suffix) in Self.pages {
				let workspace = try await InterestScreens.workspace(.many)
				let window = TakeoverWindow(size: size) {
					AccountRegisterScreen(workspace: workspace, accountID: "savings").tint(Color.accentFill).background(.surfaceWindow)
				}
				defer { window.close() }
				try await ConfirmButtonPressTests.press("interest.hidden.show", in: window)
				window.window.makeFirstResponder(nil)
				#expect(await window.until { ConfirmButtonPressTests.element("interest.hidden", in: window.host) == nil })
				try await draw(window.host, named: "account-many-shown\(suffix)")
				let scroll = try #require(AccountPageTests.middle(of: window.host))
				scroll.contentView.scroll(to: CGPoint(x: 0, y: (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height))
				scroll.reflectScrolledClipView(scroll.contentView)
				try await draw(window.host, named: "account-many-shown-end\(suffix)")
			}
		}
	}

	@Test(arguments: [StubInterest.Scene.waiting, .several, .many, .mayBeThere, .balanceDue, .failing, .stillPaying, .payingAgain, .partlyPaid, .allPaid, .unpaidWaiting, .unpaidMayBeThere])
	func accounts(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let model = AccountsModel(workspace: workspace)
			await model.load()
			for (size, suffix) in Self.pages {
				try await render(AccountsScreen(workspace: workspace, model: model), named: "accounts-\(scene.rawValue)\(suffix)", size: size, settle: 0.8)
			}
			workspace.go(to: .screen(.accounts))
			try await render(SidebarView(model: workspace), named: "sidebar-\(scene.rawValue)", size: CGSize(width: Size.sidebar, height: 760), settle: 0.6)
		}
	}

	@Test(arguments: [StubInterest.Scene.waiting, .mayBeThere, .reconciledPast, .unpaidWaiting, .unpaidReconciledPast])
	func reconciling(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let account = InterestScreens.account(scene), interest = await InterestScreens.page(workspace, account)
			for width in [1_028.0, 674] {
				let bar = ReconcileBar(model: ReconcileModel(workspace: workspace, accountID: account), format: MoneyFormat(), updateValue: nil, interest: interest) {}
				try await render(bar.frame(width: width), named: "reconcile-\(scene.rawValue)-\(Int(width))")
			}
			let page = AccountRegisterScreen(workspace: workspace, accountID: account, reconcile: ReconcileModel(workspace: workspace, accountID: account))
			try await render(page, named: "reconcile-\(scene.rawValue)-page-smallest", size: InterestScreens.smallest, settle: 0.8)
		}
	}

	@Test func dialogsAndPopovers() async throws {
		try await InterestScreens.on {
			for dialog in try await InterestScreens.dialogs() {
				try await render(dialog.view.frame(width: dialog.width).fixedSize(horizontal: false, vertical: true), named: dialog.name, settle: 0.6)
			}
		}
	}

	/// Each dialog as the smallest window shows it, where the tall ones scroll.
	@Test func dialogsInTheSmallestWindow() async throws {
		try await InterestScreens.on {
			for dialog in try await InterestScreens.takeovers() {
				let shown = TakeoverHost(center: TakeoverCenter()) { PresentedOnce(size: dialog.size) { dialog.view } }
				try await render(shown, named: "\(dialog.name)-smallest", size: WorkspaceWindow.minimumSize, settle: 0.8)
			}
		}
	}

	/// What someone sees after they open More Options or scroll, from the smallest window up.
	@Test func dialogsOpenedFurther() async throws {
		try await InterestScreens.on {
			let dialogs = try await InterestScreens.takeovers()
			let usual = CGSize(width: 720, height: 900), smallest = WorkspaceWindow.minimumSize
			for (shown, name, opensMore, sizes) in [
				("loan-details-paying", "loan-details-unpaid", true, [(usual, ""), (smallest, "-smallest")]),
				("loan-details-refused", "loan-details-refused-open", true, [(smallest, "-smallest")]),
				("interest-changes-many", "interest-changes-many-end", false, [(smallest, "-smallest")])
			] {
				let dialog = try #require(dialogs.first { $0.name == shown })
				for (size, suffix) in sizes {
					let window = TakeoverWindow(size: size) { PresentedOnce(size: dialog.size) { dialog.view }.tint(Color.accentFill).background(.surfaceWindow) }
					defer { window.close() }
					try #require(await window.until { !window.center.entries.isEmpty })
					if opensMore {
						try await ConfirmButtonPressTests.press("loan.more", in: window)
						_ = try await ConfirmButtonPressTests.find("loan.lender", in: window)
					}
					window.window.makeFirstResponder(nil)
					await window.settle(0.8)
					let scroll = try #require(window.scrollViews().max { $0.frame.height < $1.frame.height })
					scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)))
					scroll.reflectScrolledClipView(scroll.contentView)
					try await draw(window.host, named: "\(name)\(suffix)")
				}
			}
		}
	}

	@Test func keepingPaymentsWhole() async throws {
		try await InterestScreens.on {
			for (name, model) in try await InterestScreens.keepingWhole() {
				let page = TakeoverHost(center: TakeoverCenter()) {
					AccountNeedsYou(model: model, open: { _ in }).padding(Spacing.s5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
				}
				try await render(page, named: "keep-whole-\(name)", size: WorkspaceWindow.minimumSize, settle: 0.8)
			}
		}
	}

	@Test func importing() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			try await render(InterestScreens.importChoices(workspace).padding(Spacing.s4).frame(width: 640), named: "import-choices")
		}
	}

	@Test func tax() async throws {
		try await InterestScreens.on {
			for scene in [StubInterest.Scene.waiting, .several] {
				let workspace = try await InterestScreens.workspace(scene)
				let model = TaxSummaryModel(workspace: workspace, thisYear: 2026)
				await model.load()
				let screen = TaxScreen(workspace: workspace, model: model).environment(\.experienceLevel, .experienced)
				try await render(screen, named: "tax-\(scene.rawValue)", size: CGSize(width: 900, height: 900))
			}
		}
	}

	private static let appearances = [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")]

	/// The picture once two in a row are the same, or the last one when something keeps moving.
	private func settled(_ host: NSView) async throws -> NSBitmapImageRep {
		var last: Data?
		for turn in 0..<25 {
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let now = bitmap.tiffRepresentation
			if now == last || turn == 24 { return bitmap }
			last = now
			try await Task.sleep(for: .milliseconds(200))
		}
		preconditionFailure("the last turn returns")
	}

	private func write(_ bitmap: NSBitmapImageRep, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		let png = try #require(bitmap.representation(using: .png, properties: [:]))
		try png.write(to: Self.output.appending(path: "\(name).png"))
	}

	/// It waits without holding the main thread, so what a page loads by itself is in the picture.
	/// The first layout is this test's own, so those loads start with its day.
	private func render(_ view: some View, named name: String, size: CGSize? = nil, settle: TimeInterval = 0.4) async throws {
		let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
		if size != nil { host.sizingOptions = [] }
		host.frame.size = size ?? host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		Self.shown.add(window)
		Self.shown.add(host)
		host.layoutSubtreeIfNeeded()
		window.orderFront(nil)
		// A window that opens on a text field puts the keys in it. The app's is already up.
		window.makeFirstResponder(nil)
		defer {
			if Self.detaches { window.contentView = nil }
			window.close()
		}
		let end = ContinuousClock.now + .milliseconds(Int(settle * 1_000))
		while ContinuousClock.now < end {
			try await Task.sleep(for: .milliseconds(20))
			host.layoutSubtreeIfNeeded()
		}
		if size == nil { host.frame.size = host.fittingSize }
		try await draw(host, named: name)
	}

	/// The same window, light and then dark.
	private func draw(_ host: NSView, named name: String) async throws {
		var drawn: [Data?] = []
		for (appearance, suffix) in Self.appearances {
			host.window?.appearance = NSAppearance(named: appearance)
			let picture = try await settled(host)
			drawn.append(picture.tiffRepresentation)
			try write(picture, named: "\(name)-\(suffix)")
		}
		#expect(drawn.first != drawn.last, "\(name) is drawn in the dark too")
	}
}
