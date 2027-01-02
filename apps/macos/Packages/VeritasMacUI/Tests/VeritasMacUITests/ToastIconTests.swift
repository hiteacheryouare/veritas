import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

struct ToastIconTests {
	@Test func cardNewsSaysWhetherTheCardCameOrWent() {
		#expect(CardNews(step: 1, kind: .broughtBack, message: "").icon == .added)
		#expect(CardNews(step: 1, kind: .leftTheWallet, message: "").icon == .removed)
	}

	@Test func interestNewsSaysWhatItDid() {
		let entries = InterestAdded(entries: 1, months: 1, month: nil, unpaidOn: [])
		#expect(InterestNews(step: 1, effect: .added(entries)).icon == .added)
		#expect(InterestNews(step: 1, effect: .changed(entries)).icon == .changed)
		#expect(InterestNews(step: 1, effect: .movedUnpaid(to: "2027-01-01")).icon == .moved)
	}

	@Test(arguments: [
		("budget.set", ToastIcon.changed), ("budget.move", .budgetMoved), ("goal.create", .added), ("goal.update", .changed),
		("transaction.categorize", .changed), ("rule.create", .added), ("something.new", .done),
	]) func anApprovedSuggestionSaysWhatItDid(op: String, icon: ToastIcon) {
		#expect(ToastIcon.approved(op) == icon)
	}
}
