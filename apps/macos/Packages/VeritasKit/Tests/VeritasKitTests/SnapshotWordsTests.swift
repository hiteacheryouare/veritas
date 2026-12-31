import Testing
import VeritasKit

struct SnapshotWordsTests {
	@Test func anImportFailureNamesTheCopyThatWasntSaved() {
		#expect(
			SnapshotWords.banner(problem: "The disk is full.", fromImport: true)
				== "We couldn't take a snapshot of this budget as it was imported. Keep the file you imported in case you want to go back to it."
		)
	}

	@Test func anOpenOrHourlyFailureIsTheLastSnapshot() {
		#expect(SnapshotWords.banner(problem: "The disk is full.", fromImport: false) == "We couldn't take a snapshot of this budget, and we'll try again after your next change. If this Mac's drive is full, free up some space.")
	}
}
