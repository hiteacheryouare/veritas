import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Settings › Tags against the real core, done the way someone does it.
@MainActor
struct RealCoreTagManagerTests {
	private func withTags(_ names: [String], _ check: (WorkspaceModel, TagManagerModel) async throws -> Void) async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let model = TagManagerModel(workspace: workspace)
			model.showsHidden = true
			await model.load()
			let existing = model.tags.map(\.name)
			if !existing.isEmpty { #expect(await workspace.perform(.deleteTags(tags: existing))) }
			model.showsHidden = false
			for name in names { #expect(await workspace.perform(.addTag(tag: name, color: nil, description: nil))) }
			await model.load()
			try await check(workspace, model)
		}
	}

	private func note(_ text: String, in workspace: WorkspaceModel) async throws {
		let editor = TransactionEditorModel(workspace: workspace, accountID: AllFeatures.checking)
		await editor.load()
		editor.typePayee("Fernwood Market")
		editor.typeAmount("12.00")
		editor.categoryID = AllFeatures.groceries
		editor.notes = text
		#expect(await editor.save(), "\(String(describing: editor.problem))")
	}

	@Test func addingATagKeepsTheRowOpenForTheNextOne() async throws {
		try await withTags([]) { workspace, model in
			#expect(model.hasLoaded && model.tags.isEmpty)
			model.startAdding()
			model.draft?.name = "road trip"
			#expect(model.draft?.name == "roadtrip", "spaces go as they're typed")
			model.draft?.color = "#1A2B3C"
			model.draft?.description = "Two weeks in June"
			#expect(await model.add())
			#expect(model.draft == TagManagerModel.Draft())
			let tag = try #require(model.tags.first)
			#expect(tag.name == "roadtrip" && tag.color == "#1A2B3C" && tag.description == "Two weeks in June")
			#expect(workspace.tagDirectory.color(of: "roadtrip") == "#1A2B3C")

			model.draft?.name = "roadtrip"
			#expect(await !model.add())
			#expect(model.draftProblem != nil && model.draft?.name == "roadtrip" && workspace.alert == nil)
			model.draft?.name = "roadtrips"
			#expect(model.draftProblem == nil, "typing again takes the line away")
		}
	}

	@Test func aDraftsColorIsCheckedByTheCoreBeforeThereIsATag() async throws {
		try await withTags([]) { workspace, model in
			model.startAdding()
			let color = model.draftColorModel()
			#expect(await !color.save("#12"))
			#expect(color.problem == TagColorModelTests.sentence && model.draft?.color == nil && workspace.alert == nil)
			#expect(await color.save("#0288D1"))
			#expect(model.draft?.color == "#0288D1" && workspace.tagDirectory.tags.allSatisfy { $0.color != "#0288D1" })
		}
	}

	@Test func renamingATagRewritesItsNotesAndUndoBringsBothBack() async throws {
		try await withTags(["zorb", "zest"]) { workspace, model in
			try await note("Tickets #zorb", in: workspace)
			await model.load()
			model.toggle("zorb")
			model.edit(.name("zorb"))
			model.text = "zest"
			#expect(await !model.save(.name("zorb")))
			#expect(model.problem != nil && model.editing == .name("zorb") && workspace.alert == nil)
			model.text = "zorbing"
			#expect(await model.save(.name("zorb")))
			#expect(model.editing == nil && model.tags.map(\.name) == ["zest", "zorbing"] && model.selected == ["zorbing"])
			#expect(model.tags.last?.count == 1)
			#expect(workspace.tagDirectory.summary(of: "zorb") == nil)

			await workspace.undo()
			await model.load()
			#expect(model.tags.map(\.name) == ["zest", "zorb"] && model.tags.last?.count == 1)
		}
	}

	@Test func anUnchangedOrBlankEditIsNoChange() async throws {
		try await withTags(["zorb"]) { workspace, model in
			let steps = workspace.stepCount
			for text in ["zorb", "  ", " zorb "] {
				model.edit(.name("zorb"))
				model.text = text
				#expect(await model.save(.name("zorb")))
			}
			model.edit(.description("zorb"))
			#expect(await model.save(.description("zorb")))
			#expect(workspace.stepCount == steps && model.editing == nil)

			model.edit(.description("zorb"))
			model.text = "Rolling downhill"
			#expect(await model.save(.description("zorb")))
			#expect(model.tags.first?.description == "Rolling downhill" && workspace.stepCount == steps + 1)
		}
	}

