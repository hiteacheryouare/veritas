import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Interest answered by keys and as VoiceOver presses it, and what VoiceOver reads.
@MainActor
@Suite(.serialized, .processGlobals)
struct InterestKeysAndSpeechTests {
	typealias Press = ConfirmButtonPressTests

	private struct Needs: View {
		let model: AccountInterestModel
		var open: (InterestDestination) -> Void = { _ in }
		var finished: () -> Void = {}

		var body: some View {
			AccountNeedsYou(model: model, open: open, finished: finished)
				.task(id: model.workspace.changeCount) { await model.load() }
				.padding(Spacing.s5)
		}
	}

	@Observable final class Seen {
		var destinations: [InterestDestination] = []
		var isDone = false
		var added: InterestAnswers.Added?
	}

	/// What VoiceOver says for a summary figure. One still loading has the same identifier and no value, so this waits for the value.
	private func figure(_ identifier: String, in window: TakeoverWindow) async throws -> (label: String?, value: String) {
		func text(_ name: String, of element: NSObject) -> String? {
			let selector = NSSelectorFromString(name)
			guard element.responds(to: selector) else { return nil }
			return element.perform(selector)?.takeUnretainedValue() as? String
		}
		for _ in 0..<50 {
			let element = try await Press.find(identifier, in: window)
			if let value = text("accessibilityValue", of: element), !value.isEmpty { return (text("accessibilityLabel", of: element), value) }
			await window.settle(0.1)
		}
		throw NoFigure(identifier: identifier)
	}

	private struct NoFigure: Error { let identifier: String }

	private func spoken(_ identifier: String, in window: TakeoverWindow) async throws -> String {
		Press.spoken(in: try await Press.find(identifier, in: window)).joined(separator: " | ")
	}

	// MARK: What waits

