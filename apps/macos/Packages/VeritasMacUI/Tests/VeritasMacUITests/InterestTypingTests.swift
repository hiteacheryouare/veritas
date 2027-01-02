import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Interest's windows that put the keys in a text field. A text field brings up the system's input
/// methods, which can stop a process that other window tests share, so these run in their own.
@MainActor
@Suite(.serialized, .processGlobals)
struct InterestTypingTests {
	private typealias Press = ConfirmButtonPressTests

	@Observable final class Seen {
		var isDone = false
		var added: InterestAnswers.Added?
	}

	private func amountPopover(_ workspace: WorkspaceModel, seen: Seen) async throws -> TakeoverWindow {
		let model = await InterestScreens.page(workspace, "savings")
		let entry = try #require(model.waiting.first)
		return TakeoverWindow(size: CGSize(width: 500, height: 400)) {
			InterestAmountPopover(entry: entry, answers: model.answers, close: { seen.isDone = true }) { seen.added = $0 }
		}
	}

	@Test func escInTheAmountPopoverAddsNothing() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			let seen = Seen()
			let window = try await amountPopover(workspace, seen: seen)
			defer { window.close() }
			_ = try await Press.enabled("interest.amount.confirm", in: window)
			await window.press(.escape)
			#expect(await window.until { seen.isDone })
			#expect(await InterestScreens.page(workspace, "savings").waiting.count == 1)
		}
	}

	@Test func zeroInTheAmountPopoverPointsToSkip() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			let window = try await amountPopover(workspace, seen: Seen())
			defer { window.close() }
			_ = try await Press.enabled("interest.amount.confirm", in: window)
			try await window.focusAmountField()
			try await window.selectAllAndType("0")
			#expect(await window.until { Press.spoken(in: window.host).contains(InterestWords.skipInstead) })
			let add = try await Press.find("interest.amount.confirm", in: window)
			#expect(!Press.isEnabled(add))
		}
	}

	@Test func returnSavesARate() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			let editor = await InterestScreens.page(workspace, "savings").rateEditor()
			let seen = Seen()
			let window = TakeoverWindow(size: CGSize(width: 500, height: 400)) { RatePopover(model: editor, allRates: {}) { seen.isDone = true } }
			defer { window.close() }
			try await window.waitForTextFocus()
			try await window.selectAllAndType("120")
			await window.press(.return)
			#expect(await window.until { editor.problem == "Enter a rate from 0% to 100%." }, "\(editor.problem ?? "")")
			#expect(!seen.isDone, "a rate we can't take keeps it open")
			try await window.selectAllAndType("4.15")
			await window.press(.return)
			#expect(await window.until { seen.isDone }, "\(editor.problem ?? "")")
		}
	}

	@Test func returnAsksOnceAboutALoansRateAboveAHundred() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let editor = await InterestScreens.page(workspace, "carloan").rateEditor()
				let seen = Seen()
				let window = TakeoverWindow(size: CGSize(width: 500, height: 500)) { RatePopover(model: editor, allRates: {}) { seen.isDone = true } }
				defer { window.close() }
				try await window.waitForTextFocus()
				try await window.selectAllAndType("425")
				await clock.press(.return, in: window)
				_ = try await Press.find("rate.warning", in: window)
				await clock.pressAgain(.return, in: window)
				#expect(!seen.isDone, "nobody has read the question yet")

				clock.moveOn()
				try await window.selectAllAndType("430")
				#expect(await window.until { Press.element("rate.warning", in: window.host) == nil }, "it was about the rate typed before")
				await clock.press(.return, in: window)
				_ = try await Press.find("rate.warning", in: window)
				#expect(!seen.isDone, "another rate is asked about again")
				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { seen.isDone }, "\(editor.problem ?? "")")
			}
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
			let scroll = try #require(window.scrollViews().max { $0.frame.height < $1.frame.height })
			try #require(await window.until(10) { (scroll.documentView?.frame.height ?? 0) > scroll.contentSize.height + 1 }, "the smallest window can't show all of it")
			await window.settle(0.5)
			// The rate is at the top of the form, and the refusal comes in under all of it.
			let field = try #require(TakeoverWindow.textField(in: scroll) { $0.stringValue == model.rateText })
			let isSeen = { scroll.convert(scroll.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(field.convert(field.bounds, to: nil)) }
			let isTypedIn = { (window.window.firstResponder as? NSTextView)?.delegate === field }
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
				try #require(isTypedIn(), "another window took the keys, so nothing here is being typed in")
				#expect(isSeen(), "the field stays in view on day \(day)")
			}
			#expect(scroll.contentView.bounds.minY > 0, "it still scrolls towards the refusal")
		}
	}

	@Test func theRowsRateOpensWhereItIs() async throws {
		try await InterestScreens.on {
			let model = await InterestScreens.page(try await InterestScreens.workspace(.waiting), "savings")
			let window = TakeoverWindow { AccountNeedsYou(model: model, open: { _ in }).padding(Spacing.s5) }
			defer { window.close() }
			let facts = try await Press.find("interest.savings.2026-10-31.facts", in: window)
			let actions = facts.perform(NSSelectorFromString("accessibilityCustomActions"))?.takeUnretainedValue() as? [NSAccessibilityCustomAction] ?? []
			let change = try #require(actions.first { $0.name == InterestWords.changeRate })
			_ = change.handler?() ?? change.target.map { ($0 as AnyObject).perform(change.selector, with: change) != nil }
			try #require(await window.until { !Press.popovers(of: window).isEmpty }, "the action opens a popover")
			#expect(await window.until { Press.inPopover("rate.value", of: window) != nil }, "the popover is the rate's")
		}
	}

	@Test func findPutsTheKeysInSearch() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.many)
			let window = TakeoverWindow(size: InterestScreens.smallest) { AccountRegisterScreen(workspace: workspace, accountID: "savings") }
			defer { window.close() }
			_ = try await Press.find("interest.needsYou", in: window)
			window.window.makeFirstResponder(nil)
			await window.settle(0.3)
			try #require(!(window.window.firstResponder is NSText), "nothing is being typed in yet")
			workspace.isFindShown = true
			#expect(await window.until { window.window.firstResponder is NSText }, "⌘F goes to the search field")
			#expect(!workspace.isFindShown)
		}
	}

	@Test func reconcilingAsksAboutInterestBeforeTheStatement() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.waiting)
			let interest = await InterestScreens.page(workspace, "savings")
			let window = TakeoverWindow {
				ReconcileBar(model: ReconcileModel(workspace: workspace, accountID: "savings"), format: workspace.format, updateValue: nil, interest: interest) {}
					.task(id: workspace.changeCount) { await interest.load() }
			}
			defer { window.close() }
			_ = try await Press.find("interest.savings.2026-10-31.add", in: window)
			#expect(Press.element("reconcile.finish", in: window.host) == nil)
			try await Press.press("interest.savings.2026-10-31.skip", in: window)
			_ = try await Press.find("reconcile.finish", in: window)
			#expect(Press.element("interest.savings.2026-10-31.add", in: window.host) == nil)
		}
	}

	/// Both dialogs fill themselves in after they open, which isn't an edit.
	@Test func aClickOutsideClosesADialogNobodyTouched() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notPaying)
			let details = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
			let finding = FindRateModel(workspace: workspace, accountID: "savings", accountName: "Savings", isLoan: false, balance: 842_000, finding: nil)
			let dialogs: [(name: String, isReady: () -> Bool, touch: () -> Void, view: () -> AnyView)] = [
				("Loan Details", { details.form != nil }, { details.lender = "Lakeside Bank" }, { AnyView(LoanDetailsSheet(model: details) {}) }),
				("Find the rate", { finding.isReady }, { finding.askOn = finding.askOn.addingTimeInterval(86_400 * 3) }, {
					AnyView(FindRateSheet(model: finding, chooseEnvelope: { _ in }, showRegister: {}))
				})
			]
			for dialog in dialogs {
				for isTouched in [false, true] {
					let window = TakeoverWindow { PresentedOnce(size: .small) { dialog.view() } }
					defer { window.close() }
					try #require(await window.until { dialog.isReady() && !window.center.entries.isEmpty }, "\(dialog.name) opens")
					await window.settle(0.8)
					if isTouched {
						dialog.touch()
						await window.settle(0.3)
					}
					window.center.closeFromOutside(try #require(window.center.entries.last))
					if isTouched {
						#expect(await !window.until(1) { window.center.entries.isEmpty }, "\(dialog.name) stays with a change in it")
					} else {
						#expect(await window.until(10) { window.center.entries.isEmpty }, "\(dialog.name) closes")
					}
				}
			}
		}
	}

	// MARK: Adding a loan

	private struct Adding: View {
		let model: AccountsModel
		@State private var isAdding = true

		var body: some View {
			Color.clear.newAccountSheet(isPresented: $isAdding, model: model, kind: .personalLoan)
		}
	}

	/// New Account with a loan typed into it, and the ids of the accounts there were.
	private func addingALoan(rate: String?) async throws -> (window: TakeoverWindow, model: AccountsModel, before: Set<String>) {
		let model = AccountsModel(workspace: try await InterestScreens.workspace(.plain))
		await model.load()
		let window = TakeoverWindow { Adding(model: model) }
		_ = try await Press.find("newAccount.add", in: window)
		try await window.waitForTextFocus()
		try await window.type("Boat loan")
		if let rate {
			_ = try await Press.find("loan.rate", in: window)
			// The rate is the first field with nothing in it.
			try await window.focusField("")
			try await window.type(rate)
		}
		return (window, model, Set(model.open.map(\.id)))
	}

	private func added(to before: Set<String>, _ model: AccountsModel) async throws -> [AccountDetail] {
		await model.load()
		return model.open.filter { !before.contains($0.id) }
	}

	@Test func aLoanAddedWithARateOpensLoanDetailsOnce() async throws {
		try await InterestScreens.on {
			for key in [TakeoverWindow.Key.escape, .return] {
				let (window, model, before) = try await addingALoan(rate: "6.5")
				defer { window.close() }
				_ = try await Press.enabled("newAccount.add", in: window)
				await window.press(.return)
				_ = try await Press.enabled("loan.save", in: window)
				#expect(await window.until { Press.element("newAccount.add", in: window.host) == nil })
				#expect(window.center.entries.count == 1, "Loan details took New Account's place")
				#expect(await window.until { (window.window.firstResponder as? NSTextView)?.delegate is FocusingTextField }, "the payment has the keys: \(String(describing: window.window.firstResponder))")
				let loans = try await added(to: before, model)
				#expect(loans.map(\.name) == ["Boat loan"])

				await window.press(key)

				#expect(await window.until { window.center.entries.isEmpty }, "\(key) reaches Loan details")
				#expect(await !window.until(1) { !window.center.entries.isEmpty }, "it opens only once")
				#expect(try await added(to: before, model).map(\.id) == loans.map(\.id), "\(key) leaves the loan there")
			}
		}
	}

	/// Add Account shows its spinner for a moment once it has one, and Loan details waits for that too.
	@Test func loanDetailsNeverOpensOverNewAccountWhenAddingIsSlow() async throws {
		try await InterestScreens.on {
			let (window, model, _) = try await addingALoan(rate: "6.5")
			defer { window.close() }
			let (finish, finishes) = AsyncStream.makeStream(of: Void.self)
			_ = await model.workspace.report { ($0 as? StubSession)?.beforeAccountAdded = { for await _ in finish { break } } }
			_ = try await Press.enabled("newAccount.add", in: window)
			try #require(window.keyDown(.return))
			try #require(await window.until { Press.element("newAccount.add", in: window.host).map(Press.isEnabled) == false }, "the spinner is there")
			finishes.yield()
			var most = 0
			#expect(await window.until {
				most = max(most, window.center.entries.count)
				return Press.element("loan.save", in: window.host) != nil
			})
			#expect(most == 1 && window.center.entries.count == 1, "Loan details took New Account's place")
		}
	}

	@Test func aLoanAddedWithoutARateOpensNothing() async throws {
		try await InterestScreens.on {
			let (window, model, before) = try await addingALoan(rate: nil)
			defer { window.close() }
			_ = try await Press.enabled("newAccount.add", in: window)
			await window.press(.return)
			#expect(await window.until { window.center.entries.isEmpty })
			#expect(await !window.until(1) { !window.center.entries.isEmpty })
			#expect(try await added(to: before, model).count == 1)
		}
	}

	/// Return still reaches New Account while it fades out.
	@Test func pressingAddTwiceAddsOneLoan() async throws {
		try await InterestScreens.on {
			let (window, model, before) = try await addingALoan(rate: "6.5")
			defer { window.close() }
			try await Press.press("newAccount.add", times: 2, in: window)
			_ = try await Press.enabled("loan.save", in: window)
			#expect(try await added(to: before, model).count == 1)
		}
	}

	/// Return as it reaches Loan details: pressed again, or still held.
	@Test func theReturnThatAddsALoanNeverSavesItsDetails() async throws {
		try await InterestScreens.on {
			let clock = OpeningPress.clock, start = ProcessInfo.processInfo.systemUptime
			defer { OpeningPress.clock = clock }
			for isHeld in [false, true] {
				OpeningPress.clock = { start }
				let (window, _, _) = try await addingALoan(rate: "6.5")
				defer { window.close() }
				_ = try await Press.enabled("newAccount.add", in: window)
				try #require(window.keyDown(.return, at: start))
				#expect(await window.until {
					window.keyDown(.return, isRepeat: isHeld, at: start)
					return Press.element("loan.save", in: window.host).map(Press.isEnabled) == true
				})
				let later = isHeld ? start + 5 : start
				OpeningPress.clock = { later }
				for _ in 0..<5 {
					window.keyDown(.return, isRepeat: isHeld, at: later)
					await window.settle(0.1)
				}
				#expect(window.center.entries.count == 1, "\(isHeld ? "a held" : "a second") Return leaves Loan details open")

				OpeningPress.clock = { start + 10 }
				window.keyDown(.return, at: start + 10)
				#expect(await window.until { window.center.entries.isEmpty }, "a Return of its own saves")
			}
		}
	}

	@Observable final class Opened {
		var isAdding = true
	}

	private struct Reopening: View {
		let model: AccountsModel
		@Bindable var opened: Opened

		var body: some View {
			Color.clear.newAccountSheet(isPresented: $opened.isAdding, model: model)
		}
	}

	/// The last one is still fading out, with its name in it and Add turned off.
	@Test func newAccountOpenedAgainRightAfterAddingStartsOver() async throws {
		try await InterestScreens.on {
			let model = AccountsModel(workspace: try await InterestScreens.workspace(.plain)), opened = Opened()
			await model.load()
			let before = Set(model.open.map(\.id))
			let window = TakeoverWindow { Reopening(model: model, opened: opened) }
			defer { window.close() }
			for name in ["Rainy day", "Travel"] {
				try await window.waitForTextFocus()
				try await window.type(name)
				_ = try await Press.enabled("newAccount.add", in: window)
				try #require(window.keyDown(.return))
				try #require(await window.until { !opened.isAdding }, "\(name) is added")
				guard name == "Rainy day" else { break }
				opened.isAdding = true
				await window.settle(0.8)
				#expect(window.center.entries.count == 1)
				#expect(TakeoverWindow.textField(in: window.host) { $0.stringValue == name } == nil, "it opens empty")
			}
			#expect(try await added(to: before, model).map(\.name).sorted() == ["Rainy day", "Travel"])
		}
	}

	@Test func newAccountStaysWhileItsLoanIsAddedAndOpensNothingWhenSomeoneTriedToLeave() async throws {
		try await InterestScreens.on {
			let (window, model, before) = try await addingALoan(rate: "6.5")
			defer { window.close() }
			let (finish, finishes) = AsyncStream.makeStream(of: Void.self)
			_ = await model.workspace.report { ($0 as? StubSession)?.beforeAccountAdded = { for await _ in finish { break } } }
			_ = try await Press.enabled("newAccount.add", in: window)
			try #require(window.keyDown(.return))
			await window.settle(0.6)
			window.keyDown(.escape)
			await window.settle(0.6)
			#expect(window.center.entries.count == 1 && Press.element("newAccount.add", in: window.host) != nil, "it stays while the loan is being added")

			finishes.yield()
			#expect(await window.until { window.center.entries.isEmpty }, "and closes once it's there")
			#expect(await !window.until(1) { !window.center.entries.isEmpty }, "nothing opens after it")
			#expect(try await added(to: before, model).map(\.name) == ["Boat loan"])
		}
	}

	/// The press is still being checked, so leaving takes it back.
	@Test func leavingNewAccountBeforeItStartsAddingAddsNothing() async throws {
		try await InterestScreens.on {
			for leave in ["escape", "closeTop"] {
				let (window, model, before) = try await addingALoan(rate: "6.5")
				defer { window.close() }
				let steps = model.workspace.stepCount
				_ = try await Press.enabled("newAccount.add", in: window)
				try #require(window.keyDown(.return))
				if leave == "escape" { try #require(window.keyDown(.escape)) } else { window.center.closeTop() }
				#expect(await window.until { window.center.entries.isEmpty }, "\(leave) closes it")
				#expect(await !window.until(1) { !window.center.entries.isEmpty })
				#expect(model.workspace.stepCount == steps, "\(leave) adds nothing")
				#expect(try await added(to: before, model).isEmpty)
			}
		}
	}

	/// Every interest dialog keeps its title and buttons in the smallest window.
	@Test func aDialogStaysInTheSmallestWindow() async throws {
		typealias Real = TakeoverRealFitTests
		try await InterestScreens.on {
			let size = WorkspaceWindow.minimumSize
			for dialog in try await InterestScreens.takeovers() {
				let frame = Real.Frame()
				let window = TakeoverWindow(size: size) { Real.Presented(frame: frame, size: dialog.size) { dialog.view } }
				defer { window.close() }
				#expect(await window.until(10) { frame.rect.height > 0 })
				await window.settle(0.3)
				let misfit = Real.misfit(dialog.name, frame, dialog.size, in: size)
				#expect(misfit == nil, "\(misfit ?? "")")
			}
		}
	}
}