	@Test func deletingSeveralIsOneStepAndUndoBringsThemAllBack() async throws {
		try await withTags(["a1", "a2", "a10", "b1"]) { workspace, model in
			#expect(model.tags.map(\.name) == ["a1", "a2", "a10", "b1"], "numbers in order, as Actual has them")
			model.toggle("a1")
			model.toggle("a10", extending: true)
			#expect(model.selected == ["a1", "a2", "a10"])
			#expect(model.targets(of: "a2") == ["a1", "a2", "a10"] && model.targets(of: "b1") == ["b1"])
			var step: Int?
			await model.delete(model.selected) { step = $0 }
			#expect(step == workspace.stepCount && model.tags.map(\.name) == ["b1"] && model.selection.isEmpty)
			await workspace.undo()
			await model.load()
			#expect(model.tags.count == 4)
		}
	}

	@Test func aHiddenTagLeavesTheListUntilHiddenOnesShow() async throws {
		try await withTags(["zest", "zorb"]) { workspace, model in
			model.toggleAll()
			#expect(model.hasSelectedAll)
			await model.setHidden(["zest"], true)
			#expect(model.tags.map(\.name) == ["zorb"] && model.selected == ["zorb"], "one that left the list isn't selected")
			model.showsHidden = true
			await model.load()
			#expect(model.tags.first?.hidden == true && model.tags.count == 2)
			#expect(TagManagerModel(workspace: workspace).showsHidden, "it's remembered")
		}
	}

	@Test func anEmptyListSaysWhetherTagsAreHiddenOrThereAreNone() async throws {
		try await withTags(["zorb"]) { _, model in
			#expect(!model.hidesEveryTag)
			await model.setHidden(["zorb"], true)
			#expect(model.tags.isEmpty && model.hidesEveryTag)
			model.showsHidden = true
			await model.load()
			#expect(model.tags.count == 1 && !model.hidesEveryTag)
			await model.delete(["zorb"]) { _ in }
			model.showsHidden = false
			await model.load()
			#expect(model.tags.isEmpty && !model.hidesEveryTag)
		}
	}

	@Test func searchLooksAtNamesOnly() async throws {
		try await withTags((1...11).map { "trip\($0)" } + ["Café"]) { workspace, model in
			#expect(await workspace.perform(.setTagDescription(tag: "trip1", description: "cafe")))
			#expect(model.offersSearch)
			model.search = "#cafe"
			await model.load()
			#expect(model.tags.map(\.name) == ["Café"] && model.unfiltered == 12)
		}
	}

	@Test func discoveringAddsTheTagsOnlyInNotesOnce() async throws {
		try await withTags([]) { workspace, model in
			try await note("#zorb and #zest", in: workspace)
			await model.load()
			#expect(model.tags.isEmpty, "a tag only in notes isn't listed yet")
			let found = try #require(await model.discover())
			#expect(found >= 2 && model.tags.contains { $0.name == "zorb" } && model.tags.contains { $0.name == "zest" })
			#expect(model.found == found)
			#expect(await model.discover() == 0)
			#expect(model.found == 0)
			#expect(await workspace.perform(.deleteTags(tags: ["zorb"])))
			#expect(model.found == nil, "the next change takes the line away")
		}
	}

	@Test func viewTransactionsAsksAllAccountsForTheTag() async throws {
		try await withTags(["zorb"]) { workspace, model in
			workspace.isSettingsShown = true
			model.showTransactions("zorb")
			#expect(!workspace.isSettingsShown && workspace.destination == .combined(.all) && workspace.pendingTag == "zorb")
			workspace.go(to: .screen(.budget))
			#expect(workspace.pendingTag == nil, "another page drops it")
		}
	}

	@Test func manageTagsOpensSettingsThere() async throws {
		try await withTags([]) { workspace, _ in
			workspace.perform(.manageTags)
			#expect(workspace.isSettingsShown && workspace.settingsTarget == WorkspaceModel.tagsSettings && workspace.sheet == nil)
		}
	}
}
