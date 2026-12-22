import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A balance in the sidebar is never cut short. At the sidebar's narrowest a
/// long account name gives way, and the whole amount shows (the ui-designer's
/// hand check at the minimum window, where Brokerage read "31,800....").
/// The sidebar is its own column whether the page spans under it (macOS 27.3)
/// or sits beside it (27.0.1), so its minimum width bounds both.
@MainActor
@Suite(.serialized)
struct SidebarBalanceFitTests {
	@MainActor final class Widths {
		var byID: [String: CGFloat] = [:]
	}

	private static let accounts = [
		SidebarAccount(id: "large", name: "Joint brokerage account at the credit union downtown", balance: 113_180_000),
		SidebarAccount(id: "negative", name: "Visa Signature rewards card for the whole household", balance: -113_180_000),
		SidebarAccount(id: "closed", name: "Old retirement rollover account from a previous job", balance: 113_180_000, isInactive: true)
	]

	@Test func aLongNameGivesWayToTheWholeBalanceAtTheNarrowestSidebar() async throws {
		let format = MoneyFormat()
		let widths = Widths()
		let current = "negative"
		let list = List {
			ForEach(Self.accounts) { account in
				SidebarAccountRow(account: account, format: format, shown: .monogram(initials: "AB"), isCurrent: account.id == current)
			}
		}
		.listStyle(.sidebar)
		.environment(\.widthReported) { id, width in widths.byID[id] = width }
		let window = try await host(list, until: { Self.accounts.allSatisfy { widths.byID["sidebar.balance.\($0.id)"] != nil } })
		defer { window.close() }

		for account in Self.accounts {
			let amount = format.amount(account.balance)
			let natural = Self.naturalWidth(of: amount, weight: account.id == current ? .medium : .regular)
			let laidOut = try #require(widths.byID["sidebar.balance.\(account.id)"], "\(account.id) laid out its balance")
			#expect(laidOut >= natural - 0.5, "\(account.id): \(amount) needs \(natural) and got \(laidOut)")
		}
	}

	@Test func everyStubBalanceShowsWholeInTheRealSidebarAtItsNarrowest() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let accounts = (workspace.overview?.accountGroups ?? []).flatMap(\.accounts)
		try #require(accounts.contains { $0.name == "Brokerage" }, "the stub budget has the account the hand check found cut off")
		let widths = Widths()
		let sidebar = SidebarView(model: workspace)
			.environment(\.widthReported) { id, width in widths.byID[id] = width }
		let window = try await host(sidebar, until: { accounts.allSatisfy { widths.byID["sidebar.balance.\($0.id)"] != nil } })
		defer { window.close() }

		for account in accounts {
			let amount = workspace.format.amount(account.balance)
			let natural = Self.naturalWidth(of: amount, weight: .regular)
			let laidOut = try #require(widths.byID["sidebar.balance.\(account.id)"], "\(account.name) laid out its balance")
			#expect(laidOut >= natural - 0.5, "\(account.name): \(amount) needs \(natural) and got \(laidOut)")
		}
	}

	private func host(_ view: some View, until ready: () -> Bool) async throws -> NSWindow {
		let width = WorkspaceView.sidebarMinimumWidth
		let host = NSHostingView(rootView: view.frame(width: width, height: 900))
		let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<100 where !ready() {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		try #require(ready(), "every balance reported its width")
		return window
	}

	private static func naturalWidth(of amount: String, weight: Font.Weight) -> CGFloat {
		NSHostingView(rootView: Text(amount).font(.figures(.body)).fontWeight(weight).fixedSize()).fittingSize.width
	}
}
