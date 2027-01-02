import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The right half of onboarding (design/layouts.md §2): the brand lockup on
/// hello, the lesson's board during the lesson, and otherwise the budget the
/// answers are building, drawn at real size and cropped, never scaled. It
/// never takes clicks, except the lesson, which is played here.
struct OnboardingPreviewPane: View {
	let flow: OnboardingFlow
	let isCovered: Bool

	var body: some View {
		ZStack {
			switch flow.step {
			case .hello:
				brand
			case .source:
				SourcePreview(source: flow.source)
			case .lesson:
				LessonBoardView(lesson: flow.lesson)
					.previewInset()
			default:
				BudgetPreview(flow: flow)
					.previewInset()
					.allowsHitTesting(false)
			}
		}
		.motion(.fast, value: flow.step == .hello)
	}

	/// The lockup is in the question, so the art here is the coin alone.
	private var brand: some View {
		ZStack {
			Color.brand
				.ignoresSafeArea()
				.backgroundExtensionEffect()
			CoinMark()
				.fill(.textOnBrand)
				.frame(width: Self.coinSize, height: Self.coinSize)
				.opacity(isCovered ? 0 : 1)
				.motion(.sheet, value: isCovered)
				.accessibilityHidden(true)
		}
		.environment(\.colorScheme, .dark)
	}

	private static let coinSize: CGFloat = 220
}

/// A budget being built, from the answers so far. Before the budget exists it
/// shows only what was typed, read by the core; once it exists, the core's own
/// accounts, envelopes and To Budget.
private struct BudgetPreview: View {
	let flow: OnboardingFlow

	var body: some View {
		HStack(spacing: 0) {
			PreviewSidebar(flow: flow)
				.frame(width: Size.sidebar)
				.frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
				.background(Color.surfaceSidebar)
			Rectangle()
				.fill(Color.separator)
				.frame(width: 1)
			PreviewMain(flow: flow)
				.frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
				.background(Color.surfaceWindow)
		}
		.clipShape(.rect(cornerRadius: Radius.section))
		.overlay(RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped))
		.shadow(.card)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(OnboardingWords.Preview.label)
		.accessibilityIdentifier("onboarding.preview")
	}
}

private struct PreviewSidebar: View {
	let flow: OnboardingFlow

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				VeritasLockup(capHeight: SidebarLockup.capHeight)
					.foregroundStyle(Color.accent)
					.padding(.vertical, SidebarLockup.capHeight / 2)
				Text(flow.budgetName)
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.lineLimit(1)
					.still(whenChanging: flow.budgetName)
					.accessibilityIdentifier("onboarding.preview.name")
			}
			PreviewRow(symbol: Screen.budget.symbol, title: OnboardingWords.Preview.budget, isCurrent: true)
			ForEach(sections, id: \.title) { section in
				self.section(section.title, section.rows, from: section.start)
			}
		}
		.padding(Spacing.s4)
		.motion(.settle, value: accounts.map(\.id))
	}

	/// The sidebar's own groups, in its order, and how many accounts come before each.
	private var sections: [(title: String, rows: [PreviewAccount], start: Int)] {
		let accounts = accounts
		let order = VeritasCore.AccountGroup.allCases.map(\.title)
		var start = 0
		return (order + Set(accounts.map(\.section)).subtracting(order).sorted()).compactMap { title in
			let rows = accounts.filter { $0.section == title }
			defer { start += rows.count }
			return rows.isEmpty ? nil : (title, rows, start)
		}
	}

	private func section(_ title: String, _ rows: [PreviewAccount], from start: Int) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(title)
				.font(.text(.caption, weight: .semibold))
				.foregroundStyle(.textSecondary)
				.padding(.horizontal, Spacing.s2)
				.fills(.account(start))
			ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
				PreviewAccountRow(flow: flow, account: row)
					.fills(.account(start + index))
			}
		}
	}

	/// Accounts the budget has, or, before it exists, the ones being typed.
	private var accounts: [PreviewAccount] {
		if let groups = flow.createdAccountGroups {
			return groups.flatMap { group in
				group.accounts.filter { !$0.isInactive }.map { PreviewAccount(id: $0.id, name: $0.name, section: group.name, figure: .core($0.balance)) }
			}
		}
		guard flow.path.firstIndex(of: flow.step).map({ $0 >= (flow.path.firstIndex(of: .accounts) ?? .max) }) == true else {
			return savingsAccounts
		}
		let typed = flow.setup.accounts
			.filter { $0.isOn && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
			.map { PreviewAccount(id: $0.id.uuidString, name: $0.name, section: $0.type.group.title, figure: .typed($0.balance, owed: $0.type.isOwed)) }
		return typed + savingsAccounts
	}

	private var savingsAccounts: [PreviewAccount] {
		guard !flow.hasBudget, !flow.isImport else { return [] }
		var rows: [PreviewAccount] = []
		if flow.setup.hasRetirementPlan {
			rows.append(PreviewAccount(id: "401k", name: OnboardingWords.Preview.retirement, section: VeritasCore.AccountGroup.investments.title, figure: nil))
		}
		if flow.setup.hasHealthSavingsAccount {
			rows.append(PreviewAccount(id: "hsa", name: OnboardingWords.Preview.healthSavings, section: VeritasCore.AccountGroup.investments.title, figure: nil))
		}
		return rows
	}

}

