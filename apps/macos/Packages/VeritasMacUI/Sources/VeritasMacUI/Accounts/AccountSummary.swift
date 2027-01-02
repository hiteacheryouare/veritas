import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// An account's figures and its interest (design/layouts.md §23). A loan leads with what is
/// owed; any other account that can earn interest has its rate beside the balance.
struct AccountSummary: View {
	let balance: Int64?
	let cleared: Int64?
	let uncleared: Int64?
	let filtered: Int64?
	let format: MoneyFormat
	/// Off-budget loans wait for what is owed instead of showing the signed balance first.
	let isLoan: Bool
	let interest: AccountInterestModel
	var cards: AccountCards?
	/// The day the loan was paid off, while nothing is owed on it (CEL-1).
	var paidOffOn: String?
	/// When its last bill was postmarked, for the visit that saw it.
	var postmarked: Date?
	var name = ""
	let open: (InterestDestination) -> Void
	let showRates: () -> Void
	let addRate: () -> Void
	let moveOffBudget: () -> Void
	@State private var rate: RateEditorModel?
	@Environment(\.colorSchemeContrast) private var contrast

	private var words: InterestWords { interest.words }

	var body: some View {
		if let loan = interest.loan {
			summary(owed(loan), supporting: [including(loan), filteredFigure, rateFigure].compactMap(\.self))
		} else if isLoan, interest.interest == nil, !interest.hasFailed {
			summary(SummaryFigure(id: "register.owed", label: InterestWords.balanceOwed, value: .loading), supporting: [])
		} else {
			summary(
				SummaryFigure(id: "register.balance", label: "Balance", value: balance.map { .figure(format.currency($0)) } ?? .loading),
				supporting: [filteredFigure, clearedFigure, unclearedFigure, filtered == nil ? rateFigure : nil]
			)
		}
	}

