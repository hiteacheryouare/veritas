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

	@Test(.enabled(if: NSApplication.shared.isFullKeyboardAccessEnabled, "the Mac's keyboard navigation setting is off"))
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

	@Test(.enabled(if: NSApplication.shared.isFullKeyboardAccessEnabled, "the Mac's keyboard navigation setting is off"))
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
			#expect(Set(actions).isSuperset(of: [InterestWords.add, InterestWords.skip, InterestWords.edit, InterestWords.alwaysAdd]), "\(actions)")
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

	// MARK: Its own figure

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

	// MARK: Reconciling and closing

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

	// MARK: The page and the sidebar

	@Test func aLoansPageReadsWhatIsOwed() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.notPaying)
			let owed = try #require(await InterestScreens.page(workspace, "carloan").loan?.owed)
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "carloan") }
			defer { window.close() }
			let lead = try await spoken("register.owed", in: window)
			#expect(lead.contains(InterestWords.balanceOwed) && lead.contains(workspace.format.currency(owed)), "\(lead)")
			#expect(try await spoken("register.withInterest", in: window).hasSuffix(InterestWords.spokenEstimate))
			#expect(Press.spoken(in: window.host).contains(InterestWords.addingInterest))
			let balance = try #require(workspace.overview?.accounts.first { $0.id == "carloan" }?.balance)
			#expect(balance == -owed, "the sidebar keeps the signed balance")
		}
	}

	@Test func anOverpaidLoanSaysSoAndShowsNoInterest() async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(.overpaid)
			let window = TakeoverWindow(size: CGSize(width: 1_000, height: 760)) { AccountRegisterScreen(workspace: workspace, accountID: "carloan") }
			defer { window.close() }
			let lead = try await spoken("register.owed", in: window)
			#expect(lead.contains(InterestWords.overpaid) && lead.contains(workspace.format.currency(5_000)), "\(lead)")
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
			for (scene, count) in [(.plain, 0), (.waiting, 1), (.several, 3), (.payingAgain, 0)] as [(StubInterest.Scene, UInt32)] {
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