private struct PreviewAccount: Identifiable, Hashable {
	enum Figure: Hashable {
		/// What the core holds.
		case core(Int64)
		/// What's being typed, which the core reads before it's shown.
		case typed(String, owed: Bool)
	}

	let id: String
	let name: String
	let section: String
	let figure: Figure?
}

private struct PreviewAccountRow: View {
	let flow: OnboardingFlow
	let account: PreviewAccount
	@State private var read: Int64?

	private var amount: Int64? {
		switch account.figure {
		case .core(let balance): balance
		case .typed: read
		case nil: nil
		}
	}

	var body: some View {
		HStack(spacing: Spacing.s2) {
			Text(account.name)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.lineLimit(1)
			Spacer(minLength: Spacing.s2)
			if let amount {
				Text(flow.format.currency(amount))
					.font(.figures(.body))
					.foregroundStyle(amount < 0 ? Color.moneyOverspent : Color.textSecondary)
					.valueChange(amount)
			}
		}
		.padding(.horizontal, Spacing.s2)
		.frame(height: Size.control)
		.task(id: account.figure) {
			guard case .typed(let text, let owed) = account.figure else { return }
			read = await flow.evaluate(text).map { owed ? -$0 : $0 }
		}
	}
}

struct PreviewRow: View {
	let symbol: String
	let title: String
	let isCurrent: Bool

	var body: some View {
		Label(title, systemImage: symbol)
			.font(.text(.body))
			.foregroundStyle(.textPrimary)
			.padding(.horizontal, Spacing.s2)
			.frame(maxWidth: .infinity, minHeight: Size.control, alignment: .leading)
			.background(isCurrent ? Color.surfaceSelected : .clear, in: .rect(cornerRadius: Radius.control))
	}
}

private struct PreviewMain: View {
	let flow: OnboardingFlow
	@State private var paycheck: Int64?

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			if let sheet = flow.previewSheet {
				ToBudgetPreview(toBudget: sheet.toBudget, isAssigned: sheet.allAssigned, format: flow.format)
					.fills(.toBudget)
			}
			if let expected = expectedLine {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(OnboardingWords.Preview.expected)
						.font(.text(.caption, weight: .semibold))
						.foregroundStyle(.textSecondary)
					Text(expected)
						.font(.text(.body))
						.foregroundStyle(.textPrimary)
						.accessibilityIdentifier("onboarding.preview.paycheck")
				}
				.motionTransition(.reveal)
			}
			EnvelopePreview(flow: flow)
		}
		.padding(Spacing.s5)
		.motion(.settle, value: expectedLine)
		.task(id: flow.paycheckText) {
			paycheck = await flow.evaluate(flow.paycheckText)
		}
	}

	/// BL-5 rule 8: the paycheck shows as expected, never added to To Budget.
	private var expectedLine: String? {
		if let bill = flow.paycheckBill, let amount = bill.scheduledAmount {
			return OnboardingWords.Preview.paycheck(flow.format.currency(amount), every: flow.cadence)
		}
		guard !flow.hasBudget, !flow.isImport, flow.cadence != .varies, let paycheck, paycheck > 0 else { return nil }
		return OnboardingWords.Preview.paycheck(flow.format.currency(paycheck), every: flow.cadence)
	}
}

/// The To Budget card without its actions, for a preview.
struct ToBudgetPreview: View {
	let toBudget: Int64
	let isAssigned: Bool
	let format: MoneyFormat
	var isCompact = false

