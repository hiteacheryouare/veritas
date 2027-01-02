import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@MainActor
struct TagListOrderTests {
	@Test func anOlderReadThatFinishesLastDoesntBlankTheList() async {
		let session = BudgetFakeSession()
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = TagManagerModel(workspace: workspace)
		model.showsHidden = true
		session.holdsTags = true

		let older = Task { await model.load() }
		await eventually { session.heldTagReads == 1 }
		session.listedTags = [ListedTag(id: "1", name: "zorb", color: nil, description: nil, hidden: false, count: 3)]
		let newer = Task { await model.load() }
		await eventually { session.heldTagReads == 2 }
		session.releaseTags(at: 1)
		await newer.value
		#expect(model.tags.map(\.name) == ["zorb"])
		session.releaseTags(at: 0)
		await older.value
		#expect(model.tags.map(\.name) == ["zorb"] && model.unfiltered == 1)
	}
}
