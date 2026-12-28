import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A balance in the sidebar is never cut short or clipped, and the name keeps
/// what room is left (the ui-designer's hand check at the minimum window, where
/// Brokerage read "31,800...."). The sidebar is its own column whether the page
/// spans under it (macOS 27.3) or sits beside it (27.0.1), so its widths bound both.
@MainActor
@Suite(.serialized)
struct SidebarBalanceFitTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	private static let longNames = [
		SidebarAccount(id: "large", name: "Joint brokerage account at the credit union downtown", balance: 113_180_000),
		SidebarAccount(id: "negative", name: "Visa Signature rewards card for the whole household", balance: -113_180_000),
		SidebarAccount(id: "closed", name: "Old retirement rollover account from a previous job", balance: 113_180_000, isInactive: true)
	]
	private static let extreme = SidebarAccount(id: "extreme", name: "Mortgage on the house by the lake", balance: -99_999_999_999)

	@Test func aLongNameGivesWayToTheWholeBalanceAtTheNarrowestSidebar() async throws {
		let format = MoneyFormat()
		let frames = Frames()
		let current = "negative"
		let accounts = Self.longNames + [Self.extreme]
		let list = List {
			ForEach(accounts) { account in
				SidebarAccountRow(account: account, format: format, shown: .monogram(initials: "AB"), isCurrent: account.id == current)
			}
		}
		.listStyle(.sidebar)
		let width = WorkspaceView.sidebarMinimumWidth
		let window = try await host(list, width: width, frames: frames) { accounts.allSatisfy { frames.byID["sidebar.balance.\($0.id)"] != nil } }
		defer { window.close() }

		for account in accounts {
			let weight: Font.Weight = account.id == current ? .medium : .regular
			try expectWholeBalance(account, format: format, weight: weight, frames: frames, width: width)
			guard account.id != Self.extreme.id else { continue }
			let name = try #require(frames.byID["sidebar.name.\(account.id)"], "\(account.id) shows its name")
			#expect(name.width >= SidebarAccountRow.nameMinimum - 0.5, "\(account.id)'s name keeps a few letters: \(name.width)")
			#expect(name.width < Self.naturalWidth(account.name, weight: weight), "\(account.id)'s long name truncates")
		}
	}

	@Test func theStubSidebarShowsEveryBalanceWholeAndEveryNameItsRoom() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let accounts = (workspace.overview?.accountGroups ?? []).flatMap(\.accounts)
		try #require(accounts.contains { $0.name == "Brokerage" }, "the stub budget has the account the hand check found cut off")

		for width in [WorkspaceView.sidebarMinimumWidth, Size.sidebar] {
			let frames = Frames()
			let window = try await host(SidebarView(model: workspace), width: width, frames: frames) {
				accounts.allSatisfy { frames.byID["sidebar.balance.\($0.id)"] != nil }
			}
			defer { window.close() }

			for account in accounts {
				try expectWholeBalance(account, format: workspace.format, weight: .regular, frames: frames, width: width)
				let name = try #require(frames.byID["sidebar.name.\(account.id)"], "\(account.name) shows its name at \(Int(width))")
				let natural = Self.naturalWidth(account.name, weight: .regular)
				if width >= Size.sidebar {
					#expect(name.width >= natural - 0.5, "at \(Int(width)) \(account.name) shows whole: needs \(natural), got \(name.width)")
				} else {
					#expect(name.width >= min(natural, SidebarAccountRow.nameMinimum) - 0.5, "at \(Int(width)) \(account.name) keeps a few letters: \(name.width)")
				}
			}
		}
	}

	/// The hand check's own setup: the whole window at its minimum size with the
	/// sidebar open, where the split view's insets leave the row less room than
	/// the column's width suggests.
	@Test func inTheMinimumWindowEveryStubNameAndBalanceShowsWhole() async throws {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let accounts = (workspace.overview?.accountGroups ?? []).flatMap(\.accounts)
		let suite = TestDefaults.suite("veritas-sidebar-fit")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let frames = Frames()
		let minimum = WorkspaceWindow.minimumSize
		let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: minimum), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
			.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
			.frame(minWidth: minimum.width, minHeight: minimum.height))
		window.setContentSize(minimum)
		window.orderFront(nil)
		for _ in 0..<150 where !accounts.allSatisfy({ frames.byID["sidebar.name.\($0.id)"] != nil }) {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
		}
		try await Task.sleep(for: .milliseconds(200))
		window.layoutIfNeeded()

		for account in accounts {
			let amount = workspace.format.amount(account.balance)
			let balance = try #require(frames.byID["sidebar.balance.\(account.id)"], "\(account.name) laid out its balance")
			let row = try #require(frames.byID["sidebar.row.\(account.id)"])
			let name = try #require(frames.byID["sidebar.name.\(account.id)"], "\(account.name) shows its name")
			#expect(balance.width >= Self.naturalWidth(amount, font: .figures(.body), weight: .regular) - 0.5, "\(amount) shows whole")
			#expect(balance.maxX <= row.maxX + 0.5, "\(amount) stays inside its row")
			let natural = Self.naturalWidth(account.name, weight: .regular)
			#expect(name.width >= natural - 0.5, "\(account.name) shows whole in the minimum window: needs \(natural), got \(name.width)")
		}
	}

	/// The hand check between 220 and 230 points: each row dropped its tile on its own
	/// balance's width, so two names started 52 points apart. Every row keeps room for
	/// the widest balance, so the rows decide together and their names line up.
	@Test func everyRowMakesTheSameChoiceAtEveryWidth() async throws {
		let format = MoneyFormat()
		let accounts = [
			SidebarAccount(id: "checking", name: "Checking", balance: 1_234_56),
			SidebarAccount(id: "brokerage", name: "Brokerage", balance: 11_318_000),
			SidebarAccount(id: "visa", name: "Visa", balance: -1_200)
		]
		for width in stride(from: WorkspaceView.sidebarMinimumWidth, through: 260, by: 2) {
			let frames = Frames()
			let list = List {
				ForEach(accounts) { account in
					SidebarAccountRow(account: account, format: format, shown: .monogram(initials: "AB"), isCurrent: false)
				}
			}
			.listStyle(.sidebar)
			.sharesSidebarBalanceColumn(accounts.map { format.amount($0.balance) })
			let window = try await host(list, width: width, frames: frames) { accounts.allSatisfy { frames.byID["sidebar.balance.\($0.id)"] != nil } }
			defer { window.close() }
			try await Task.sleep(for: .milliseconds(100))
			window.contentView?.layoutSubtreeIfNeeded()

			let names = accounts.compactMap { frames.byID["sidebar.name.\($0.id)"] }
			#expect(names.isEmpty || names.count == accounts.count, "at \(Int(width)) every row shows its name or none does")
			let starts = Set(names.map { ($0.minX * 2).rounded() / 2 })
			#expect(starts.count <= 1, "at \(Int(width)) the names start together: \(names.map(\.minX))")
			let ends = Set(accounts.compactMap { frames.byID["sidebar.balance.\($0.id)"] }.map { ($0.maxX * 2).rounded() / 2 })
			#expect(ends.count == 1, "at \(Int(width)) the balances end together")
			for account in accounts {
				try expectWholeBalance(account, format: format, weight: .regular, frames: frames, width: width)
			}
		}
	}

	private func expectWholeBalance(_ account: SidebarAccount, format: MoneyFormat, weight: Font.Weight, frames: Frames, width: CGFloat) throws {
		let amount = format.amount(account.balance)
		let natural = Self.naturalWidth(amount, font: .figures(.body), weight: weight)
		let balance = try #require(frames.byID["sidebar.balance.\(account.id)"], "\(account.id) laid out its balance")
		let row = try #require(frames.byID["sidebar.row.\(account.id)"], "\(account.id) laid out its row")
		#expect(balance.width >= natural - 0.5, "at \(Int(width)) \(amount) needs \(natural) and got \(balance.width)")
		#expect(balance.maxX <= row.maxX + 0.5 && balance.maxX <= width, "at \(Int(width)) \(amount) ends at \(balance.maxX), past its row at \(row.maxX)")
	}

	private func host(_ view: some View, width: CGFloat, frames: Frames, until ready: () -> Bool) async throws -> NSWindow {
		let host = NSHostingView(rootView: view
			.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
			.frame(width: width, height: 900))
		let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<100 where !ready() {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(100))
		try #require(ready(), "every balance reported its frame")
		return window
	}

	private static func naturalWidth(_ text: String, font: Font = .body, weight: Font.Weight) -> CGFloat {
		NSHostingView(rootView: Text(text).font(font).fontWeight(weight).fixedSize()).fittingSize.width
	}
}