	@Test func eachMonthReadsWhatItIsAndWhichComesFirst() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.several)
			let model = await InterestScreens.page(workspace, "savings")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }

			#expect(try await spoken("interest.savings.2026-08-31.facts", in: window) == "August's interest, about 31.02, 4.40 percent APY, August 1 to 31")
			#expect(try await spoken("interest.savings.2026-09-30.facts", in: window) == "September's interest, about 30.11, 4.40 percent APY, September 1 to 30, after August's")
			#expect(Press.element("interest.savings.2026-08-31.add", in: window.host) != nil)
			#expect(Press.element("interest.savings.2026-09-30.add", in: window.host) == nil, "only the oldest has answers")
		}
	}

	@Test func answeringTheOldestBringsUpTheNext() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.several)
			let model = await InterestScreens.page(workspace, "savings")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }

			try await Press.press("interest.savings.2026-08-31.skip", in: window)
			#expect(await window.until { model.waiting.first?.end == "2026-09-30" })
			try await Press.press("interest.savings.2026-09-30.add", in: window)
			#expect(await window.until { model.waiting.first?.end == "2026-10-31" })
			try await Press.press("interest.savings.2026-10-31.add", in: window)
			#expect(await window.until { !model.needsAnswer && Press.element("interest.needsYou", in: window.host) == nil }, "Needs you goes when nothing is left")
		}
	}

	/// The month after a typed figure can be answered only once the typed figure is, and each by its own name.
	@Test func unpaidInterestIsAnsweredBeforeTheMonthAfterIt() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.unpaidWaiting)
			let model = await InterestScreens.page(workspace, "carloan")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }
			let typed = "interest.carloan.2026-10-12.unpaid", october = "interest.carloan.2026-10-31"

			#expect(try await spoken("\(typed).facts", in: window) == "Unpaid interest on Oct 12, 90.00, Brings the loan's unpaid interest up to what you entered")
			#expect(try await spoken("\(october).facts", in: window) == "October's interest, about 37.96, 7.25 percent, October 12 to 31, after the unpaid interest on Oct 12")
			#expect(Press.element("\(october).add", in: window.host) == nil, "only the oldest has answers")
			try await Press.press("\(typed).add", in: window)
			#expect(await window.until { model.waiting.map(\.end) == ["2026-10-31"] })
			try await Press.press("\(october).add", in: window)
			#expect(await window.until { !model.needsAnswer })
		}
	}

	@Test(.enabled("the Mac's keyboard navigation setting is off") { await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled } })
	func theKeysGoToTheNextAddAndThenOn() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.several)
			let model = await InterestScreens.page(workspace, "savings")
			let seen = Seen()
			let window = TakeoverWindow { Needs(model: model, finished: { seen.isDone = true }) }
			defer { window.close() }
			_ = try await Press.enabled("interest.savings.2026-08-31.add", in: window)
			let ends = model.waiting.map(\.end)
			for _ in 0..<12 where !isFocused("interest.savings.\(ends[0]).add", in: window) {
				window.window.selectNextKeyView(nil)
				await window.settle(0.1)
			}
			try #require(isFocused("interest.savings.\(ends[0]).add", in: window), "Tab reaches Add")

			for (index, end) in ends.enumerated() {
				await window.pressNow(.space)
				#expect(await window.until { !model.waiting.contains { $0.end == end } }, "Space adds \(end)")
				if index + 1 < ends.count {
					#expect(await window.until(5) { isFocused("interest.savings.\(ends[index + 1]).add", in: window) }, "the next Add has the keys")
				}
			}
			#expect(await window.until { seen.isDone }, "the last answer hands the keys to the table")
		}
	}

	private func isFocused(_ identifier: String, in window: TakeoverWindow) -> Bool {
		guard let button = Press.element(identifier, in: window.host), button.responds(to: NSSelectorFromString("isAccessibilityFocused")) else { return false }
		return button.value(forKey: "accessibilityFocused") as? Bool == true
	}

	@Test(.enabled("the Mac's keyboard navigation setting is off") { await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled } })
	func skippingByKeysAlsoMovesOn() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.several), "savings")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }
			_ = try await Press.enabled("interest.savings.2026-08-31.skip", in: window)
			for _ in 0..<12 where !isFocused("interest.savings.2026-08-31.skip", in: window) {
				window.window.selectNextKeyView(nil)
				await window.settle(0.1)
			}
			await window.pressNow(.space)
			#expect(await window.until { model.waiting.first?.end == "2026-09-30" })
			#expect(await window.until(5) { isFocused("interest.savings.2026-09-30.add", in: window) })
		}
	}

	@Test func theRowItselfOffersItsAnswersToVoiceOver() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.several), "savings")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }
			let facts = try await Press.find("interest.savings.2026-08-31.facts", in: window)
			let actions = (facts.perform(NSSelectorFromString("accessibilityCustomActions"))?.takeUnretainedValue() as? [NSAccessibilityCustomAction] ?? []).map(\.name)
			#expect(Set(actions).isSuperset(of: [InterestWords.add, InterestWords.skip, InterestWords.edit, InterestWords.alwaysAdd, InterestWords.changeRate]), "\(actions)")
		}
	}

	@Test func theMonthsLeftOutAreShownWhenAskedFor() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.many), "savings")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }
			let rest = try #require(model.interest?.hidden)
			#expect(try await spoken("interest.hidden.facts", in: window) == model.words.spoken(rest))
			#expect(Press.element("interest.savings.2026-08-31.facts", in: window.host) == nil)
			try await Press.press("interest.hidden.show", in: window)
			_ = try await Press.find("interest.savings.2026-10-31.facts", in: window)
			#expect(Press.element("interest.hidden.facts", in: window.host) == nil)
		}
	}

	@Test func aRowThatSpansAChangeNamesBothRates() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.twoRates), "savings")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }
			#expect(try await spoken("interest.savings.2026-10-31.facts", in: window) == "October's interest, about 31.23, 4.40 percent APY to Oct 14, then 4.15 percent APY")
		}
	}

	@Test func accountsNamesTheTransactionItAsksAbout() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.mayBeThere)
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountsScreen(workspace: workspace, model: accounts) }
			defer { window.close() }
			let facts = try await spoken("interest.savings.2026-10-31.facts", in: window)
			#expect(facts.contains("Harbor Credit Union, 31.10"), "\(facts)")
		}
	}

	// MARK: Questions

	@Test func aLoansQuestionsOpenWhatAnswersThem() async throws {
		try await InterestScreens.on {
			for (scene, button, destination) in [
				(.stillPaying, "interest.notRightNow", .loanDetails(.notPaying)), (.payingAgain, "interest.payingAgain", .loanDetails(.payingAgain(date: "2026-11-05")))
			] as [(StubInterest.Scene, String, InterestDestination)] {
				let model = await InterestScreens.page(try await InterestScreens.workspace(scene), "carloan")
				let seen = Seen()
				let window = TakeoverWindow { Needs(model: model, open: { seen.destinations.append($0) }) }
				defer { window.close() }
				try await Press.press(button, in: window)
				#expect(await window.until { seen.destinations == [destination] }, "\(scene): \(seen.destinations)")
			}
		}
	}

	@Test func payingAgainIsAskedOnce() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.payingAgain), "carloan")
			let window = TakeoverWindow { Needs(model: model) }
			defer { window.close() }
			let asked = try await spoken("interest.question.facts", in: window)
			#expect(asked.hasPrefix("Are you paying this loan again?, Paid 412.00 on Nov 5"), "\(asked)")
			try await Press.press("interest.justThisOnce", in: window)
			#expect(await window.until { model.loan?.question == nil && !model.needsAnswer })
		}
	}

	@Test func aPaymentKeptWholeOffersToSplitIt() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.whole), "carloan")
			let whole = try #require(model.loan?.wholePayment)
			let seen = Seen()
			let window = TakeoverWindow { Needs(model: model, open: { seen.destinations.append($0) }) }
			defer { window.close() }
			let facts = try await spoken("interest.whole.facts", in: window)
			#expect(facts.contains(model.words.title(whole)) && facts.contains("80.20"), "\(facts)")
			try await Press.press("interest.split", in: window)
			#expect(await window.until { seen.destinations == [.split(whole)] })
		}
	}

	// MARK: Paying a loan

	/// Return must never book interest that's in the balance already (INT-4.1e).
	@Test func returnPutsInterestAlreadyAddedUnderPrincipal() async throws {
		try await InterestScreens.on {
			let (workspace, pay) = try await InterestScreens.moveCountedTwice()
			let owed = try await InterestScreens.detail(workspace, "carloan").total
			let window = TakeoverWindow { PresentedOnce(size: .medium) { MoveMoneySheet(model: pay) } }
			defer { window.close() }
			_ = try await Press.enabled("moveMoney.useOurs", in: window)
			#expect(try await spoken("moveMoney.useOurs", in: window).contains("Use 0.00"))
			#expect(try await spoken("moveMoney.keepTyped", in: window).contains("Keep 100.00"))

			await window.press(.return)

			#expect(await window.until { window.center.entries.isEmpty }, "Return saves and closes")
			#expect(pay.previewedInterest == 0 && pay.loan?.principal == 10_000)
			#expect(try await InterestScreens.detail(workspace, "carloan").total == owed + 10_000)
		}
	}

	/// The same for a bill that pays the loan, whose Mark Paid gives way to the two answers.
	@Test func returnMarksABillPaidWithOnlyTheInterestThatIsNew() async throws {
		try await InterestScreens.on {
			let (model, pay) = try await InterestScreens.billCountedTwice(later: [LaterInterest(date: "2026-11-05", interest: 5_000)])
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillPaySheet(pay: pay, model: model) } }
			defer { window.close() }
			_ = try await Press.enabled("bill.car.pay.useNew", in: window)
			#expect(try await spoken("bill.car.pay.useNew", in: window).contains("Use 0.00"))
			#expect(try await spoken("bill.car.pay.keepTyped", in: window).contains("Keep 60.00"))
			#expect(Press.element("bill.car.pay.confirm", in: window.host) == nil)
			#expect(Press.spoken(in: window.host).contains { $0.contains("The payment on Nov 5 already has 50.00 of interest.") })

			await window.press(.return)

			#expect(await window.until { window.center.entries.isEmpty }, "Return saves and closes")
			#expect(pay.lines.first { $0.value.part == .interest }?.value.amount == 0, "none of it was saved as interest")
		}
	}

	@Test func twoLoansAreAnsweredTogether() async throws {
		try await InterestScreens.on {
			let (model, pay) = try await InterestScreens.billCountedTwice(onTwoLoans: true)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillPaySheet(pay: pay, model: model) } }
			defer { window.close() }
			_ = try await Press.enabled("bill.car.pay.useNew", in: window)
			#expect(try await spoken("bill.car.pay.useNew", in: window).contains("Use New Interest for Both"))
			#expect(try await spoken("bill.car.pay.keepTyped", in: window).contains("Keep Both as Typed"))
			let loans = pay.countedTwice.map(\.loanAccountId)
			try #require(loans.count == 2 && loans.first == "carloan")
			for loan in loans { _ = try await Press.find("bill.car.pay.warning.\(loan)", in: window) }
			#expect(try await spoken("bill.car.pay.budget", in: window).contains("Budget each loan's principal in Car loan payment and Mortgage"))
		}
	}

	/// Two answers put two amounts in the envelope, so the checkbox names neither.
	@Test func theCheckboxNamesThePrincipalOnlyWhereTheAnswersDiffer() async throws {
		try await InterestScreens.on {
			let (model, pay) = try await InterestScreens.billCountedTwice(onTwoLoans: true)
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillPaySheet(pay: pay, model: model) } }
			defer { window.close() }
			let mortgage = try #require(pay.sections.last?.lines.first { $0.value.part == .interest }?.field)
			mortgage.type("0")
			#expect(await window.until { pay.countedTwice.count == 1 })
			#expect(await window.until { pay.isCurrent && pay.principalToBudget.map(\.amount) == [nil, 19_000] }, "\(pay.principalToBudget)")
			await window.settle(0.3)
			#expect(try await spoken("bill.car.pay.budget", in: window).contains("Budget the principal in Car loan payment and 190.00 in Mortgage"))
		}
	}

	@Test func aPaymentTypedAsAllInterestStillOffersToBudgetThePrincipal() async throws {
		try await InterestScreens.on {
			let (model, pay) = try await InterestScreens.billCountedTwice()
			let window = TakeoverWindow { PresentedOnce(size: .medium) { BillPaySheet(pay: pay, model: model) } }
			defer { window.close() }
			let interest = try #require(pay.lines.first { $0.value.part == .interest }?.field)
			interest.type("412.00")
			#expect(await window.until { pay.isCurrent && pay.preview?.funding.contains { $0.asked > 0 } == false }, "all of it is interest")
			#expect(try await spoken("bill.car.pay.budget", in: window).contains("Budget the principal in Car loan payment"))
		}
	}

	// MARK: What a small window shows

	/// Whether all of an element is inside the dialog's scrolling part.
	private func isInView(_ identifier: String, in window: TakeoverWindow) async throws -> Bool {
		let element = try #require(try await Press.find(identifier, in: window) as? any NSAccessibilityElementProtocol)
		let frame = window.window.convertFromScreen(element.accessibilityFrame())
		let scroll = try dialogScroll(window)
		return scroll.convert(scroll.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(frame)
	}

	private func dialogScroll(_ window: TakeoverWindow) throws -> NSScrollView {
		try #require(window.scrollViews().max { $0.frame.height < $1.frame.height }, "the dialog's body is a scroll view")
	}

	private func scrolls(_ window: TakeoverWindow) throws -> Bool {
		let scroll = try dialogScroll(window)
		return (scroll.documentView?.frame.height ?? 0) > scroll.contentSize.height + 1
	}

	private func comesIntoView(_ identifier: String, in window: TakeoverWindow) async throws -> Bool {
		for _ in 0..<50 {
			if try await isInView(identifier, in: window) { return true }
			await window.settle(0.1)
		}
		return false
	}

	/// Return answers the warning, so nobody should have to scroll to find it.
	@Test func moveMoneyScrollsToAWarningOnlyWhenItAppears() async throws {
		try await InterestScreens.on {
			let (_, pay) = try await InterestScreens.moveCountedTwice()
			pay.interest.type("")
			await pay.refreshPreview()
			try #require(pay.countedTwice == nil)
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .medium) { MoveMoneySheet(model: pay) } }
			defer { window.close() }
			_ = try await Press.find("moveMoney.principal", in: window)
			await window.settle(0.5)
			let scroll = try dialogScroll(window)
			let top = scroll.contentView.bounds.origin

			pay.interest.type("100.00")
			_ = try await Press.find("moveMoney.useOurs", in: window)
			#expect(try await comesIntoView("moveMoney.countedTwice", in: window))
			try #require(try scrolls(window), "the smallest window can't show all of it")

			// The sheet can still be moving, which would undo this.
			for _ in 0..<20 where try await isInView("moveMoney.countedTwice", in: window) {
				await window.settle(0.3)
				scroll.contentView.scroll(to: top)
				scroll.reflectScrolledClipView(scroll.contentView)
				await window.settle(0.3)
			}
			try #require(try await !isInView("moveMoney.countedTwice", in: window), "the warning is below the fold")
			pay.interest.type("90.00")
			#expect(await window.until { pay.previewedInterest == 9_000 })
			await window.settle(0.6)
			#expect(try await !isInView("moveMoney.countedTwice", in: window), "a changed figure leaves the sheet where it is")
		}
	}

	@Test func markPaidScrollsToTheSecondLoansWarning() async throws {
		try await InterestScreens.on {
			let (model, pay) = try await InterestScreens.billCountedTwice(onTwoLoans: true)
			let mortgage = try #require(pay.sections.last), interest = try #require(mortgage.lines.first { $0.value.part == .interest }?.field)
			interest.type("0")
			await pay.refresh()
			try #require(pay.countedTwice.map(\.loanAccountId) == ["carloan"])
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .medium) { BillPaySheet(pay: pay, model: model) } }
			defer { window.close() }
			_ = try await Press.enabled("bill.car.pay.useNew", in: window)
			await window.settle(0.5)
			try #require(try scrolls(window), "the smallest window can't show all of it")
			interest.type("40.00")
			#expect(try await comesIntoView("bill.car.pay.warning.\(mortgage.id)", in: window))
		}
	}

	/// A refusal can come and go with each figure typed, and what's typed has to stay in sight.
	@Test func aRefusalNeverScrollsTheFieldBeingTypedInOutOfView() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notCharged)
			_ = await workspace.report { ($0 as? StubSession)?.interestStore.isOctoberCleared = true }
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
			defer { window.close() }
			try await Press.press("loan.more", in: window)
			_ = try await Press.find("loan.day", in: window)
			await window.settle(0.5)
			try #require(try scrolls(window), "the smallest window can't show all of it")
			let scroll = try dialogScroll(window)
			// The rate is at the top of the form, and the refusal comes in under all of it.
			let field = try #require(TakeoverWindow.textField(in: scroll) { $0.stringValue == model.rateText })
			let isSeen = { scroll.convert(scroll.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(field.convert(field.bounds, to: nil)) }
			try await window.focusField(model.rateText)
			scroll.contentView.scroll(to: .zero)
			scroll.reflectScrolledClipView(scroll.contentView)
			try await window.type("1")
			try #require(isSeen(), "the field starts in view")

			for day: UInt8 in [20, 12, 20] {
				model.paymentDay = day
				let isRefused = day == 20
				#expect(await window.until { (Press.element("loan.problem", in: window.host) != nil) == isRefused })
				await window.settle(0.8)
				if isRefused {
					let document = try #require(scroll.documentView)
					let refusalEnd = document.frame.height - Spacing.s5
					try #require(refusalEnd - field.convert(field.bounds, to: document).minY > scroll.contentSize.height, "the field and the refusal can't both be in view")
				}
				#expect(isSeen(), "the field stays in view on day \(day)")
			}
			#expect(scroll.contentView.bounds.minY > 0, "it still scrolls towards the refusal")
		}
	}

	@Test func aRefusalInLoanDetailsScrollsIntoViewAndTurnsSaveOff() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notPaying)
			_ = await workspace.report { ($0 as? StubSession)?.interestStore.isOctoberCleared = true }
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
			defer { window.close() }
			#expect(try await Press.isEnabled(Press.enabled("loan.save", in: window)))
			try await Press.press("loan.more", in: window)
			_ = try await Press.find("loan.day", in: window)
			await window.settle(0.5)
			try #require(try scrolls(window), "the smallest window can't show all of it")
			model.paymentDay = 20
			#expect(try await comesIntoView("loan.problem", in: window))
			#expect(await window.until { Press.element("loan.save", in: window.host).map(Press.isEnabled) == false })
			#expect(Press.element("loan.note", in: window.host) == nil, "nothing is added when it can't be saved")
			model.paymentDay = 12
			#expect(await window.until { Press.element("loan.save", in: window.host).map(Press.isEnabled) == true })
		}
	}

	/// The reason goes under the date it's about, and stays readable when its row is closed again.
	@Test func aRefusedLastPaymentSaysWhyUnderIt() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.plain)
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
			defer { window.close() }
			try #require(try await Press.isEnabled(Press.enabled("loan.save", in: window)))
			let shows = { (id: String) in Press.element(id, in: window.host) != nil }
			let opened = model.lastPayment
			model.lastPayment = CivilDate.date("2026-09-30")
			#expect(try await comesIntoView("loan.lastPayment.problem", in: window), "More Options opens for it")
			#expect(!shows("loan.problem"), "it's said once")
			#expect(await window.until { Press.element("loan.save", in: window.host).map(Press.isEnabled) == false })
			try await Press.press("loan.more", in: window)
			#expect(await window.until { shows("loan.problem") && !shows("loan.lastPayment.problem") })
			model.lastPayment = opened
			#expect(await window.until { !shows("loan.problem") && Press.element("loan.save", in: window.host).map(Press.isEnabled) == true })
		}
	}

	@Test func taxDetailsSayWhatIsEstimatedOffBudget() async throws {
		try await InterestScreens.on {
			for (scene, isEstimated) in [(StubInterest.Scene.several, true), (.waiting, false)] {
				let workspace = try await InterestScreens.workspace(scene)
				let model = TaxSummaryModel(workspace: workspace, thisYear: 2026)
				await model.load()
				let window = TakeoverWindow(size: CGSize(width: 900, height: 900)) { TaxScreen(workspace: workspace, model: model).environment(\.experienceLevel, .experienced) }
				defer { window.close() }
				// Until something is found, the window says nothing at all.
				_ = try await Press.find("tax.waiting.show", in: window)
				#expect(Press.spoken(in: window.host).contains { $0.contains("31.23 of the interest off budget is estimated.") } == isEstimated, "\(scene)")
			}
		}
	}

	/// A change that can't be made says why before anyone presses Save.
	@Test func aClearedRowIsReadBeforeSaving() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notPaying)
			_ = await workspace.report { ($0 as? StubSession)?.interestStore.isOctoberCleared = true }
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			let window = TakeoverWindow { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
			defer { window.close() }
			_ = try await Press.find("loan.save", in: window)
			#expect(!Press.spoken(in: window.host).contains { $0.contains("is cleared") })
			model.paymentDay = 20
			#expect(await window.until { Press.spoken(in: window.host).contains { $0.contains("The interest added on Oct 31 is cleared") } })
		}
	}

	// MARK: What a change does to interest already there

	/// A loan's details with a new payment day, which takes October's interest out.
	private static func changedDetails() async throws -> LoanDetailsModel {
		let model = LoanDetailsModel(workspace: try await InterestScreens.workspace(.notPaying), accountID: "carloan", accountName: "Car loan")
		await model.load()
		model.paymentDay = 20
		await model.refreshPreview()
		try #require(model.hasChanges)
		return model
	}

	@Test func theChangesAreReadBeforeLoanDetailsSaves() async throws {
		try await InterestScreens.on {
			let model = try await Self.changedDetails(), workspace = model.workspace
			try await PinnedClock.hold { clock in
				let window = TakeoverWindow { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
				defer { window.close() }
				_ = try await Press.enabled("loan.save", in: window)
				let steps = workspace.stepCount
				clock.moveOn()
				await clock.press(.return, in: window)
				_ = try await Press.find("changes.save", in: window)
				#expect(Press.spoken(in: window.host).contains("October 31, 2026, 50.20"))
				await clock.pressAgain(.return, in: window)
				#expect(window.center.entries.count == 2 && workspace.stepCount == steps, "the key that opened it doesn't save it")

				clock.moveOn()
				await clock.press(.escape, in: window)
				#expect(await window.until { window.center.entries.count == 1 })
				await clock.pressAgain(.escape, in: window)
				#expect(window.center.entries.count == 1 && model.paymentDay == 20, "Back keeps what was typed")

				clock.moveOn()
				await clock.press(.return, in: window)
				_ = try await Press.find("changes.save", in: window)
				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty })
				#expect(workspace.stepCount == steps + 1)
			}
		}
	}

	@Test func theKeysScrollALongListOfChanges() async throws {
		try await InterestScreens.on {
			let many = try #require(InterestScreens.reviews.first { $0.name == "many" })
			let review = InterestReview(workspace: try await InterestScreens.workspace(.plain), command: .stillPaying(accountId: "carloan"), way: many.way, accountName: "Car loan", changes: many.changes)
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .medium) { InterestChangesSheet(review: review) {} } }
			defer { window.close() }
			_ = try await Press.find("changes.save", in: window)
			await window.settle(0.5)
			try #require(try scrolls(window))
			let scroll = try dialogScroll(window)
			let top = { scroll.contentView.bounds.minY }
			await window.press(.down)
			#expect(await window.until(10) { top() > 0 })
			let line = top()
			await window.press(.pageDown)
			#expect(await window.until(10) { top() > line * 2 })
			await window.press(.end)
			#expect(await window.until(10) { abs(top() + scroll.contentView.bounds.height - (scroll.documentView?.frame.height ?? 0)) < 2 })
			await window.press(.home)
			#expect(await window.until(10) { top() < 1 })
		}
	}

	/// An edited stretch comes back from the list with the dates typed into it.
	@Test func backFromTheChangesGoesOnWithTheStretch() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notPaying)
			let model = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
			await model.load()
			let stretch = try #require(model.rates?.stretches.first)
			let editor = model.edit(stretch)
			editor.from = try #require(CivilDate.date("2026-03-01"))
			#expect(await model.save(editor), "its popover closes")
			#expect(model.review?.way == .save)
			let back = try #require(model.takeReviewed())
			#expect(CivilDate.text(back.from) == "2026-03-01")
			#expect(model.takeReviewed() == nil)
		}
	}

	@Test func aLowerUnpaidFigureIsPointedOutOnceBeforeSaving() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.plain)
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			model.unpaid.type("50.00")
			await model.refreshPreview()
			#expect(model.unpaidLower == nil, "they may still be typing")
			#expect(!(await model.save()) && model.unpaidLower == 649)
			#expect(await model.save(), "saving is never blocked: \(model.problem ?? "")")
		}
	}

	/// The register's entry has the person's own amount and is cleared, so the figure they first typed is only pointed out and any other is refused.
	@Test func aHigherUnpaidFigureIsPointedOutOnceBeforeSaving() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.unpaidBooked)
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			model.unpaid.type("50.00")
			#expect(!(await model.save()) && model.unpaidWarning == nil)
			#expect(model.problem?.contains("is cleared, so this figure can't change it") == true, "\(model.problem ?? "")")
			model.unpaid.type("90.00")
			await model.refreshPreview()
			#expect(model.unpaidWarning == nil, "they may still be typing")
			#expect(!(await model.save()) && model.unpaidShort == LoanUnpaidShort(amount: 1_200, entryDate: "2026-10-12"))
			#expect(await model.save(), "saving is never blocked: \(model.problem ?? "")")
		}
	}

	/// It opens on what the loan has, so there is nothing to point out until they type something else.
	@Test func aReopenedFigureIsPointedOutOnlyWhileItDiffers() async throws {
		try await InterestScreens.on {
			for (scene, opened) in [(.plain, "56.49"), (.unpaidWaiting, "90.00"), (.unpaidPartlyPaid, "0.00"), (.unpaidChanged, "95.00"), (.unpaidBooked, "78.00")] as [(StubInterest.Scene, String)] {
				let workspace = try await InterestScreens.workspace(scene)
				let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
				await model.load()
				#expect(model.unpaid.text == opened && model.unpaidWarning == nil, "\(scene) \(model.unpaid.text)")
				model.unpaid.type("90.00")
				await model.settleUnpaid()
				#expect(model.unpaidShort?.amount == (scene == .unpaidBooked ? 1_200 : nil) && model.unpaidLower == nil, "\(scene)")
				model.unpaid.type("50.00")
				await model.settleUnpaid()
				#expect(model.unpaidLower == (scene == .plain ? 649 : nil) && model.unpaidShort == nil, "\(scene): a typed entry follows the figure, and a cleared one refuses it")
				model.unpaid.type(opened)
				await model.settleUnpaid()
				#expect(model.unpaidWarning == nil, "\(scene): it's what the loan has again")
			}
		}
	}

	@Test func aHighRateAndALowerFigureTakeOneMoreSaveTogether() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notCharged)
			let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			await model.load()
			model.isPaying = true
			model.rateText = "425"
			model.unpaid.type("50.00")
			#expect(!(await model.save()) && model.rateWarning != nil && model.unpaidLower == 649, "both show at once")
			#expect(model.review == nil, "nothing goes on until they're read")
			#expect(!(await model.save()) && model.review != nil, "the next Save goes on to what it changes: \(model.problem ?? "")")
		}
	}

	@Test func aFoundRateAboveAHundredIsAskedAboutBeforeItIsUsed() async throws {
		try await InterestScreens.on {
			for (isLoan, asks) in [(true, true), (false, false)] {
				let workspace = try await InterestScreens.workspace(.balanceDue)
				_ = await workspace.report { session in
					let store = (session as? StubSession)?.interestStore
					store?.found = FoundInterestRate(rateE8: 142_500_000, basis: .interestRate, method: nil, isHigh: true)
					store?.listed = nil
				}
				let finding = await InterestScreens.page(workspace, "savings").interest?.finding
				let model = FindRateModel(workspace: workspace, accountID: isLoan ? "carloan" : "savings", accountName: "Account", isLoan: isLoan, balance: 842_000, finding: finding)
				model.balance.type("8,451.23")
				await model.workOut()
				#expect(model.rateWarning == nil)
				if asks { #expect(!(await model.use()) && model.rateWarning == "142.50% is more than 100% a year. Check both balances, and if they're right, go ahead.") }
				#expect(await model.use(), "\(model.problem ?? "")")
			}
		}
	}

	// MARK: Reconciling and closing

	@Test func returnClosesNothingWhileInterestWaits() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let savings = try #require(accounts.account("savings"))
			let window = TakeoverWindow { PresentedOnce(size: .small) { CloseAccountSheet(model: accounts, account: savings, workspace: workspace, destination: "checking") } }
			defer { window.close() }
			_ = try await Press.find("interest.savings.2026-10-31.add", in: window)
			await window.settle(0.3)
			await window.pressNow(.return)
			await window.settle(0.3)
			#expect(window.center.entries.count == 1 && accounts.account("savings")?.closed == false)

			try await Press.press("interest.savings.2026-10-31.skip", in: window)
			_ = try await Press.enabled("closeAccount.close", in: window)
			await window.press(.return)
			#expect(await window.until { window.center.entries.isEmpty })
			await accounts.load()
			#expect(accounts.account("savings")?.closed == true)
		}
	}

	// MARK: The page and the sidebar

	@Test func aLoansPageReadsWhatIsOwed() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notPaying)
			let loan = try #require(await InterestScreens.page(workspace, "carloan").loan)
			let withInterest = try #require(loan.withInterest)
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "carloan") }
			defer { window.close() }
			let lead = try await figure("register.owed", in: window)
			#expect(lead == (InterestWords.balanceOwed, workspace.format.currency(loan.owed)), "\(lead)")
			let estimate = try await figure("register.withInterest", in: window)
			#expect(estimate == (InterestWords.includingInterest, "about \(workspace.format.amount(withInterest)), estimate"), "\(estimate)")
			#expect(Press.spoken(in: window.host).contains(InterestWords.addingInterest))
			let balance = try #require(workspace.overview?.accounts.first { $0.id == "carloan" }?.balance)
			#expect(balance == -loan.owed, "the sidebar keeps the signed balance")
		}
	}

	/// A loan that stopped charging interest still owes what built up before (INT-4.3).
	@Test func aLoanAtZeroShowsInterestThatIsStillUnpaid() async throws {
		try await InterestScreens.on {
			for (scene, isUnpaid) in [(StubInterest.Scene.stopped, true), (.notCharged, false)] {
				let workspace = try await InterestScreens.workspace(scene)
				let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "carloan") }
				defer { window.close() }
				let rate = try await figure("register.rate", in: window)
				#expect(rate.1.hasPrefix("0"), "\(scene): \(rate)")
				if isUnpaid {
					let amount = try #require(await InterestScreens.page(workspace, "carloan").loan?.withInterest)
					let estimate = try await figure("register.withInterest", in: window)
					#expect(estimate == (InterestWords.includingInterest, "about \(workspace.format.amount(amount)), estimate"), "\(estimate)")
				} else {
					#expect(Press.element("register.withInterest", in: window.host) == nil, "\(scene): nothing is unpaid")
				}
			}
		}
	}

	@Test func aReadOnlyBudgetOffersNoRate() async throws {
		try await InterestScreens.on {
			for scene in [StubInterest.Scene.finding, .plain] {
				let offer = scene == .plain ? InterestWords.addRate : InterestWords.findItNow
				for readOnly in [nil, ReadOnlyKind.openElsewhere] {
					let workspace = try await InterestScreens.workspace(scene, readOnly: readOnly)
					let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "savings") }
					defer { window.close() }
					_ = try await Press.find("register.cleared", in: window)
					if readOnly == nil {
						#expect(await window.until { Press.spoken(in: window.host).contains { $0.contains(offer) } }, "\(scene) offers it")
					} else {
						await window.settle(0.8)
						#expect(!Press.spoken(in: window.host).contains { $0.contains(offer) }, "\(scene) has nothing to press")
					}
				}
			}
		}
	}

	/// The budget changes nothing on interest day, so the page hears of it from the workspace.
	@Test func aPageLeftOpenPastInterestDayShowsWhatWaits() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.zero)
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "savings") }
			defer { window.close() }
			_ = try await Press.find("register.rate", in: window)
			#expect(Press.element("interest.needsYou", in: window.host) == nil)
			let changes = workspace.changeCount
			_ = await workspace.report { ($0 as? StubSession)?.interestStore.scene = .waiting }
			await workspace.refresh()
			_ = try await Press.find("interest.savings.2026-10-31.add", in: window)
			#expect(workspace.changeCount == changes, "nothing in the budget changed")
		}
	}

	@Test func turningInterestOnShowsTheEnvelopeItStillNeeds() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.off)
			let form = SavingsInterestForm(
				interest: SavingsInterest(isOn: false, posting: .askMe, arrives: .everyMonth, compounds: .everyDay, lastArrived: nil, categoryId: nil, rate: nil),
				interestDay: 31, hasRate: true
			)
			let model = SavingsInterestModel(workspace: workspace, accountID: "savings", accountName: "Savings", form: form, isOnBudget: true)
			let window = TakeoverWindow { PresentedOnce(size: .small) { SavingsInterestSheet(model: model) {} } }
			defer { window.close() }
			_ = try await Press.find("savings.save", in: window)
			#expect(Press.element("savings.goesTo", in: window.host) == nil, "More Options starts closed")
			model.isOn = true
			_ = try await Press.find("savings.goesTo", in: window)
			let save = try await Press.find("savings.save", in: window)
			#expect(!Press.isEnabled(save), "it waits for an envelope")
		}
	}

	@Test func anOverpaidLoanSaysSoAndShowsNoInterest() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.overpaid)
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "carloan") }
			defer { window.close() }
			let lead = try await figure("register.owed", in: window)
			#expect(lead == (InterestWords.overpaid, workspace.format.currency(5_000)), "\(lead)")
			#expect(Press.element("register.withInterest", in: window.host) == nil)
		}
	}

	@Test func accountsSaysSoWhenWhatWaitsCantBeRead() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.failing)
			#expect(workspace.interestFailed && workspace.interest == nil)
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountsScreen(workspace: workspace, model: accounts) }
			defer { window.close() }
			let facts = try await spoken("accounts.interest.failed.facts", in: window)
			#expect(facts.hasPrefix(LoadWords.partTitle), "\(facts)")
			_ = try await Press.enabled("accounts.interest.tryAgain", in: window)
		}
	}

	@Test func theSidebarCountsWhatWaits() async throws {
		try await InterestScreens.on {
			for (scene, count) in [(.plain, 0), (.waiting, 1), (.several, 3), (.payingAgain, 0), (.unpaidWaiting, 2)] as [(StubInterest.Scene, UInt32)] {
				let workspace = try await InterestScreens.workspace(scene)
				#expect(workspace.interest?.waiting == count, "\(scene)")
			}
		}
	}
}

