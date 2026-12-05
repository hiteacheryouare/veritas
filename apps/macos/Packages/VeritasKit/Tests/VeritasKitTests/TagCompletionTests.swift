import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@MainActor
struct TagCompletionTests {
	let session = BudgetFakeSession()

	private func model(_ completion: TagCompletion?) async -> TagCompletionModel {
		session.tagCompletion = completion
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(directory: URL(filePath: "/tmp/budget"))
		return TagCompletionModel(workspace: workspace)
	}

	private let medical = TagSummary(name: "medical", color: "#0F8A9A", hidden: false, count: 14)
	private let gift = TagSummary(name: "gift", color: nil, hidden: false, count: 11)

	@Test func theListFollowsTheCoresMatchesAndAddsACreateRow() async {
		let completion = TagCompletion(rangeStart: 5, rangeEnd: 7, matches: [medical, gift], create: "me")
		let model = await model(completion)
		await model.update(text: "Visit #me", cursor: 9)
		#expect(model.isShowing)
		#expect(model.items.map(\.name) == ["medical", "gift", "me"])
		#expect(model.items.last == .create("me"))
	}

	@Test func noCompletionHidesTheList() async {
		let model = await model(nil)
		await model.update(text: "Visit", cursor: 5)
		#expect(!model.isShowing)
	}

	@Test func arrowsStayInsideTheListAndReturnWritesTheHighlightedTag() async throws {
		let completion = TagCompletion(rangeStart: 6, rangeEnd: 7, matches: [medical, gift], create: nil)
		let model = await model(completion)
		await model.update(text: "Visit #", cursor: 7)
		model.moveHighlight(by: -1)
		#expect(model.highlighted == 0)
		model.moveHighlight(by: 1)
		model.moveHighlight(by: 1)
		#expect(model.highlighted == 1)
		let edit = try #require(await model.accept(in: "Visit #"))
		#expect(edit.text == "Visit #gift ")
		#expect(edit.cursor == 12)
		#expect(!model.isShowing)
		#expect(session.commands.isEmpty, "an existing tag writes nothing")
	}

	@Test func acceptingTheCreateRowMakesTheTagFirst() async throws {
		let completion = TagCompletion(rangeStart: 0, rangeEnd: 4, matches: [], create: "trip")
		let model = await model(completion)
		await model.update(text: "#tri", cursor: 4)
		let edit = try #require(await model.accept(in: "#tri"))
		#expect(session.commands == [.createTag(tag: "trip")])
		#expect(edit.text == "#trip ")
	}
}
