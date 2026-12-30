import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// docs/finance/proposals.md PROP-10: what someone is told before an AI app
/// can read their budget, and that nothing turns access on without telling them.
@MainActor
struct AIAccessConsentTests {
	typealias Consent = MagicMoneyWords.Consent

	@Test func onlyTheConsentDialogTurnsAccessOn() throws {
		let packages = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardizedFileURL
		var callers: [String] = []
		for folder in ["VeritasKit/Sources", "VeritasMacUI/Sources"] {
			let files = try #require(FileManager.default.enumerator(at: packages.appending(path: folder), includingPropertiesForKeys: nil))
			for case let file as URL in files where file.pathExtension == "swift" && !file.path().contains("/VeritasCore/") {
				let source = try String(contentsOf: file, encoding: .utf8)
				for match in source.matches(of: /\.turnOn\(/) {
					let type = source[..<match.range.lowerBound].matches(of: /struct (\w+): View/).last.map { String($0.output.1) } ?? "?"
					callers.append("\(file.lastPathComponent) \(type)")
				}
			}
		}
		#expect(callers == ["AIAppAccess.swift AIAccessConsent"], "PROP-10.1: every way to turn access on asks first")
	}

	@Test func theDialogNamesBalancesTransactionsAndPayeesAndFollowsWhatIsHidden() {
		var choices = SnapshotChoices()
		let shown = Consent.canRead(choices)
		for word in ["balance", "transaction"] { #expect(shown.localizedCaseInsensitiveContains(word), "\(shown)") }
		#expect(Consent.everythingItReads(choices).contains { $0.localizedCaseInsensitiveContains("payee") })
		#expect(shown.localizedCaseInsensitiveContains("paycheck"))
		#expect(Consent.everythingItReads(choices).contains { $0.localizedCaseInsensitiveContains("paycheck") && $0.localizedCaseInsensitiveContains("scheduled") }, "missed and upcoming money in is read too, not only bills")
		let withoutNotes = Consent.everythingItReads(choices)

		choices.hidePayees = true
		#expect(Consent.canRead(choices) != shown, "hiding payees changes what the dialog says")
		choices.hideNotes = false
		choices.hidePayees = false
		#expect(Set(Consent.everythingItReads(choices)).symmetricDifference(withoutNotes).allSatisfy { $0.localizedCaseInsensitiveContains("note") }, "including notes changes what the list says about notes and nothing else")
		choices.includesTransactions = false
		let withoutTransactions = Consent.canRead(choices).replacingOccurrences(of: "scheduled transactions", with: "")
		#expect(!withoutTransactions.localizedCaseInsensitiveContains("transaction"), "only scheduled transactions are left")
	}

	/// PROP-10.3 needs both halves, and PROP-10.6 rules these claims out.
	@Test func itSaysTheCompanyMayReceiveItAndPromisesNothingItCantKeep() {
		#expect(Consent.company.localizedCaseInsensitiveContains("company"))
		#expect(Consent.company.contains("Veritas"))
		let everything = ([Consent.title, Consent.line, Consent.canRead(SnapshotChoices()), Consent.company, Consent.approval, Consent.turnedOff] + Consent.everythingItReads(SnapshotChoices())).joined(separator: " ")
		for claim in ["private", "secure", "anonymous", "stays on your Mac", "advice"] {
			#expect(!everything.localizedCaseInsensitiveContains(claim), "\(claim)")
		}
	}

	@Test func theClosedChoicesSayHowMuchIsHidden() {
		var choices = SnapshotChoices()
		#expect(choices.hiddenCount == 1, "notes, by default")
		choices.hidePayees = true
		choices.amounts = .roundTo10
		choices.setLeftOut(account: "a", true)
		choices.setLeftOut(category: "b", true)
		choices.setLeftOut(category: "c", true)
		#expect(choices.hiddenCount == 6)
	}
}
