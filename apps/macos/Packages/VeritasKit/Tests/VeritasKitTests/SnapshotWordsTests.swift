import Testing
import VeritasKit

struct SnapshotWordsTests {
	@Test func anImportFailureNamesTheCopyThatWasntSaved() {
		#expect(
			SnapshotWords.banner(problem: "The disk is full.", fromImport: true)
				== "We couldn't save the snapshot taken when you imported this budget. The disk is full."
		)
	}

	@Test func anOpenOrHourlyFailureIsTheLastSnapshot() {
		#expect(SnapshotWords.banner(problem: "The disk is full.", fromImport: false) == "The last snapshot failed. The disk is full.")
	}
}
