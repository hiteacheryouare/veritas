import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Where an answer on an account's page needs more than a click.
enum InterestDestination: Equatable {
	case loanDetails(LoanDetailsModel.Opening)
	case findRate
	case split(LoanWholePayment)
}

/// An account's Needs you: interest that waits, oldest first, then the questions only a person can answer.
struct AccountNeedsYou: View {
	let model: AccountInterestModel
	let open: (InterestDestination) -> Void
	/// Nothing is left to answer, so the keys go on to the table.
	var finished: () -> Void = {}
	@FocusState private var focused: String?
	@State private var answersWidth: CGFloat = 0
	@State private var showsAllWaiting = false
	@State private var showsAllRevised = false
	/// Whether the keys were here when what's being asked was chosen. A dialog over the page takes them.
	@State private var hadKeys = false
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var words: InterestWords { model.words }
	private var answers: InterestAnswers { model.answers }
	private var problem: String? { answers.problems[model.accountID] }

	var body: some View {
		content
			.takeover(item: Binding(get: { answers.review }, set: { answers.review = $0 }), size: .medium) { review in
				InterestChangesSheet(review: review) {
					Task {
						await answers.reviewed()
						if hadKeys { moveOn() }
					}
				}
			}
			.takeoverConfirm(
				item: Binding(get: { answers.keeping }, set: { answers.keeping = $0 }), title: words.asksToKeepWhole, message: words.keepingWhole, ignoresOpeningPress: true
			) { asked in
				ConfirmButton(InterestWords.addInterest) {
					Task { if await answers.keepWhole(asked), hadKeys { moveOn() } }
				}
				.accessibilityIdentifier("interest.keepWhole.confirm")
			}
	}

