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
		}
	}

	@Test(arguments: [StubInterest.Scene.waiting, .several, .mayBeThere, .balanceDue, .failing, .stillPaying, .payingAgain])
	func accounts(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			try await expectWhole(widths: InterestScreens.widths, "\(scene) Accounts", AccountsScreen(workspace: workspace, model: AccountsModel(workspace: workspace)))
			try await expectWhole(widths: [Size.sidebar], "\(scene) sidebar", SidebarView(model: workspace))
		}
	}

	@Test(arguments: [StubInterest.Scene.waiting, .mayBeThere, .reconciledPast])
	func reconciling(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let interest = await InterestScreens.page(workspace, "savings")
			let bar = ReconcileBar(model: ReconcileModel(workspace: workspace, accountID: "savings"), format: MoneyFormat(), updateValue: nil, interest: interest) {}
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
