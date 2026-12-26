import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What a source gives you, drawn from a bundled sample: the right side of the
/// first screen and of onboarding's source question. VoiceOver skips it, since
/// each tile says the same in words.
struct SourcePreview: View {
	let source: OnboardingFlow.Source

	var body: some View {
		VStack(spacing: Spacing.s3) {
			ZStack {
				card
					.id(source.previewKind)
					.motionTransition(.fade)
			}
			.motion(.fast, value: source.previewKind)
			Text(OnboardingWords.Sample.caption)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
		.padding(Spacing.s6)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private var card: some View {
		HStack(spacing: 0) {
			SampleSidebar(kind: source.previewKind)
				.frame(width: Size.sidebar)
				.frame(maxHeight: .infinity, alignment: .top)
				.background(Color.surfaceSidebar)
			Rectangle()
				.fill(Color.separator)
				.frame(width: 1)
			Group {
				switch source.previewKind {
				case .empty: SampleEnvelopes(isFilled: false)
				case .history: SampleEnvelopes(isFilled: true)
				case .register: SampleRegister()
				case .file: SampleFiles()
				}
			}
			.padding(Spacing.s5)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.background(Color.surfaceWindow)
		}
		.frame(maxHeight: .infinity)
		.clipShape(.rect(cornerRadius: Radius.section))
		.overlay(RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped))
		.shadow(.card)
	}
}

private extension OnboardingFlow.Source {
	var previewKind: SamplePreviewKind {
		switch self {
		case .fresh: .empty
		case .actual, .ynab, .appCsv: .history
		case .bankFile: .register
		case .veritas: .file
		}
	}
}

private enum SamplePreviewKind: Hashable {
	case empty
	case history
	case register
	case file
}

/// A made-up budget. Its envelopes and To Budget add up to its accounts.
enum SampleBudget {
	struct Envelope: Identifiable {
		let id: Int
		let name: String
		let available: Int64
		let fill: Double
		var tone = VeritasDesign.MoneyTone.available
	}

	static let accounts: [(name: String, balance: Int64)] = [
		(OnboardingWords.Sample.checking, 241_860), (OnboardingWords.Sample.savings, 615_000), (OnboardingWords.Sample.card, -31_245)
	]
	static let toBudget: Int64 = 18_000
	static let envelopes: [Envelope] = zip(OnboardingWords.Sample.envelopes, [
		(120_000, 1), (28_615, 0.55), (12_000, 1), (6_400, 0.4), (520_000, 1), (120_600, 1)
	] as [(Int64, Double)]).enumerated().map { Envelope(id: $0.offset, name: $0.element.0, available: $0.element.1.0, fill: $0.element.1.1) }
	static let amounts: [Int64] = [-6_482, 187_500, -1_275, -120_000, -4_390, -2_899, -950]

	/// The Mac's own currency, so the sample looks like the reader's money.
	static var format: MoneyFormat { MoneyFormat() }
}

private struct SampleSidebar: View {
	let kind: SamplePreviewKind

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				VeritasLockup(capHeight: SidebarLockup.capHeight)
					.foregroundStyle(Color.accent)
					.padding(.vertical, SidebarLockup.capHeight / 2)
				Text(kind == .empty ? NewBudgetSetup.defaultName : OnboardingWords.Sample.budgetName)
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.lineLimit(1)
			}
			PreviewRow(symbol: Screen.budget.symbol, title: OnboardingWords.Preview.budget, isCurrent: kind == .empty || kind == .history)
			if kind != .empty {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					ForEach(Array(SampleBudget.accounts.enumerated()), id: \.offset) { index, account in
						HStack(spacing: Spacing.s2) {
							Text(account.name)
								.foregroundStyle(.textPrimary)
								.lineLimit(1)
							Spacer(minLength: Spacing.s2)
							Text(SampleBudget.format.currency(account.balance))
								.font(.figures(.body))
								.foregroundStyle(account.balance < 0 ? Color.moneyOverspent : Color.textSecondary)
						}
						.font(.text(.body))
						.padding(.horizontal, Spacing.s2)
						.frame(height: Size.control)
						.background(kind == .register && index == 0 ? Color.surfaceSelected : .clear, in: .rect(cornerRadius: Radius.control))
					}
				}
			}
		}
		.padding(Spacing.s4)
	}
}

private struct SampleEnvelopes: View {
	let isFilled: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			if isFilled {
				ToBudgetPreview(toBudget: SampleBudget.toBudget, isAssigned: false, format: SampleBudget.format)
			}
			VStack(alignment: .leading, spacing: Spacing.s4) {
				ForEach(SampleBudget.envelopes) { envelope in
					VStack(alignment: .leading, spacing: Spacing.s1) {
						HStack {
							Text(envelope.name)
								.font(.text(.body))
								.foregroundStyle(.textPrimary)
								.lineLimit(1)
							Spacer(minLength: Spacing.s2)
							if isFilled {
								AvailableLabel(amount: envelope.available, tone: envelope.tone, format: SampleBudget.format)
							}
						}
						DrainBar(fill: isFilled ? envelope.fill : 0, tone: isFilled ? envelope.tone : .neutral)
					}
				}
			}
		}
	}
}

/// The rows of a bank file landing in an account, one after another.
private struct SampleRegister: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var landed = 0

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(OnboardingWords.Sample.checking)
				.font(.text(.title, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.padding(.bottom, Spacing.s4)
			ForEach(Array(zip(OnboardingWords.Sample.payees, SampleBudget.amounts).enumerated()), id: \.offset) { index, row in
				HStack(spacing: Spacing.s3) {
					Text(row.0)
						.font(.text(.body))
						.foregroundStyle(.textPrimary)
						.lineLimit(1)
					Spacer(minLength: Spacing.s2)
					Text(SampleBudget.format.amount(row.1))
						.font(.figures(.body))
						.foregroundStyle(row.1 > 0 ? Color.moneyIncome : Color.textPrimary)
				}
				.frame(height: Size.row)
				.overlay(alignment: .bottom) {
					Rectangle().fill(Color.separator).frame(height: 1)
				}
				.opacity(index < landed || reduceMotion ? 1 : 0)
				.motion(.settle, value: landed)
			}
		}
		.task {
			guard !reduceMotion else { return }
			for count in 1...SampleBudget.amounts.count {
				try? await Task.sleep(for: .milliseconds(70))
				landed = count
			}
		}
	}
}

private struct SampleFiles: View {
	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ForEach(Array(OnboardingWords.Sample.files.enumerated()), id: \.offset) { index, file in
				HStack(spacing: Spacing.s3) {
					Image(systemName: "doc.fill")
						.font(.text(.heading))
						.foregroundStyle(.accent)
					VStack(alignment: .leading, spacing: Spacing.s0) {
						Text(file.name)
							.font(.text(.body, weight: .semibold))
							.foregroundStyle(.textPrimary)
						Text(file.place)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
					}
					.lineLimit(1)
					Spacer(minLength: 0)
				}
				.padding(Spacing.s3)
				.background(index == 0 ? Color.surfaceSelected : Color.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			}
		}
	}
}
