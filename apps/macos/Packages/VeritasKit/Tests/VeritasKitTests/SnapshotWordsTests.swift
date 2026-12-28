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
		#expect(SnapshotWords.banner(problem: "The disk is full.", fromImport: false) == "We couldn't take a snapshot of this budget. Check that this Mac has free space, and we'll try again after your next change.")
	}
}
