import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The Tax dialog and the envelope menu at their edges, against the real core
/// on fixtures/synthetic/all-features (TAX-3.6, TAX-9, TAX-10).
@MainActor
struct RealCoreTaxSetupEdgeTests {
	@Test func tryAgainAfterTheDialogCouldntReadTheBudgetShowsTheBuckets() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			let document = try budget.document
			await budget.workspace.closeBudget()

			let model = TaxSetupModel(workspace: budget.workspace)
			await model.load()
			#expect(model.failure != nil)
			#expect(!model.isLoaded)

			await budget.workspace.reopen(document: document)
			try #require(budget.workspace.phase == .open)
			await model.load()
			#expect(model.failure == nil, "Try Again clears the problem")
			#expect(model.isLoaded)
			#expect(try envelope(AllFeatures.household, in: model).saved == .charitable)
		}
	}

	@Test func saveAgainAfterTheFirstSaveFinishedAddsNoSecondStep() async throws {
		try await RealBudget.with { budget in
			try await storeUnknownBucket(budget, on: AllFeatures.groceries)
			let model = await loaded(budget)
			model.setBucket(.charitable, for: try envelope(AllFeatures.household, in: model))
			model.setBucket(nil, for: try envelope(AllFeatures.groceries, in: model))
			#expect(await model.save())
			#expect(await model.save(), "the second click finds nothing left to change")
			#expect(budget.workspace.undoMenuTitle == "Undo Change Tax Buckets")

			await budget.workspace.undo()
			let undone = await loaded(budget)
			#expect(try envelope(AllFeatures.household, in: undone).saved == nil, "one undo takes back the only step")
			#expect(try envelope(AllFeatures.groceries, in: undone).unknownBucket)
		}
	}

	@Test func theDialogWithOnlyNoOpPicksWritesNothingAndTakesNoUndoStep() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			let title = budget.workspace.undoMenuTitle
			let changes = budget.workspace.changeCount

			let model = await loaded(budget)
			model.setBucket(.charitable, for: try envelope(AllFeatures.household, in: model))
			model.setBucket(nil, for: try envelope(AllFeatures.groceries, in: model))
			for tag in model.tags { model.setMeaning(tag.saved, for: tag) }
			#expect(!model.hasChanges, "the checked bucket again and None on no bucket are no change")
			#expect(await model.save())
			#expect(budget.workspace.undoMenuTitle == title)
			#expect(budget.workspace.changeCount == changes, "nothing is written")

			await budget.workspace.undo()
			await screen.load()
			#expect(screen.taxBuckets[AllFeatures.household] == nil, "the undo step is still the menu's")
		}
	}

	@Test func theMenusNoneClearsAnUnknownBucketAndUndoBringsItBackWithoutCountingIt() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			await screen.setTaxBucket(AllFeatures.groceries, .medical)
			let known = try await summary(budget).buckets
			try #require(!known.isEmpty, "Groceries has 2026 rows that count as Medical")

			try await storeUnknownBucket(budget, on: AllFeatures.household)
			await screen.load()
			#expect(screen.unknownTaxBuckets == [AllFeatures.household])
			#expect(try await summary(budget).buckets == known, "TAX-3.6: Household's rows reach no known bucket")

			await screen.setTaxBucket(AllFeatures.household, nil)
			#expect(screen.unknownTaxBuckets.isEmpty)
			#expect(try await summary(budget).buckets == known)

			await budget.workspace.undo()
			await screen.load()
			#expect(screen.unknownTaxBuckets == [AllFeatures.household], "undo puts the unknown id back")
			#expect(screen.taxBuckets[AllFeatures.household] == nil, "and still checks nothing")
			#expect(try await summary(budget).buckets == known)
			let dialog = await loaded(budget)
			#expect(dialog.showsUnknownBucket(try envelope(AllFeatures.household, in: dialog)))
		}
	}

	@Test func theDialogsNoneClearsAnUnknownBucketAndUndoBringsItBack() async throws {
		try await RealBudget.with { budget in
			try await storeUnknownBucket(budget, on: AllFeatures.household)
			let model = await loaded(budget)
			model.setBucket(nil, for: try envelope(AllFeatures.household, in: model))
			#expect(await model.save())

			let cleared = await loaded(budget)
			#expect(!cleared.groups.flatMap(\.envelopes).contains { $0.id == AllFeatures.household && $0.unknownBucket })

			await budget.workspace.undo()
			let undone = await loaded(budget)
			let household = try envelope(AllFeatures.household, in: undone)
			#expect(undone.showsUnknownBucket(household))
			#expect(undone.bucket(for: household) == nil)
			#expect(!undone.hasChanges)
		}
	}

	@Test func aRefusedTagKeepsTheWholeBatchOutAndTheNextSaveClearsTheProblem() async throws {
		try await RealBudget.with { budget in
			try await budget.reimport(editedWith: "INSERT INTO tags (id, tag, color, description) VALUES ('tag-spaced', 'rx refill', NULL, NULL);")
			let model = await loaded(budget)
			let spaced = try #require(model.tags.first { $0.name == "rx refill" })
			model.setBucket(.charitable, for: try envelope(AllFeatures.household, in: model))
			model.setMeaning(.bucket(.medical), for: spaced)
			let steps = budget.workspace.stepCount
			#expect(await model.save() == false)
			#expect(model.problem == "We can't map #rx refill. A tag is one word with no spaces or # inside it.")
			#expect(budget.workspace.stepCount == steps)
			#expect(try envelope(AllFeatures.household, in: await loaded(budget)).saved == nil, "the valid envelope pick isn't written either")

			model.setMeaning(.notMapped, for: spaced)
			#expect(await model.save())
			#expect(model.problem == nil)
			#expect(try envelope(AllFeatures.household, in: await loaded(budget)).saved == .charitable)
		}
	}

	@Test func anArchivedEnvelopeInAHiddenGroupIsFlaggedArchived() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			await screen.setTaxBucket(AllFeatures.groceries, .medical)
			let group = try #require(screen.sheets.first?.groups.first { $0.envelopes.contains { $0.id == AllFeatures.household } })
			#expect(await screen.archive(AllFeatures.household))
			await screen.setGroupHidden(group.id, true)
			await screen.setHidden(AllFeatures.groceries, true)

			let model = await loaded(budget)
			let household = try envelope(AllFeatures.household, in: model)
			#expect(household.hidden && household.archived, "both apply")
			let groceries = try envelope(AllFeatures.groceries, in: model)
			#expect(groceries.hidden && !groceries.archived, "hidden only")
		}
	}

	private func summary(_ budget: RealBudget) async throws -> TaxSummary {
		try #require(await budget.workspace.report { try await $0.taxSummary(year: 2026) })
	}

	private func loaded(_ budget: RealBudget) async -> TaxSetupModel {
		let model = TaxSetupModel(workspace: budget.workspace)
		await model.load()
		return model
	}

	private func envelope(_ id: String, in model: TaxSetupModel) throws -> TaxSetupModel.Envelope {
		try #require(model.groups.flatMap(\.envelopes).first { $0.id == id }, "\(id) is listed")
	}

	private func storeUnknownBucket(_ budget: RealBudget, on category: String) async throws {
		let directory = try budget.directory
		let document = try budget.document
		await budget.workspace.closeBudget()
		try ActualDatabase.executeNative(directory, """
		INSERT INTO category_meta (category_id, tax_bucket) VALUES ('\(category)', 'schedule_c')
		ON CONFLICT (category_id) DO UPDATE SET tax_bucket = 'schedule_c';
		""")
		await budget.workspace.reopen(document: document)
		try #require(budget.workspace.phase == .open)
	}
}
