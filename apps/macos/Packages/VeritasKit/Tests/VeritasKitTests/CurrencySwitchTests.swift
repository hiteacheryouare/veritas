import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// D83 and CLS-12 through the real core: a budget cell opens and shows at the
/// open budget's places and is stored in hundredths, even right after switching
/// from a budget with other places. fixtures/synthetic/all-features is a 2-place budget; the yen
/// one is a new JPY budget made in the same scratch folder.
@MainActor
struct CurrencySwitchTests {
	static let yen = NewBudget(name: "Yen", currencyCode: "JPY", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false)

	@Test func switchingToAZeroPlaceBudgetTypesWholeYenStoredInHundredthsAndBackTypesCents() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let dollars = try budget.directory
			#expect(workspace.format.decimalPlaces == 2)
			// The Budget screen keeps its model in @State, so one made before
			// the switch must not keep the old budget's places.
			let screen = BudgetScreenModel(workspace: workspace)
			let goals = GoalsScreenModel(workspace: workspace)

			let placesWhenShown = Self.placesWhenOpen(workspace, named: Self.yen.name)
			await workspace.createBudget(Self.yen)
			#expect(await placesWhenShown.value == 0, "the places are set before any screen can show the budget")

			await screen.load()
			let envelope = try #require(screen.spendingEnvelopes.first)
			screen.beginEditing(envelope.id)
			screen.editing?.type("5000")
			await screen.commitEditing()
			let budgeted = try #require(screen.sheet).row(envelope.id).budgeted
			#expect(budgeted == 500_000, "5000 typed in a yen budget cell is ¥5,000, stored as 500000")
			#expect(try await budget.monthFromDisk(screen.month).row(envelope.id).budgeted == 500_000)
			#expect(workspace.format.currency(budgeted) == "¥5,000")
			#expect(screen.sheet?.oldScaleNotice == nil, "a budget Veritas creates is stamped one-scale")
			await goals.load()
			#expect(goals.oldScaleNotice == nil)

			screen.beginEditing(envelope.id)
			#expect(screen.editing?.text == "5,000", "the field opens on the row's own figure")
			screen.cancelEditing()

			await workspace.reopen(directory: dollars)
			#expect(workspace.format.decimalPlaces == 2)
			await goals.load()
			#expect(goals.oldScaleNotice == nil)
			let back = BudgetScreenModel(workspace: workspace, month: AllFeatures.october)
			await back.load()
			#expect(back.sheet?.oldScaleNotice == nil)
			back.beginEditing(AllFeatures.groceries)
			back.editing?.type("50")
			await back.commitEditing()
			#expect(try #require(back.sheet).row(AllFeatures.groceries).budgeted == 5_000, "50 typed in a 2-place budget is $50.00")
			#expect(try await budget.monthFromDisk(AllFeatures.october).row(AllFeatures.groceries).budgeted == 5_000)
		}
	}

	@Test func aGoalTargetTypedAfterTheSwitchIsReadInTheNewCurrency() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let goals = GoalsScreenModel(workspace: workspace)
			await workspace.createBudget(Self.yen)
			let target = AmountFieldModel(amount: 0, style: goals.numberStyle, reader: goals.reader)
			target.type("150000")
			let amount = try #require(await target.commit())
			#expect(amount == 15_000_000)
			#expect(await goals.create(name: "Bike", target: amount, date: nil, icon: nil, color: nil))
			#expect(goals.goals.first { $0.name == "Bike" }?.target == 15_000_000)
		}
	}

	/// The places the workspace reports at the first moment it says the
	/// named budget is open, which is when the window first draws its screens.
	static func placesWhenOpen(_ workspace: WorkspaceModel, named name: String) -> Task<UInt8, Never> {
		Task { @MainActor in
			while !(workspace.phase == .open && workspace.overview?.name == name) {
				await Task.yield()
			}
			return workspace.format.decimalPlaces
		}
	}
}