	var body: some View {
		let done = isAssigned
		let over = toBudget < 0
		HStack(spacing: Spacing.s3) {
			let figure = isCompact ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.s2)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s0))
			figure {
				Text(ToBudgetWords.label(over ? .overbudgeted : .positive))
					.font(.text(.body, weight: .semibold))
				if done {
					Text(ToBudgetWords.allAssigned)
						.font(.text(isCompact ? .heading : .title, weight: .bold))
						.motionTransition(.fade)
				} else {
					Text(format.currency(toBudget))
						.font(.figures(isCompact ? .heading : .title, weight: .bold))
						.valueChange(toBudget)
						.motionTransition(.fade)
				}
			}
			Spacer(minLength: 0)
			if done {
				Image(systemName: "checkmark.circle.fill")
					.font(.text(isCompact ? .heading : .title))
					.motionTransition(.fade)
			}
		}
		.foregroundStyle(done ? Color.textOnToBudgetDone : Color.textOnAccent)
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, isCompact ? Spacing.s2 : Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(over ? Color.toBudgetOver : done ? Color.toBudgetDone : Color.accentFill, in: .rect(cornerRadius: Radius.section))
		.motion(.sheet, value: done)
		.accessibilityIdentifier("onboarding.preview.toBudget")
	}
}

private struct EnvelopePreview: View {
	let flow: OnboardingFlow
	@Environment(\.previewFill) private var fill

	/// The core's own envelopes, rather than the ones being picked.
	private var showsSheet: Bool {
		flow.isImport || [.assign, .bankFile, .backups, .experience].contains(flow.step)
	}

	var body: some View {
		if let sheet = flow.previewSheet, showsSheet {
			rows(sheet)
		} else if flow.entry == .bringing {
			WhenBusy(true) {
				HStack(spacing: Spacing.s2) {
					WorkingMark()
					Text(OnboardingWords.Import.working)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
				}
			}
		} else if flow.isImport {
			EmptyView()
		} else if !flow.picks.groups.isEmpty {
			picked
		} else {
			Text(OnboardingWords.Preview.noEnvelopes)
				.font(.text(.body))
				.foregroundStyle(.textTertiary)
		}
	}

	private var picked: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			ForEach(flow.picks.groups.filter { $0.envelopes.contains(where: \.isPicked) }) { group in
				VStack(alignment: .leading, spacing: Spacing.s1) {
					groupTitle(group.name)
					ForEach(group.envelopes.filter(\.isPicked)) { envelope in
						VStack(alignment: .leading, spacing: Spacing.s1) {
							Text(envelope.name)
								.font(.text(.body))
								.foregroundStyle(.textPrimary)
							Capsule().fill(Color.track).frame(height: Size.bar)
						}
						.padding(.vertical, Spacing.s1)
						.motionTransition(.reveal)
					}
				}
			}
		}
		.motion(.settle, value: flow.picks.groups.flatMap(\.envelopes).filter(\.isPicked).map(\.id))
	}

	private struct ShownGroup: Identifiable {
		let id: String
		let name: String
		let envelopes: [EnvelopeRow]
		/// How many envelopes come before it.
		let start: Int
	}

	private func groups(_ sheet: BudgetMonth) -> [ShownGroup] {
		var start = 0
		return sheet.groups.filter { !$0.isIncome && !$0.hidden }.compactMap { group in
			let envelopes = group.envelopes.filter { !$0.hidden }
			defer { start += envelopes.count }
			return envelopes.isEmpty ? nil : ShownGroup(id: group.id, name: group.name, envelopes: envelopes, start: start)
		}
	}

	private func rows(_ sheet: BudgetMonth) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			ForEach(groups(sheet)) { group in
				VStack(alignment: .leading, spacing: Spacing.s1) {
					groupTitle(group.name)
						.fills(.envelope(group.start))
					ForEach(Array(group.envelopes.enumerated()), id: \.element.id) { index, envelope in
						VStack(alignment: .leading, spacing: Spacing.s1) {
							HStack {
								Text(envelope.name)
									.font(.text(.body))
									.foregroundStyle(.textPrimary)
								Spacer(minLength: Spacing.s2)
								AvailableLabel(amount: envelope.available, tone: envelope.tone.design, format: flow.format)
							}
							DrainBar(fill: fill == .rows ? 0 : envelope.fill, tone: envelope.tone.design, easing: fill == nil ? .fast : .settle)
						}
						.padding(.vertical, Spacing.s1)
						.fills(.envelope(group.start + index))
					}
				}
			}
		}
	}

	private func groupTitle(_ name: String) -> some View {
		Text(name)
			.font(.text(.caption, weight: .semibold))
			.foregroundStyle(.textSecondary)
	}
}
