import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Accounts screen's balances are whole, and with Details open its Cleared and Uncleared
/// figures sit whole under their headings. Ten decimal places stand in for a large balance.
@MainActor
@Suite(.serialized)
struct AccountsColumnFitTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	private static let slots = ["Cleared", "Uncleared", "Balance"]

	@Test(arguments: [false, true])
	func everyFigureIsWholeAndUnderItsHeading(wide: Bool) async throws {
		let format = wide ? MoneyFormat(decimalPlaces: 10) : MoneyFormat()
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: format)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = AccountsModel(workspace: workspace)
		await model.load()
		let accounts = model.onBudget + model.offBudget
		try #require(!accounts.isEmpty)

		AppPreferences.store.set(true, forKey: DetailsKind.clearing.storageKey)
		defer { DetailsKind.forgetChoices() }

		let frames = Frames()
		let size = CGSize(width: 1000, height: 1400)
		let host = NSHostingView(rootView: AccountsScreen(workspace: workspace, model: model)
			.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
			.frame(width: size.width, height: size.height))
		let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		let ids = accounts.flatMap { account in Self.slots.map { "account.\(account.id).\($0)" } }
		for _ in 0..<100 where !ids.allSatisfy({ frames.byID[$0] != nil }) {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(100))

		for account in accounts {
			for (slot, amount, weight) in [("Cleared", account.cleared, Font.Weight.regular), ("Uncleared", account.uncleared, .regular), ("Balance", account.total, .semibold)] {
				let figure = try #require(frames.byID["account.\(account.id).\(slot)"], "\(account.name) laid out its \(slot)")
				let text = format.amount(amount)
				let natural = NSHostingView(rootView: Text(text).font(.figures(.body, weight: weight)).fixedSize()).fittingSize.width
				#expect(figure.width >= natural - 0.5, "\(account.name)'s \(slot) \(text) needs \(natural), got \(figure.width)")
				guard slot != "Balance" else { continue }
				let section = account.offBudget ? "Off budget" : "On budget"
				let heading = try #require(frames.byID["accounts.clearing.\(section).\(slot)"], "the \(slot) heading laid out")
				#expect(abs(figure.maxX - heading.maxX) <= 0.5, "\(account.name)'s \(slot) ends at \(figure.maxX), its heading at \(heading.maxX)")
			}
		}
	}
}
