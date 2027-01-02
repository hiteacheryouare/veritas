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

	/// As the page's rows would: each tag by the name it shows.
	private func tag(_ name: String, in model: TagManagerModel) throws -> ListedTag {
		try #require(model.tags.first { Array($0.name.utf8) == Array(name.utf8) })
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
			await model.startAdding()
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
			await model.startAdding()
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
			let field = TagManagerModel.Field.name(try tag("zorb", in: model).id)
			model.toggle(field.id)
			await model.edit(field)
			model.text = "zest"
			#expect(await !model.save(field))
			#expect(model.problem != nil && model.editing == field && workspace.alert == nil)
			model.text = "zorbing"
			#expect(await model.save(field))
			#expect(model.editing == nil && model.tags.map(\.name) == ["zest", "zorbing"] && model.selected.map(\.name) == ["zorbing"])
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
			let id = try tag("zorb", in: model).id
			for text in ["zorb", "  ", " zorb "] {
				await model.edit(.name(id))
				model.text = text
				#expect(await model.save(.name(id)))
			}
			await model.edit(.description(id))
			#expect(await model.save(.description(id)))
			#expect(workspace.stepCount == steps && model.editing == nil)

			await model.edit(.description(id))
			model.text = "Rolling downhill"
			#expect(await model.save(.description(id)))
			#expect(model.tags.first?.description == "Rolling downhill" && workspace.stepCount == steps + 1)
		}
	}

	@Test func deletingSeveralIsOneStepAndUndoBringsThemAllBack() async throws {
		try await withTags(["a1", "a2", "a10", "b1"]) { workspace, model in
			#expect(model.tags.map(\.name) == ["a1", "a2", "a10", "b1"], "numbers in order, as Actual has them")
			model.toggle(try tag("a1", in: model).id)
			model.toggle(try tag("a10", in: model).id, extending: true)
			#expect(model.selected.map(\.name) == ["a1", "a2", "a10"])
			#expect(model.targets(of: try tag("a2", in: model)) == model.selected)
			#expect(model.targets(of: try tag("b1", in: model)).map(\.name) == ["b1"])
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
			await model.setHidden([try tag("zest", in: model)], true)
			#expect(model.tags.map(\.name) == ["zorb"] && model.selected == model.tags, "one that left the list isn't selected")
			model.showsHidden = true
			await model.load()
			#expect(model.tags.first?.hidden == true && model.tags.count == 2)
			#expect(TagManagerModel(workspace: workspace).showsHidden, "it's remembered")
		}
	}

	@Test func anEmptyListSaysWhetherTagsAreHiddenOrThereAreNone() async throws {
		try await withTags(["zorb"]) { _, model in
			#expect(!model.hidesEveryTag)
			await model.setHidden(model.tags, true)
			#expect(model.tags.isEmpty && model.hidesEveryTag)
			model.showsHidden = true
			await model.load()
			#expect(model.tags.count == 1 && !model.hidesEveryTag)
			await model.delete(model.tags) { _ in }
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
			try await note("Tickets #zorb", in: workspace)
			try await note("Lunch #zest", in: workspace)
			workspace.isSettingsShown = true
			await model.showTransactions(try tag("zorb", in: model))
			#expect(!workspace.isSettingsShown && workspace.destination == .combined(.all))

			let register = RegisterModel(workspace: workspace, scope: .all)
			await register.setFilter { $0.search = "lunch" }
			await register.show(tagged: try #require(workspace.pendingTag))
			#expect(register.loadedRows.map(\.notes) == ["Tickets #zorb"] && register.total == 1, "what was searched for is cleared")

			workspace.go(to: .screen(.budget))
			#expect(workspace.pendingTag == nil, "another page drops it")
		}
	}

	@Test func aFilteredRegisterFollowsItsTagThroughARenameAndBack() async throws {
		try await withTags(["zorb"]) { workspace, model in
			try await note("Tickets #zorb", in: workspace)
			let register = RegisterModel(workspace: workspace, scope: .all)
			await register.show(tagged: "zorb")
			#expect(register.total == 1)

			let field = TagManagerModel.Field.name(try tag("zorb", in: model).id)
			await model.edit(field)
			model.text = "zorbing"
			#expect(await model.save(field))
			await register.load()
			#expect(register.filter.tag == "zorbing" && register.loadedRows.map(\.notes) == ["Tickets #zorbing"])

			await workspace.undo()
			await register.load()
			#expect(register.filter.tag == "zorb" && register.total == 1)
			await workspace.redo()
			await register.load()
			#expect(register.filter.tag == "zorbing" && register.total == 1)

			await register.setFilter { $0.tag = nil }
			await workspace.undo()
			await register.load()
			#expect(register.filter.tag == nil, "one taken off stays off")
		}
	}

	@Test func openingAnotherFieldSavesTheOneThatWasOpen() async throws {
		try await withTags(["zest", "zorb"]) { workspace, model in
			let (zest, zorb) = (try tag("zest", in: model).id, try tag("zorb", in: model).id)
			await model.edit(.description(zest))
			model.text = "Lemons"
			await model.edit(.description(zorb))
			#expect(model.editing == .description(zorb) && model.text.isEmpty)
			#expect(try tag("zest", in: model).description == "Lemons")

			model.text = "Rolling downhill"
			await model.startAdding()
			#expect(model.editing == nil && model.draft != nil)
			#expect(try tag("zorb", in: model).description == "Rolling downhill")

			await model.edit(.name(zest))
			model.text = "zorb"
			await model.edit(.description(zorb))
			#expect(model.editing == .name(zest) && model.text == "zorb" && model.problem != nil, "a name that's taken stays open")
			model.stopAdding()
			await model.startAdding()
			#expect(model.editing == .name(zest) && model.draft == nil)

			model.text = "peel"
			workspace.isSettingsShown = true
			await model.showTransactions(try tag("zest", in: model))
			#expect(workspace.pendingTag == "peel", "the name it has now")
		}
	}

	@Test func aSecondSaveWaitsForTheFirstAndAFieldOpenedMeanwhileIsKept() async throws {
		try await withTags(["zest", "zorb"]) { workspace, model in
			let (zest, zorb) = (try tag("zest", in: model).id, try tag("zorb", in: model).id)
			let steps = workspace.stepCount
			await model.edit(.description(zest))
			model.text = "Lemons"
			let first = Task { await model.save(.description(zest)) }
			let second = Task { await model.save(.description(zest)) }
			let opening = Task { await model.edit(.description(zorb)) }
			#expect(await first.value)
			#expect(await second.value)
			await opening.value
			#expect(workspace.stepCount == steps + 1 && model.editing == .description(zorb))
		}
	}

	@Test func hidingOrDeletingMidEditKeepsWhatWasTyped() async throws {
		try await withTags(["zest", "zorb"]) { workspace, model in
			model.showsHidden = true
			let zest = try tag("zest", in: model)
			await model.edit(.name(zest.id))
			model.text = "peel"
			await model.setHidden([zest], true)
			#expect(try tag("peel", in: model).hidden && model.editing == nil)

			let steps = workspace.stepCount
			await model.edit(.description(zest.id))
			model.text = "Lemons"
			await model.delete([try tag("peel", in: model)]) { _ in }
			#expect(model.tags.map(\.name) == ["zorb"] && model.editing == nil && workspace.stepCount == steps + 1, "deleting it is the only change")
		}
	}

	@Test func aFieldWhoseRowLeavesTheListIsSavedAndNeverBlocksTheNext() async throws {
		try await withTags(["zest", "zorb"]) { workspace, model in
			model.showsHidden = true
			let (zest, zorb) = (try tag("zest", in: model), try tag("zorb", in: model))
			await model.setHidden([zest], true)
			await model.edit(.description(zest.id))
			model.text = "Lemons"
			model.showsHidden = false
			await model.load()
			#expect(model.tags.map(\.name) == ["zorb"])
			#expect(await model.save(.description(zest.id)))
			model.showsHidden = true
			await model.load()
			#expect(try tag("zest", in: model).description == "Lemons")

			await model.edit(.name(zest.id))
			model.text = "peel"
			#expect(await workspace.perform(.deleteTags(tags: ["zest"])))
			await model.load()
			await model.edit(.description(zorb.id))
			#expect(model.editing == .description(zorb.id))
		}
	}

	/// What's typed on Settings' way out is for the budget it was typed in.
	@Test func aFieldLeftOpenIsNeverSavedToAnotherBudget() async throws {
		try await withTags(["zorb"]) { workspace, model in
			let field = TagManagerModel.Field.description(try tag("zorb", in: model).id)
			await model.edit(field)
			model.text = "Rolling downhill"
			await workspace.closeBudget()
			#expect(await !model.save(field))
			#expect(workspace.alert == nil)
		}
	}

	/// Swift says these are the same word. Actual and the core don't.
	@Test func twoNamesThatOnlyLookAlikeAreTickedApart() async throws {
		let (composed, decomposed) = ("caf\u{e9}", "cafe\u{301}")
		try await withTags([composed, decomposed]) { _, model in
			#expect(model.tags.count == 2)
			let second = try tag(decomposed, in: model)
			model.toggle(second.id)
			#expect(model.selected.map(\.id) == [second.id] && !model.hasSelectedAll)
			await model.delete(model.selected) { _ in }
			#expect(model.tags.map { Array($0.name.utf8) } == [Array(composed.utf8)])
		}
	}

	@Test func manageTagsOpensSettingsThere() async throws {
		try await withTags([]) { workspace, _ in
			workspace.perform(.manageTags)
			#expect(workspace.isSettingsShown && workspace.settingsTarget == WorkspaceModel.tagsSettings && workspace.sheet == nil)
		}
	}
}
