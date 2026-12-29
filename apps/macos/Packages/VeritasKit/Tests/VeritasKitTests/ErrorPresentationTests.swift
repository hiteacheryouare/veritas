import Testing
import VeritasCore
import VeritasKit

/// One case per row of contracts/errors.md (R-REL-7).
struct ErrorPresentationTests {
	@Test func aMissingRowRefreshesTheScreen() {
		#expect(ErrorPresentation(FfiError.NotFound(entity: "category", id: "c1")) == .refresh)
	}

	@Test func invalidInputShowsTheCoreMessageInline() {
		#expect(ErrorPresentation(FfiError.Invalid(message: "Pick a date in 2027.")) == .inline("Pick a date in 2027."))
	}

	@Test func aReadOnlyWriteShowsTheBannerForItsReason() {
		#expect(ErrorPresentation(FfiError.ReadOnly(reason: .openElsewhere)) == .readOnly(.openElsewhere))
	}

	@Test func anOlderActualFileSaysWhichVersionToOpenItIn() throws {
		guard case .alert(let alert) = ErrorPresentation(FfiError.UpgradeInActualFirst(required: "26.12.0")) else {
			Issue.record("expected an alert")
			return
		}
		#expect(alert.message == "Open it in Actual 26.12.0 or newer, then export it again.")
		#expect(!alert.offersRetry)
	}

	@Test func aFailedAuditOpensTheReport() {
		#expect(ErrorPresentation(FfiError.AuditFailed(violations: 3)) == .integrityReport(violations: 3))
	}

	@Test func aZipThatIsntABudgetExplainsWhatWasFound() {
		let presentation = ErrorPresentation(FfiError.NotAnActualBudget(message: "The zip has no db.sqlite."))
		#expect(presentation == .alert(ErrorAlert(title: "That file isn't an Actual budget", message: "The zip has no db.sqlite.")))
	}

	@Test func aStorageFailureSaysNothingWasLostAndOffersRetry() {
		let presentation = ErrorPresentation(FfiError.Storage(message: "disk I/O error"))
		#expect(presentation == .alert(ErrorAlert(title: "We couldn't save that change", offersRetry: true)))
	}

	@Test func aStorageFailureNamesWhatWasHappening() {
		let storage = FfiError.Storage(message: "disk I/O error")
		let titles = [Operation.open, .importing, .export].map { operation -> String? in
			guard case .alert(let alert) = ErrorPresentation(storage, during: operation) else { return nil }
			#expect(alert.offersRetry)
			return alert.title
		}
		#expect(titles == ["We couldn't open this budget", "We couldn't import that budget", "We couldn't export this budget"])
		guard case .alert(let importing) = ErrorPresentation(storage, during: .importing) else { return }
		#expect(importing.message == nil)
	}

	@Test func alertTitlesNeverEndWithAPeriod() {
		let errors: [FfiError] = [
			.UpgradeInActualFirst(required: "26.12.0"), .NotAnActualBudget(message: "No db.sqlite."),
			.Storage(message: "x"), .Io(message: "x"), .Internal(message: "x"), .Overflow
		]
		for error in errors {
			guard case .alert(let alert) = ErrorPresentation(error).withoutField else {
				Issue.record("\(error) should be an alert away from a field")
				continue
			}
			#expect(!alert.title.hasSuffix("."), "\(alert.title)")
		}
	}

	@Test func aFileProblemNamesThePath() {
		let message = "Can't write to /Volumes/OneDrive/Backups. Check that the folder exists."
		guard case .alert(let alert) = ErrorPresentation(FfiError.Io(message: message)) else {
			Issue.record("expected an alert")
			return
		}
		#expect(alert.message == message)
	}

	@Test func anOverflowSaysTheAmountIsTooLarge() {
		#expect(ErrorPresentation(FfiError.Overflow) == .inline("That amount is too large."))
	}

	@Test func aCancelledReportShowsNothing() {
		#expect(ErrorPresentation(FfiError.Cancelled) == .nothing)
	}

	@Test func aBugOffersItsDetailsToCopy() {
		let presentation = ErrorPresentation(FfiError.Internal(message: "the core hit a bug: index out of bounds"))
		#expect(presentation == .alert(ErrorAlert(
			title: "We ran into a bug",
			message: "We can't tell whether your last change was saved, so check it before you carry on. You can report the bug from Help › Report a Problem… and paste in the details. Reports there are public, and the details can include names or amounts from your budget.",
			details: "the core hit a bug: index out of bounds"
		)))
	}

	@Test func aBugSaysWhetherTheLastChangeWasSavedWhenThatsKnown() {
		func said(_ saved: Bool?) -> String {
			guard case .alert(let alert) = ErrorPresentation(FfiError.Internal(message: "index out of bounds"), saved: saved) else { return "" }
			return "\(alert.title): \(alert.message ?? "")"
		}
		#expect(said(true).hasPrefix("We couldn't show these figures: A bug stopped us while we were reading them. Every change you made before it is saved."))
		#expect(said(false).hasPrefix("We couldn't make that change: A bug stopped it before it was saved, so nothing in the budget changed."))
		#expect(said(nil).hasPrefix("We ran into a bug: We can't tell whether your last change was saved"))
	}

	@Test func aBugOutsideAnEditSaysWhatWasntMade() {
		struct Unexpected: Error {}
		let said: [(Operation, String)] = [
			(.open, "We couldn't open this budget: A bug stopped us partway, and nothing in the budget changed."),
			(.importing, "We couldn't import that budget: A bug stopped us partway, so there's no new budget, and the file you chose hasn't changed."),
			(.creating, "We couldn't create the budget: A bug stopped us partway, so no budget was made."),
			(.export, "We couldn't export this budget: A bug stopped us before any file was saved.")
		]
		for (operation, words) in said {
			guard case .alert(let alert) = ErrorPresentation(FfiError.Internal(message: "index out of bounds"), during: operation) else {
				Issue.record("\(operation) shows no alert")
				continue
			}
			#expect("\(alert.title): \(alert.message ?? "")" == words + " You can report the bug from Help › Report a Problem… and paste in the details. Reports there are public, and the details can include names or amounts from your budget.")
			#expect(alert.details == "index out of bounds")
			guard case .alert(let other) = ErrorPresentation(Unexpected(), during: operation) else {
				Issue.record("\(operation) shows no alert for another kind of error")
				continue
			}
			#expect((other.title, other.message ?? "") == (alert.title, alert.message ?? ""))
		}
	}

	@Test func anInlineMessageBecomesAnAlertAwayFromAField() {
		#expect(ErrorPresentation(FfiError.Overflow).withoutField == .alert(ErrorAlert(title: "That amount is too large")))
		#expect(ErrorPresentation(FfiError.Cancelled).withoutField == .nothing)
	}

	@Test func everyReadOnlyReasonExplainsItselfInPlainWords() {
		let kinds: [ReadOnlyKind] = [.newerActualVersion, .trackingBudget, .openElsewhere, .auditFailed, .newerVeritasSchema]
		for kind in kinds {
			let message = kind.notice.message
			#expect(message.contains("read-only"), "\(kind)")
			#expect(!message.contains("schema") && !message.contains("migration"), "\(kind)")
		}
		#expect(ReadOnlyKind.auditFailed.notice.action == .showIntegrityReport)
		#expect(Set(kinds.map(\.notice.message)).count == kinds.count)
	}
}
