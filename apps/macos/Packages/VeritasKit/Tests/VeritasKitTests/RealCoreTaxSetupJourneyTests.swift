import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The envelope menu and the Tax dialog as a person uses them over a session,
/// against the real core on fixtures/synthetic/all-features (TAX-9, TAX-10).
@MainActor
struct RealCoreTaxSetupJourneyTests {
	@Test func aDialogThatCantReadTheBudgetSaysSoInsteadOfLoadingForever() async {
		let workspace = WorkspaceModel(library: CoreBudgetLibrary(workingCopies: URL.temporaryDirectory.appending(path: "veritas-tax-\(UUID().uuidString)", directoryHint: .isDirectory)), format: MoneyFormat())
		let model = TaxSetupModel(workspace: workspace)
		await model.load()
		#expect(model.loadFailed, "no budget is open, so there's nothing to read")
		#expect(!model.isLoaded)
	}

	@Test func aSecondSaveWhileTheFirstRunsWritesNothing() async throws {
		try await RealBudget.with { budget in
			let model = await loaded(budget)
			model.setBucket(.charitable, for: try envelope(AllFeatures.household, in: model))
			let steps = budget.workspace.stepCount
			async let first = model.save()
			async let second = model.save()
			let saved = await [first, second]
			#expect(saved.filter { $0 } == [true], "one save writes, the other is refused while it runs")
			#expect(budget.workspace.stepCount == steps + 1)
			#expect(!model.isSaving)
		}
	}

	@Test func aTagTheCoreCantReadIsNamedInTheProblem() async throws {
		try await RealBudget.with { budget in
			try await budget.reimport(editedWith: "INSERT INTO tags (id, tag, color, description) VALUES ('tag-spaced', 'rx refill', NULL, NULL);")
			let model = await loaded(budget)
			let spaced = try #require(model.tags.first { $0.name == "rx refill" }, "Actual's tags table lists it")
			model.setMeaning(.bucket(.medical), for: spaced)
			let steps = budget.workspace.stepCount
			#expect(await model.save() == false)
			#expect(model.problem == "We can't map #rx refill. A tag is one word with no spaces or # inside it.")
			#expect(budget.workspace.stepCount == steps, "nothing in the batch is written")
		}
	}