	@ViewBuilder private var content: some View {
		if model.hasFailed {
			GroupedRows {
				NeedsRow(title: InterestWords.failed(model.failure), line: "", identifier: "interest.failed", tile: .failed) {
					Button(InterestWords.tryAgain) { Task { await model.load() } }
						.accessibilityIdentifier("interest.tryAgain")
				}
			}
			.padding(.top, Spacing.s4 - Spacing.s3)
			.motionTransition(.reveal)
		} else if model.needsAnswer, let interest = model.interest {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionHeader(BillWords.needsYou) {
					if let all = model.canAddAll {
						Button(InterestWords.addAll(all.entries)) { addAll(all) }
							.buttonStyle(.ghost)
							.controlSize(.small)
							.focused($focused, equals: "all")
							.disabled(!answers.canAnswer)
							.accessibilityIdentifier("interest.addAll")
					}
				}
				.padding(.leading, Spacing.s1)
				.revealsWhenFocused("interest.needsYou.header")
				GroupedRows {
					Divided { rows(interest) }
				}
			}
			.motion(.settle, value: interest.waiting.map(\.id))
			.motion(.settle, value: [showsAllWaiting, showsAllRevised])
			.motionTransition(.reveal)
			.containerIdentifier("interest.needsYou")
		}
	}

	@ViewBuilder private func rows(_ interest: AccountInterest) -> some View {
		ForEach(interest.waitingRows(all: showsAllWaiting), id: \.id) { row in
			switch row {
			case .entry(let entry): waiting(entry, in: interest)
			case .rest(let hidden): rest(hidden, before: interest.waiting.first)
			}
		}
		ForEach(interest.revisedRows(all: showsAllRevised), id: \.id) { row in
			switch row {
			case .entry(let revision): revised(revision)
			case .rest(let hidden): rest(hidden)
			}
		}
		questions(interest)
	}

	private func rest(_ hidden: InterestHidden, before first: InterestEntry?) -> some View {
		NeedsRow(
			title: InterestWords.title(hidden), line: words.line(hidden), identifier: "interest.hidden", amount: words.amount(hidden.total), spoken: words.spoken(hidden),
			answersWidth: $answersWidth, hasAnswers: false
		) {
			showButton(hidden.count, id: "interest.hidden", then: first?.id) { showsAllWaiting = true }
		}
	}

	private func rest(_ hidden: InterestHiddenRevisions) -> some View {
		NeedsRow(title: InterestWords.title(hidden), line: words.line(hidden), identifier: "interest.hiddenRevised") {
			showButton(hidden.count, id: "interest.hiddenRevised", then: hidden.ends.first.map { "revised.\($0)" }) { showsAllRevised = true }
		}
	}

	/// The button goes with its row, so the keys move to an answer once the new rows are in the window.
	private func showButton(_ count: UInt32, id: String, then next: String?, _ show: @escaping () -> Void) -> some View {
		Button(InterestWords.show(count)) {
			let hadKeys = focused != nil
			show()
			if hadKeys { Task { @MainActor in focused = next } }
		}
		.focused($focused, equals: id)
		.accessibilityIdentifier("\(id).show")
	}

	private func waiting(_ entry: InterestEntry, in interest: AccountInterest) -> some View {
		InterestEntryRow(entry: entry, earlier: earlier(than: entry, in: interest), answers: answers, focus: $focused, addsItself: model.addsItself, answersWidth: $answersWidth, answered: { hadKeys in
			if hadKeys { moveOn() }
		})
	}

	@ViewBuilder private func questions(_ interest: AccountInterest) -> some View {
		if let finding = interest.finding, finding.isDue {
			NeedsRow(title: InterestWords.whatsTheBalance, line: words.was(finding.last), identifier: "interest.finding") {
				Button(InterestWords.enterBalance) { open(.findRate) }
					.focused($focused, equals: "finding")
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("interest.enterBalance")
			}
		}
		if let question = interest.loan?.question { self.question(question) }
		if let whole = interest.loan?.wholePayment { wholePayment(whole) }
	}

	private func earlier(than entry: InterestEntry, in interest: AccountInterest) -> InterestEntry? {
		guard let index = interest.waiting.firstIndex(where: { $0.id == entry.id }), index > 0 else { return nil }
		return interest.waiting[index - 1]
	}

	private func revised(_ revision: InterestRevision) -> some View {
		NeedsRow(title: words.revised(revision), line: "", identifier: "interest.revised.\(revision.end)", problem: interestProblem) {
			Group {
				Button(words.keep(revision.recorded)) { run { await answers.keep(revision, in: model.accountID) } }
					.focused($focused, equals: "revised.\(revision.end)")
					.accessibilityIdentifier("interest.revised.keep")
				Button(words.use(revision.now)) { run { await answers.useNew(revision, in: model.accountID) } }
					.focused($focused, equals: "revised.\(revision.end).use")
					.accessibilityIdentifier("interest.revised.use")
			}
			.disabled(!answers.canAnswer)
		}
	}

	/// The first waiting row shows the account's problem when there is one.
	private var interestProblem: String? { model.waiting.isEmpty ? problem : nil }

	private func question(_ question: LoanQuestion) -> some View {
		NeedsRow(title: InterestWords.title(question), line: words.line(question), identifier: "interest.question", problem: interestProblem) {
			Group {
				switch question {
				case .stillPaying:
					Button(InterestWords.yesStillPaying) { run { await answers.stillPaying(model.accountID) } }
						.focused($focused, equals: "question")
						.accessibilityIdentifier("interest.stillPaying")
					Button(InterestWords.notRightNowMenu) { open(.loanDetails(.notPaying)) }
						.accessibilityIdentifier("interest.notRightNow")
				case .payingAgain(let date, _):
					Button(InterestWords.justThisOnce) { run { await answers.justThisOnce(model.accountID) } }
						.focused($focused, equals: "question")
						.accessibilityIdentifier("interest.justThisOnce")
					Button(InterestWords.yesMenu) { open(.loanDetails(.payingAgain(date: date))) }
						.accessibilityIdentifier("interest.payingAgain")
				}
			}
			.disabled(!answers.canAnswer)
		}
	}

	private func wholePayment(_ whole: LoanWholePayment) -> some View {
		NeedsRow(title: words.title(whole), line: words.line(whole), identifier: "interest.whole", problem: interestProblem, endsInMenu: true) {
			Button(InterestWords.splitPaymentMenu) { open(.split(whole)) }
				.focused($focused, equals: "whole")
				.disabled(!answers.canAnswer)
				.accessibilityIdentifier("interest.split")
			MoreMenu("More for \(words.title(whole))", identifier: "interest.whole.more") {
				Button(words.addFrom(whole)) {
					hadKeys = focused != nil
					Task { await answers.askToKeepWhole(whole, in: model.accountID) }
				}
				.disabled(!answers.canAnswer)
			}
			.labelStyle(.iconOnly)
			.focused($focused, equals: "whole.more")
		}
	}

	private func addAll(_ all: InterestAdded) {
		guard !NSEvent.isRepeatClick() else { return }
		let hadKeys = focused != nil
		Task {
			guard let added = await answers.addAll(in: model.accountID, count: all) else { return }
			toasts?.offerUndo(added, in: model.workspace)
			if hadKeys { moveOn() }
		}
	}

	/// The keys go to the first answer left, or on to the table.
	private func moveOn() {
		guard model.needsAnswer, let interest = model.interest else { return finished() }
		focused = interest.waiting.first?.id ?? interest.revised.first.map { "revised.\($0.end)" }
			?? (interest.finding?.isDue == true ? "finding" : interest.loan?.question != nil ? "question" : "whole")
	}

	private func run(_ answer: @escaping () async -> Bool) {
		guard !NSEvent.isRepeatClick() else { return }
		let hadKeys = focused != nil
		Task { if await answer(), hadKeys { moveOn() } }
	}
}
