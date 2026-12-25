import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Assigning tax buckets against the real core on fixtures/synthetic/all-features
/// (TAX-9, TAX-10): the Tax screen's dialog saves envelopes and tags as one undo
/// step, the envelope menu sets one, and both reach the summary's totals.
@MainActor
struct RealCoreTaxSetupTests {
	static let pharmacy = RealCoreTaxTests.pharmacy

	/// A Groceries row carries `#medical`, which nothing maps yet.
	private func noted(_ budget: RealBudget) async throws {
		let directory = try budget.directory
		let document = try budget.document
		await budget.workspace.closeBudget()
		try ActualDatabase.executeNative(directory, "UPDATE transactions SET notes = 'Pharmacy #medical' WHERE id = '\(Self.pharmacy)';")
		await budget.workspace.reopen(document: document)
		try #require(budget.workspace.phase == .open)
	}

	private func summary(_ budget: RealBudget) async throws -> TaxSummary {
		try #require(await budget.workspace.report { try await $0.taxSummary(year: 2026) })
	}

	private func envelope(_ id: String, in model: TaxSetupModel) throws -> TaxSetupModel.Envelope {
		try #require(model.groups.flatMap(\.envelopes).first { $0.id == id }, "\(id) is listed")
	}

	private func tag(_ name: String, in model: TaxSetupModel) throws -> TaxSetupModel.Tag {
		try #require(model.tags.first { $0.name == name }, "#\(name) is listed")
	}

	@Test func theDialogSavesEnvelopesAndTagsAsOneStepThatReachesTheSummaryAndUndoesWhole() async throws {
		try await RealBudget.with { budget in
			try await noted(budget)
			let before = try await summary(budget)
			#expect(before.buckets.isEmpty, "nothing is in a bucket yet")

			let model = TaxSetupModel(workspace: budget.workspace)
			await model.load()
			let household = try envelope(AllFeatures.household, in: model)
			let medical = try tag("medical", in: model)
			#expect(household.saved == nil)
			#expect(medical.saved == .notMapped)
			#expect(medical.count >= 1)
			#expect(!model.hasChanges)

			model.setBucket(.charitable, for: household)
			model.setMeaning(.bucket(.medical), for: medical)
			#expect(model.categoryChanges == [TaxBucketChange(categoryId: AllFeatures.household, bucket: .charitable)])
			#expect(model.tagChanges == [TaxTagChange(tag: "medical", meaning: .bucket(bucket: .medical))])
			#expect(await model.save())
			#expect(budget.workspace.undoMenuTitle == "Undo Change Tax Buckets")

			let after = try await summary(budget)
			let charitable = try #require(after.buckets.first { $0.bucket == .charitable })
			#expect(charitable.total == after.detail.filter { $0.bucket == .charitable }.compactMap(\.counted).reduce(0, +))
			#expect(charitable.count > 0)
			let medicalTotal = try #require(after.buckets.first { $0.bucket == .medical })
			#expect(medicalTotal.total == 2_300, "the tag counts the pharmacy row (TAX-3.3)")
			#expect(after.detail.first { $0.transactionId == Self.pharmacy }?.fromTag == true)

			let reopened = TaxSetupModel(workspace: budget.workspace)
			await reopened.load()
			#expect(try envelope(AllFeatures.household, in: reopened).saved == .charitable)
			#expect(try tag("medical", in: reopened).saved == .bucket(.medical))

			await budget.workspace.undo()
			#expect(try await summary(budget) == before, "one undo takes back the envelope and the tag")
			let undone = TaxSetupModel(workspace: budget.workspace)
			await undone.load()
			#expect(try envelope(AllFeatures.household, in: undone).saved == nil)
			#expect(try tag("medical", in: undone).saved == .notMapped)

			await budget.workspace.redo()
			#expect(try await summary(budget) == after)
		}
	}

	@Test func savingWithNothingChangedWritesNothing() async throws {
		try await RealBudget.with { budget in
			let model = TaxSetupModel(workspace: budget.workspace)
			await model.load()
			let household = try envelope(AllFeatures.household, in: model)
			model.setBucket(.charitable, for: household)
			model.setBucket(nil, for: household)
			#expect(!model.hasChanges, "picking a bucket and then None again is no change")
			let title = budget.workspace.undoMenuTitle
			#expect(await model.save())
			#expect(budget.workspace.undoMenuTitle == title)
		}
	}

	@Test func theEnvelopeMenuSetsOneBucketThatReachesTheSummary() async throws {
		try await RealBudget.with { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace)
			await screen.load()
			#expect(screen.taxBuckets[AllFeatures.household] == nil)
			await screen.setTaxBucket(AllFeatures.household, .charitable)
			#expect(screen.taxBuckets[AllFeatures.household] == .charitable)
			#expect(budget.workspace.undoMenuTitle == "Undo Change Tax Bucket")
			let assigned = try await summary(budget)
			#expect(assigned.buckets.contains { $0.bucket == .charitable })

			await screen.setTaxBucket(AllFeatures.household, nil)
			#expect(screen.taxBuckets[AllFeatures.household] == nil)
			let cleared = try await summary(budget)
			#expect(cleared.buckets.isEmpty)
		}
	}

	@Test func aBucketThatCountsTheOtherWayCarriesFredsNote() async throws {
		try await RealBudget.with { budget in
			let model = TaxSetupModel(workspace: budget.workspace)
			await model.load()
			let income = try envelope(AllFeatures.interest, in: model)
			model.setBucket(.charitable, for: income)
			#expect(await model.save())
			await model.load()
			let interest = try envelope(AllFeatures.interest, in: model)
			#expect(interest.countsOpposite, "the core flags Charitable giving on an income envelope")
			#expect(TaxBuckets.oppositeNote(.charitable, kind: interest.kind) == "Charitable giving counts money out. This envelope is income, so its transactions count as negative.")
			let household = try envelope(AllFeatures.household, in: model)
			#expect(!household.countsOpposite)
		}
	}

	@Test func aHiddenEnvelopeIsListedOnlyWhileItCarriesABucket() async throws {
		// TAX-10: a hidden envelope with a bucket stays in the dialog, because its history still counts.
		try await RealBudget.with { budget in
			let model = TaxSetupModel(workspace: budget.workspace)
			await model.load()
			#expect(!model.groups.flatMap(\.envelopes).contains { $0.id == AllFeatures.gifts }, "hidden Gifts has no bucket yet")
			#expect(await budget.workspace.perform(.setCategoryTaxBucket(categoryId: AllFeatures.gifts, bucket: .charitable)))
			await model.load()
			let gifts = try envelope(AllFeatures.gifts, in: model)
			#expect(gifts.hidden)
			#expect(gifts.saved == .charitable)
		}
	}

	@Test func aMappedTagNoNoteUsesStaysListedSoItCanBeRemoved() async throws {
		try await RealBudget.with { budget in
			#expect(await budget.workspace.perform(.setTaxTag(tag: "donation", meaning: .bucket(bucket: .charitable))))
			let model = TaxSetupModel(workspace: budget.workspace)
			await model.load()
			let donation = try tag("donation", in: model)
			#expect(donation.count == 0)
			#expect(TaxBuckets.transactionCount(donation.count) == "0 transactions")
			model.setMeaning(.notMapped, for: donation)
			#expect(model.tagChanges == [TaxTagChange(tag: "donation", meaning: nil)])
			#expect(await model.save())
			#expect(try #require(await budget.workspace.taxSetup()).tags.isEmpty)
		}
	}
}