/// Adding interest to a real budget says so, and Undo takes it back.
@MainActor
@Suite(.serialized, .processGlobals)
struct InterestUndoToastTests {
	typealias Press = ConfirmButtonPressTests

	@Test func undoTakesBackAddedInterest() async throws {
		try await withAllFeaturesBudget { workspace in
			let savings = try await openSavings(in: workspace)
			let model = AccountInterestModel(workspace: workspace, accountID: savings)
			await model.load()
			let entry = try #require(model.waiting.first, "a month waits: \(String(describing: model.failure))")
			let add = "interest.\(entry.id).add"
			let toasts = ToastCenter.held()
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) {
				AccountRegisterScreen(workspace: workspace, accountID: savings).environment(toasts)
			}
			defer { window.close() }

			try await Press.press(add, in: window)

			#expect(await window.until { toasts.current?.message == InterestWords.added(entry.end) }, "\(String(describing: toasts.current))")
			#expect(await window.until { Press.element(add, in: window.host) == nil }, "the page still asks")
			await toasts.undoCurrent()
			#expect(await window.until { Press.element(add, in: window.host) != nil }, "it waits again")
		}
	}

	/// Savings at 4.40% APY whose interest last came two months ago.
	private func openSavings(in workspace: WorkspaceModel) async throws -> String {
		let accounts = AccountsModel(workspace: workspace)
		await accounts.load()
		let now = AppClock.shared.now
		let opened = try #require(Calendar.current.date(byAdding: .day, value: -75, to: now))
		try await AppClock.$override.withValue(AppClock(day: CivilDate.text(opened))) {
			try #require(await accounts.create(name: "Rainy day", kind: .savings, startingBalance: 1_000_000))
		}
		let savings = try #require(accounts.list?.accounts.first { $0.name == "Rainy day" })
		let interest = try #require(await workspace.report { try await $0.accountInterest(savings.id, today: WorkspaceModel.today()) })
		let form = try #require(interest.savings)
		let settings = SavingsInterestModel(workspace: workspace, accountID: savings.id, accountName: savings.name, form: form, isOnBudget: !savings.offBudget)
		await settings.load()
		settings.rateText = "4.40"
		settings.lastArrived = try #require(Calendar.current.date(byAdding: .day, value: -65, to: now))
		if settings.needsEnvelope { settings.categoryID = settings.envelopes.flatMap(\.envelopes).first?.id }
		try #require(await settings.save(), "\(settings.problem ?? "no reason given")")
		return savings.id
	}
}
