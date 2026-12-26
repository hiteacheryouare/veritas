import SwiftUI
import VeritasDesign
import VeritasKit

/// The household's budget through the lesson: To Budget, its envelopes, the
/// account, and the day in the story. Every figure is the core's. What a
/// choice changed stays highlighted until the next step.
struct LessonBoardView: View {
	let lesson: BudgetLesson
	/// Above the words in a narrow window: the same figures in less room.
	var isCompact = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var shownToBudget: (amount: Int64, isAssigned: Bool)?
	@State private var targeted: LessonEnvelope?

	static let money = MoneyFormat()

	var body: some View {
		if let board = lesson.board {
			VStack(alignment: .leading, spacing: isCompact ? Spacing.s2 : Spacing.s4) {
				toBudget(board)
				if isCompact {
					LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.s2), GridItem(.flexible())], spacing: 0) {
						ForEach(board.rows) { row($0) }
					}
				} else {
					VStack(spacing: Spacing.s1) {
						columnTitles
						ForEach(board.rows) { row($0) }
					}
				}
				Text(LessonWords.caption(date: BudgetLesson.date(of: lesson.step).formatted(.dateTime.month(.wide).day()), checking: Self.money.currency(board.checking)))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.valueChange(board.checking)
					.accessibilityIdentifier("onboarding.lesson.date")
			}
			.padding(isCompact ? Spacing.s3 : Spacing.s5)
			.frame(maxWidth: isCompact ? .infinity : ToBudgetCard.maxWidth)
			.cardSurface()
			.accessibilityElement(children: .contain)
			.accessibilityLabel(LessonWords.boardLabel)
			.accessibilityIdentifier("onboarding.lesson.board")
			.task(id: board) { await showToBudget(of: board) }
		}
	}

	/// To Budget changes last, once the envelopes have.
	private func showToBudget(of board: LessonBoard) async {
		if !reduceMotion, shownToBudget != nil {
			try? await Task.sleep(for: .seconds(Motion.Duration.fast * Motion.timeScale))
			guard !Task.isCancelled else { return }
		}
		shownToBudget = (board.toBudget, board.isAssigned)
	}

	private func toBudget(_ board: LessonBoard) -> some View {
		ToBudgetPreview(
			toBudget: shownToBudget?.amount ?? board.toBudget, isAssigned: shownToBudget?.isAssigned ?? board.isAssigned,
			format: Self.money, isCompact: isCompact
		)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("onboarding.lesson.toBudget")
		.overlay(alignment: .trailing) {
			if LessonEnvelope.allCases.contains(where: lesson.accepts) {
				coin(board.toBudget)
					.padding(.trailing, isCompact ? Spacing.s1 : Spacing.s4)
			}
		}
	}

	private func coin(_ amount: Int64) -> some View {
		PaycheckCoin(amount: Self.money.wholeCurrency(amount), isCompact: isCompact)
			.draggable(LessonDrag.paycheck) {
				PaycheckCoin(amount: Self.money.wholeCurrency(amount))
			}
			.accessibilityHidden(true)
	}

	private var columnTitles: some View {
		HStack(spacing: Spacing.s2) {
			Spacer(minLength: Spacing.s2)
			Text(LessonWords.budgeted)
			Text(LessonWords.available)
				.frame(width: Self.availableWidth, alignment: .trailing)
		}
		.font(.text(.caption, weight: .semibold))
		.foregroundStyle(.textSecondary)
		.padding(.horizontal, Spacing.s3)
		.accessibilityHidden(true)
	}

	private func row(_ row: LessonBoard.Row) -> some View {
		let isChanged = lesson.changed.contains(row.envelope)
		let isTarget = targeted == row.envelope && lesson.accepts(row.envelope)
		return VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(spacing: Spacing.s2) {
				Text(LessonWords.name(row.envelope))
					.font(.text(.body))
					.foregroundStyle(.textPrimary)
					.lineLimit(1)
				Spacer(minLength: Spacing.s2)
				if !isCompact {
					Text(Self.money.amount(row.budgeted))
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
						.valueChange(row.budgeted)
				}
				AvailableLabel(amount: row.available, tone: row.tone.design, format: Self.money, showsWord: !isCompact)
					.frame(minWidth: isCompact ? nil : Self.availableWidth, alignment: .trailing)
			}
			if !isCompact {
				DrainBar(fill: row.fill, tone: row.tone.design)
			}
		}
		.padding(.horizontal, isCompact ? Spacing.s2 : Spacing.s3)
		.padding(.vertical, isCompact ? Spacing.s1 : Spacing.s2)
		.background(isChanged || isTarget ? Color.accentSoft : .clear, in: .rect(cornerRadius: Radius.control))
		.overlay {
			RoundedRectangle(cornerRadius: Radius.control)
				.strokeBorder(Color.focusRing, lineWidth: 2)
				.opacity(isTarget ? 1 : 0)
		}
		.motion(.fast, value: isChanged)
		.motion(.instant, value: isTarget)
		.contentShape(.rect)
		.dropDestination(for: String.self) { items, _ in
			guard items.contains(LessonDrag.paycheck), lesson.accepts(row.envelope) else { return false }
			Task { await lesson.place(into: row.envelope) }
			return true
		} isTargeted: { isOver in
			targeted = isOver ? row.envelope : (targeted == row.envelope ? nil : targeted)
		}
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("onboarding.lesson.envelope.\(row.id)")
	}

	private static let availableWidth: CGFloat = 110
}

private enum LessonDrag {
	static let paycheck = "veritas.lesson.paycheck"
}

/// The To Budget card's pairing turned over: its on-fill as the coin and its
/// fill as the figures, so the coin reads at the card's own contrast in every accent.
struct PaycheckCoin: View {
	let amount: String
	var isCompact = false

	var body: some View {
		Text(amount)
			.font(.figures(.heading, weight: .bold))
			.padding(.horizontal, isCompact ? Spacing.s3 : Spacing.s4)
			.frame(height: isCompact ? Size.control : Size.control + Spacing.s2)
			.foregroundStyle(Color.accentFill)
			.background(Color.textOnAccent, in: .capsule)
	}
}
