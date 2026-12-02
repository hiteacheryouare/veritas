import Testing
import VeritasKit

@MainActor
struct UndoMenuTitleTests {
	@Test func aNamedStepReadsUndoThenItsName() {
		#expect(UndoMenuTitle.undo("Set Budget") == "Undo Set Budget")
		#expect(UndoMenuTitle.redo("Hold for Next Month") == "Redo Hold for Next Month")
	}

	@Test func noNameReadsPlainUndoAndRedo() {
		#expect(UndoMenuTitle.undo(nil) == "Undo")
		#expect(UndoMenuTitle.redo(nil) == "Redo")
		#expect(UndoMenuTitle.undo("") == "Undo")
	}
}
