import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Update value, the value history and Update all values against the real
/// core on fixtures/synthetic/all-features (docs/finance/valuations.md).
@MainActor
struct RealCoreValuationTests {
	static let brokerage = RealCoreAccountsTests.brokerage
	static let today = "2026-12-16"

	static func values(_ workspace: WorkspaceModel) -> AssetValuesModel {
		AssetValuesModel(workspace: workspace, accountID: brokerage, today: { today })
	}

	@Test func updateValueShowsThePiecesSavesOneStepAndUndoes() async throws {
		// VAL-8.3, VAL-12.4, VAL-3.9.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let values = Self.values(workspace)
			await values.load()
			#expect(values.canUpdate, "an off-budget asset account takes a value")
			#expect(!values.hasValues)

			let editor = values.editor()
			#expect(editor.title.hasPrefix("Update value: "))
			editor.date = try #require(CivilDate.date(Self.today))
			editor.amount.type("12345.67")
			await editor.refreshPreview()
			let preview = try #require(editor.preview)
			#expect(preview.value == 1_234_567)
			#expect(preview.change == preview.value - preview.balanceBefore, "VAL-3.1: A = V - B")
			#expect(await editor.save())

			await values.load()
			#expect(values.values.map(\.value) == [1_234_567])
			#expect(values.status?.latestDate == Self.today)
			let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: Self.brokerage))
			if preview.change != 0 {
				let update = try #require(rows.first { $0.valueUpdate }, "the derived row shows in the register")
				#expect(update.assetValueId == values.values.first?.id)
				#expect(PayeeText(update).text == "Value update")
			}

			await workspace.undo()
			await values.load()
			#expect(!values.hasValues, "one undo removes the value")
		}
	}

	@Test func aRefusedValueShowsTheCoresWordsBesideTheFields() async throws {
		// VAL-2.4, VAL-2.5.
		try await RealBudget.with { budget in
			let values = Self.values(budget.workspace)
			await values.load()
			let editor = values.editor()
			editor.date = try #require(CivilDate.date("2026-12-17"))
			editor.amount.type("100")
			#expect(await !editor.save())
			#expect(editor.problem == "A value can't be dated in the future.")

			editor.date = try #require(CivilDate.date(Self.today))
			editor.amount.type("-5")
			#expect(await !editor.save())
			#expect(editor.problem == "A value can't be below 0.")
			await values.load()
			#expect(!values.hasValues, "nothing was written")
		}
	}

	@Test func anOverdueAccountIsBadgedAndUpdatedFromOneSheet() async throws {
		// VAL-12.1, VAL-12.4.
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let values = Self.values(workspace)
			await values.load()
			await values.setCadence(.monthly)
			#expect(values.status?.cadence == .monthly)

			let editor = values.editor()
			editor.date = try #require(CivilDate.date(Self.today))
			editor.amount.type("5000")
			#expect(await editor.save())
			let old = try #require(await reload(values).first)
			let back = values.editor(old)
			back.date = try #require(CivilDate.date("2026-09-30"))
			#expect(await back.save(), "an edit moves the date")
			await values.load()
			#expect(values.status?.overdue == true)
			#expect(values.status?.badge == "Last updated Sep 30")

			let all = UpdateAllValuesModel(workspace: workspace, today: Self.today)
			await all.load()
			#expect(all.rows.map(\.status.accountId) == [Self.brokerage])
			let row = try #require(all.rows.first)
			#expect(all.lastLine(row)?.hasSuffix("on Sep 30, 2026") == true)
			row.field.type("5100")
			#expect(await all.save())
			await values.load()
			#expect(values.status?.overdue == false)
			#expect(values.values.map(\.date) == ["2026-09-30", Self.today])

			await values.setCadence(.off)
			#expect(values.status?.cadence == .off)
		}
	}

	@Test func aBlankOrSkippedRowIsNotSaved() async throws {
		// VAL-12.4: "A row left blank is not saved."
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let values = Self.values(workspace)
			await values.load()
			await values.setCadence(.monthly)
			let editor = values.editor()
			editor.date = try #require(CivilDate.date("2026-09-30"))
			editor.amount.type("5000")
			#expect(await editor.save())
			let all = UpdateAllValuesModel(workspace: workspace, today: Self.today)
			await all.load()
			let row = try #require(all.rows.first)
			row.field.type("7000")
			row.skipped = true
			#expect(await all.save())
			await values.load()
			#expect(values.values.count == 1)
		}
	}

	@Test func aStatementFillsTheFieldsAndSavesAsAStatementValue() async throws {
		// VAL-10.1, VAL-10.3.
		try await RealBudget.with { budget in
			let values = Self.values(budget.workspace)
			await values.load()
			let editor = values.editor()
			let ofx = "OFXHEADER:100\nDATA:OFXSGML\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS><DTASOF>20261130<CURDEF>USD<INVACCTFROM><BROKERID>b<ACCTID>1</INVACCTFROM><INVPOSLIST><POSMF><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>LONG<UNITS>1<UNITPRICE>4000<MKTVAL>4000.00</INVPOS></POSMF></INVPOSLIST><INVBAL><AVAILCASH>25.50</INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>"
			await editor.useStatement(Data(ofx.utf8))
			#expect(editor.problem == nil)
			#expect(editor.dateText == "2026-11-30")
			#expect(await editor.amount.peek() == 402_550)
			#expect(await editor.save())
			await values.load()
			#expect(values.values.map(\.source) == [.statement])
			#expect(values.values.map(\.value) == [402_550])
		}
	}

	private func reload(_ values: AssetValuesModel) async -> [AssetValue] {
		await values.load()
		return values.values
	}
}

struct ValuationWordsTests {
	@Test func aChangeInValueCarriesItsSign() {
		let format = MoneyFormat()
		#expect(format.signedCurrency(30_000).hasPrefix("+"))
		#expect(!format.signedCurrency(0).hasPrefix("+"))
		#expect(format.signedCurrency(-10_000) == format.currency(-10_000))
	}

	@Test func wrappedWritesThePastUpdateCountInBothNumbers() {
		// VAL-13.1.
		#expect(WrappedWords.pastUpdate(0) == nil)
		#expect(WrappedWords.pastUpdate(1) == "1 asset value was past its update date at year end.")
		#expect(WrappedWords.pastUpdate(3) == "3 asset values were past their update date at year end.")
	}

	@Test func theForecastsNonCashLineGivesWayToTheValuedAccountsNote() {
		// VAL-7.2: never both.
		let fc3 = "Revaluations, adjustments and starting balances are taken as zero."
		#expect(ForecastWords.method(.residuals).contains(fc3))
		#expect(!ForecastWords.method(.residuals, valuedAccounts: true).contains(fc3))
	}

	@Test func noBannedWordIsInTheValueCopy() {
		// VAL-12.4.
		let copy = [ValueSource.manual, .statement, .import].map(\.title) + ValueCadence.choices.map(\.title)
			+ ["Update value", "Update values", "Value history", "Update every", "Last updated"]
		for word in ["stale", "outdated", "don't forget", "reminder", "gain", "loss", "return", "unrealized"] {
			#expect(!copy.contains { $0.localizedCaseInsensitiveContains(word) }, "\(word)")
		}
	}
}