	private func summary(_ lead: SummaryFigure, supporting: [SummaryFigure?]) -> some View {
		PageSummary(
			lead.label, .lead(lead, supporting: supporting.compactMap(\.self), context: paidOffOn == nil ? nil : LoanPayoffWords.paidOff),
			trailing: bill ?? cards.map { AnyView($0) }, trailingNeedsRoom: bill != nil
		) {
			if let context = interest.context {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
					Text(context)
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
					Button(InterestWords.change) { open(.loanDetails(.asIs)) }
						.buttonStyle(.accentLink)
						.fixedSize()
						.disabled(interest.isReadOnly)
						.accessibilityIdentifier("interest.change")
				}
				.font(.text(.body))
				.containerIdentifier("interest.context")
			}
			if !facts.isEmpty {
				Details(.account, identifier: "register.details") {
					Grid(alignment: .leading, horizontalSpacing: Spacing.s5, verticalSpacing: Spacing.s2) {
						ForEach(facts, id: \.title) { fact in
							GridRow {
								Text(fact.title).foregroundStyle(.textSecondary)
								Text(fact.value)
							}
							.accessibilityElement(children: .combine)
						}
					}
					.font(.text(.body))
					.padding(.horizontal, Spacing.s2)
				}
			}
		}
	}

	private var bill: AnyView? {
		guard let paidOffOn, let postmarked else { return nil }
		return AnyView(PlayedOnce(from: postmarked, length: PaidOffBill.length) {
			PaidOffBill(name: name, words: LoanPayoffWords.postmark, date: LoanPayoffWords.day(paidOffOn), time: $0)
		}
		// Hangs over the lines under the figures, which are short and lead.
		.padding(.bottom, -Spacing.s8))
	}

	// MARK: Figures

	private func owed(_ loan: LoanInterest) -> SummaryFigure {
		if let overpaid = loan.overpaid {
			return SummaryFigure(id: "register.owed", label: InterestWords.overpaid, value: .figure(format.currency(overpaid)))
		}
		return SummaryFigure(id: "register.owed", label: InterestWords.balanceOwed, value: .figure(format.currency(loan.owed)))
	}

	private func including(_ loan: LoanInterest) -> SummaryFigure? {
		guard let amount = loan.withInterest else { return nil }
		return SummaryFigure(
			id: "register.withInterest", label: InterestWords.includingInterest, value: .figure(format.amount(amount), qualifier: InterestWords.about),
			color: contrast == .increased ? .textPrimary : .textSecondary, spoken: "\(words.about(amount)), \(InterestWords.spokenEstimate)"
		)
	}

	private var filteredFigure: SummaryFigure? {
		filtered.map { SummaryFigure(id: "register.filteredBalance", label: "Filtered balance", value: .figure(format.amount($0))) }
	}

	private var clearedFigure: SummaryFigure {
		SummaryFigure(id: "register.cleared", label: InterestWords.cleared, value: cleared.map { .figure(format.amount($0)) } ?? .loading, help: ("Cleared", "The balance counting only transactions marked cleared, the ones that have already posted at your bank."))
	}

	private var unclearedFigure: SummaryFigure {
		SummaryFigure(id: "register.uncleared", label: InterestWords.uncleared, value: uncleared.map { .figure(format.amount($0)) } ?? .loading)
	}

	private var rateFigure: SummaryFigure? {
		guard let found = interest.interest else { return nil }
		let id = "register.rate", label = InterestWords.interestRate
		if let rate = found.rate {
			var figure = SummaryFigure(
				id: id, label: label, value: .figure(words.rate(rate.rateE8, rate.basis)),
				note: rate.rateE8 == 0 ? found.nextRate.flatMap(words.nextRate) : nil, spoken: words.spokenRate(rate.rateE8, rate.basis)
			)
			if !found.isOn, !isClosed(found) { figure.note = InterestWords.isOff }
			if interest.editsRate, !isClosed(found) {
				figure.action = { self.rate = interest.rateEditor() }
				figure.popover = popover
			}
			return figure
		}
		if let finding = found.finding {
			guard !interest.isReadOnly else { return nil }
			return SummaryFigure(id: id, label: label, value: .link(InterestWords.findItNow), note: finding.isDue ? nil : words.askAgain(on: finding.askOn), action: { open(.findRate) })
		}
		if found.home == .budgetLoan, !interest.isReadOnly {
			return SummaryFigure(id: id, label: label, value: .link(InterestWords.moveOffBudget), action: moveOffBudget)
		}
		guard interest.offersRateInPlace, !interest.isReadOnly else { return nil }
		return SummaryFigure(id: id, label: label, value: .link(InterestWords.addRate), action: addRate)
	}

	/// The core offers a closed account nothing, but keeps its last rate.
	private func isClosed(_ found: AccountInterest) -> Bool { found.home == .none }

	private var popover: (isPresented: Binding<Bool>, content: () -> AnyView) {
		(Binding(get: { rate != nil }, set: { if !$0 { rate = nil } }), {
			AnyView(Group {
				if let rate {
					RatePopover(model: rate, allRates: { self.rate = nil; showRates() }) { self.rate = nil }
				}
			})
		})
	}

	// MARK: Details

	private struct Fact {
		let title: String
		let value: String
	}

	private var facts: [Fact] {
		var facts: [Fact] = []
		if let form = interest.interest?.savings, form.hasRate, interest.interest?.isOn == true {
			facts.append(Fact(title: InterestWords.arrives, value: InterestWords.arrives(day: form.interestDay, form.interest.arrives)))
			facts.append(Fact(title: InterestWords.onInterestDay, value: InterestWords.posting(form.interest.posting)))
			if let comparison = interest.interest?.comparison, let compared = words.compared(comparison) {
				facts.append(Fact(title: InterestWords.estimate(comparison), value: compared))
			}
		}
		if let loan = interest.loan {
			if let not = loan.notPaying, interest.isGrowing || not.added != 0 {
				facts.append(Fact(title: words.addedSince(not.since), value: format.amount(not.added)))
				facts.append(Fact(title: InterestWords.onAddedInterest, value: words.charged(not.chargedOnAdded)))
			}
			if let cleared { facts.append(Fact(title: InterestWords.cleared, value: format.amount(cleared))) }
			if let uncleared { facts.append(Fact(title: InterestWords.uncleared, value: format.amount(uncleared))) }
		}
		return facts
	}
}
