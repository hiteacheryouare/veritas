import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A typed tag color against the real core, which says what a color is.
@MainActor
struct TagColorModelTests {
	static let sentence = "A tag color is #RRGGBB, such as #23169C."

	private func withTag(_ check: (WorkspaceModel, String) async throws -> Void) async throws {
		try await RealBudget.with { budget in
			let tag = try #require(budget.workspace.tagDirectory.tags.first)
			try await check(budget.workspace, tag.name)
		}
	}

	@Test func returnSavesTheColorOnScreenAndStaysForOneNobodyCanRead() async throws {
		try await withTag { workspace, tag in
			let model = TagColorModel(workspace: workspace, tag: tag)
			let before = workspace.tagDirectory.color(of: tag)
			model.hex = "#12"
			#expect(await !model.save(model.hex) && model.problem == Self.sentence)
			#expect(workspace.alert == nil && workspace.tagDirectory.color(of: tag) == before)
			model.hex = "#123"
			#expect(model.problem == nil, "typing again takes the line away")
			model.hex = "#1A2b3C"
			#expect(model.shown == "#1A2b3C")
			#expect(await model.save(model.hex))
			#expect(workspace.tagDirectory.color(of: tag) == "#1A2b3C")
		}
	}

	@Test func aClickOutsideSavesTheColorTheChipShows() async throws {
		try await withTag { workspace, tag in
			let model = TagColorModel(workspace: workspace, tag: tag)
			model.hex = " #1A2B3C "
			#expect(model.shown == "#1A2B3C")
			await model.leave()
			#expect(workspace.tagDirectory.color(of: tag) == "#1A2B3C")
		}
	}

	@Test(arguments: ["#12", "#+12345", "", "teal"]) func aClickOutsideLetsGoOfWhatIsntAColor(_ text: String) async throws {
		try await withTag { workspace, tag in
			_ = await TagColorModel(workspace: workspace, tag: tag).save("#0288D1")
			let model = TagColorModel(workspace: workspace, tag: tag)
			model.hex = text
			#expect(model.shown == "#0288D1", "the chip never showed another")
			await model.leave()
			#expect(workspace.tagDirectory.color(of: tag) == "#0288D1" && workspace.alert == nil)
		}
	}

	@Test func whatWasTypedNeverComesAfterEscASwatchOrNothingTyped() async throws {
		try await withTag { workspace, tag in
			_ = await TagColorModel(workspace: workspace, tag: tag).save("#0288D1")
			let left = TagColorModel(workspace: workspace, tag: tag)
			left.hex = "#1A2B3C"
			left.cancel()
			await left.leave()
			#expect(workspace.tagDirectory.color(of: tag) == "#0288D1", "Esc")

			let picked = TagColorModel(workspace: workspace, tag: tag)
			picked.hex = "#1A2B3C"
			#expect(await picked.save("#D32F2F"))
			await picked.leave()
			#expect(workspace.tagDirectory.color(of: tag) == "#D32F2F", "a swatch")

			let change = workspace.changeCount
			await TagColorModel(workspace: workspace, tag: tag).leave()
			#expect(workspace.changeCount == change, "nothing typed")
		}
	}

	@Test func aColorTypedForABudgetThatClosedGoesNowhere() async throws {
		try await withTag { workspace, tag in
			let model = TagColorModel(workspace: workspace, tag: tag)
			model.hex = "#1A2B3C"
			await workspace.closeBudget()
			await model.leave()
			#expect(workspace.alert == nil)
		}
	}
}