	@Test func anArchivedEnvelopeSaysArchivedAndAHiddenOneSaysHidden() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			await screen.setTaxBucket(AllFeatures.groceries, .medical)
			#expect(await screen.archive(AllFeatures.household))
			let model = await loaded(budget)
			let household = try envelope(AllFeatures.household, in: model)
			#expect(household.archived, "TAX-10: archived wins over hidden")
			#expect(household.hidden)
			#expect(try !envelope(AllFeatures.groceries, in: model).archived)
		}
	}

	@Test func theMenuShowsAnUnknownBucketAndCanReplaceIt() async throws {
		try await RealBudget.with { budget in
			try await storeUnknownBucket(budget, on: AllFeatures.household)
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			#expect(screen.unknownTaxBuckets == [AllFeatures.household])
			#expect(screen.taxBuckets[AllFeatures.household] == nil)
			let steps = budget.workspace.stepCount
			await screen.setTaxBucket(AllFeatures.household, nil)
			#expect(budget.workspace.stepCount == steps + 1, "None clears the unknown id")
			#expect(screen.unknownTaxBuckets.isEmpty)
		}
	}

	@Test func theDialogShowsAnUnknownBucketUntilAPickReplacesIt() async throws {
		try await RealBudget.with { budget in
			try await storeUnknownBucket(budget, on: AllFeatures.household)
			let model = await loaded(budget)
			let household = try envelope(AllFeatures.household, in: model)
			#expect(household.unknownBucket)
			#expect(model.showsUnknownBucket(household))
			#expect(!model.hasChanges, "an untouched unknown bucket is kept")
			model.setBucket(.medical, for: household)
			#expect(!model.showsUnknownBucket(household))
			#expect(model.categoryChanges == [TaxBucketChange(categoryId: AllFeatures.household, bucket: .medical)])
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

	@Test func rePickingTheCheckedBucketInTheEnvelopeMenuWritesNothing() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			let untouched = budget.workspace.undoMenuTitle
			let changes = budget.workspace.changeCount
			await screen.setTaxBucket(AllFeatures.household, nil)
			#expect(budget.workspace.undoMenuTitle == untouched, "None on an envelope with no bucket is no undo step")
			#expect(budget.workspace.changeCount == changes, "and no write")

			await screen.setTaxBucket(AllFeatures.household, .charitable)
			let once = budget.workspace.changeCount
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			#expect(budget.workspace.changeCount == once, "the checked bucket again is no write")
			await budget.workspace.undo()
			await screen.load()
			#expect(screen.taxBuckets[AllFeatures.household] == nil, "one undo takes back the only real change")
		}
	}

	@Test func theEnvelopeMenuChangeUndoesAndRedoesThroughTheSummary() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			await screen.setTaxBucket(AllFeatures.household, .medical)
			let medical = try await summary(budget)
			#expect(!medical.buckets.contains { $0.bucket == .charitable })
			let moved = try #require(medical.buckets.first { $0.bucket == .medical })

			await budget.workspace.undo()
			await screen.load()
			#expect(screen.taxBuckets[AllFeatures.household] == .charitable, "undo goes back one change, not to none")
			let charitable = try await summary(budget)
			#expect(charitable.buckets.first { $0.bucket == .charitable }?.total == moved.total, "the same rows, in the bucket before")
			#expect(!charitable.buckets.contains { $0.bucket == .medical })

			await budget.workspace.redo()
			await screen.load()
			#expect(screen.taxBuckets[AllFeatures.household] == .medical)
			#expect(try await summary(budget) == medical)
		}
	}

	@Test func theDialogSetsEveryVisibleEnvelopeAsOneStepThatSurvivesAReopen() async throws {
		try await RealBudget.with { budget in
			let model = await loaded(budget)
			let visible = model.groups.flatMap(\.envelopes).filter { !$0.hidden }
			#expect(visible.count > TaxBuckets.all.count, "\(visible.count) envelopes")
			for (index, envelope) in visible.enumerated() {
				model.setBucket(TaxBuckets.all[index % TaxBuckets.all.count], for: envelope)
			}
			#expect(model.categoryChanges.count == visible.count)
			let before = budget.workspace.undoMenuTitle
			#expect(await model.save())
			#expect(budget.workspace.undoMenuTitle == "Undo Change Tax Buckets")

			await budget.workspace.undo()
			#expect(budget.workspace.undoMenuTitle == before)
			let undone = await loaded(budget)
			#expect(undone.groups.flatMap(\.envelopes).allSatisfy { $0.saved == nil }, "one undo clears every envelope")
			await budget.workspace.redo()

			let document = try budget.document
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			try #require(budget.workspace.phase == .open)
			let reopened = await loaded(budget)
			for (index, envelope) in visible.enumerated() {
				#expect(try self.envelope(envelope.id, in: reopened).saved == TaxBuckets.all[index % TaxBuckets.all.count], "\(envelope.name) kept its bucket")
			}
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			#expect(screen.taxBuckets.count == visible.count, "the envelope menu checks the same buckets")
		}
	}

	@Test func anArchivedEnvelopeWithABucketStaysInTheDialogAndCanBeCleared() async throws {
		// TAX-10: archived and hidden envelopes that carry a bucket stay in the dialog.
		try await RealBudget.with { budget in
			#expect(await budget.workspace.perform(.setCategoryTaxBucket(categoryId: AllFeatures.household, bucket: .charitable)))
			#expect(await budget.workspace.perform(.archiveCategory(categoryId: AllFeatures.household)))
			#expect(await budget.workspace.perform(.setCategoryTaxBucket(categoryId: AllFeatures.oldHobby, bucket: .education)))
			let model = await loaded(budget)
			let household = try envelope(AllFeatures.household, in: model)
			#expect(household.hidden)
			#expect(household.saved == .charitable)
			let hobby = try envelope(AllFeatures.oldHobby, in: model)
			#expect(hobby.hidden, "an envelope in a hidden group is hidden too")

			model.setBucket(nil, for: household)
			#expect(await model.save())
			let after = await loaded(budget)
			#expect(!after.groups.flatMap(\.envelopes).contains { $0.id == AllFeatures.household }, "cleared, it leaves the list")
			#expect(try envelope(AllFeatures.oldHobby, in: after).saved == .education)
		}
	}

	@Test func noneReplacesAnEnvelopesUnknownBucket() async throws {
		// TAX-10: an unknown bucket id "is shown as Unknown bucket, checks nothing, and can be replaced".
		try await RealBudget.with { budget in
			try await storeUnknownBucket(budget, on: AllFeatures.household)
			let model = await loaded(budget)
			let household = try envelope(AllFeatures.household, in: model)
			model.setBucket(nil, for: household)
			#expect(model.hasChanges, "None replaces the unknown id")
			#expect(model.categoryChanges == [TaxBucketChange(categoryId: AllFeatures.household, bucket: nil)])
		}
	}
}
