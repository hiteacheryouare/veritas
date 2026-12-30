import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Budget screen's To Budget figure as a centred hero card
/// (docs/finance/to-budget.md TB-1.1). Clicking it opens the quick actions
/// (TB-1.2); after one runs, its result line offers Undo (TB-2.4).
struct ToBudgetCard: View {
	static let maxWidth: CGFloat = 820

	let sheet: BudgetMonth
	let dense: Bool
	let screen: BudgetScreenModel
	let moveToCategory: () -> Void
	/// Called when To Budget reaches $0, for the screen to play its burst.
	var celebrate: () -> Void = {}
	@State private var isShowingActions = false
	@State private var isHovering = false

	private var state: ToBudgetState {
		screen.toBudgetActions?.state ?? (sheet.toBudget < 0 ? .overbudgeted : sheet.toBudget == 0 ? .zero : .positive)
	}

	private var tone: VeritasDesign.MoneyTone { sheet.toBudgetTone.design }

	private var heldLine: String? {
		sheet.forNextMonth > 0 ? "\(screen.format.amount(sheet.forNextMonth)) held for next month" : nil
	}

	/// What VoiceOver reads for the card: the figure and, as on screen, what's held.
	var accessibilityText: String {
		[sheet.allAssigned ? ToBudgetWords.allAssigned : nil, "\(ToBudgetWords.label(state)) \(screen.format.currency(sheet.toBudget))", heldLine]
			.compactMap(\.self)
			.joined(separator: ", ")
	}

	private var reading: ToBudgetCelebration.Reading {
		ToBudgetCelebration.Reading(month: sheet.month, allAssigned: sheet.allAssigned)
	}

	private var hero: ToBudgetHero { ToBudgetHero(sheet: sheet, format: screen.format) }

	var body: some View {
		VStack(spacing: Spacing.s3) {
			card
				.reportsFrame("budget.toBudget")
				.tourAnchor(.toBudget)
				.onChange(of: reading) { old, new in
					if ToBudgetCelebration.plays(from: old, to: new) { celebrate() }
				}
			if let result = screen.quickResult {
				ToBudgetResultLine(text: result, screen: screen)
					.motionTransition(.reveal)
			}
		}
		.frame(maxWidth: .infinity)
		.motion(.settle, value: screen.quickResult)
	}

	private var isDone: Bool { sheet.allAssigned }

	private var fill: Color {
		if state == .overbudgeted { return .toBudgetOver }
		return isDone ? .toBudgetDone : .accentFill
	}

	private var ink: Color { isDone ? .textOnToBudgetDone : .textOnAccent }

	/// The card is a button laid under its content, so its label is the one
	/// sentence VoiceOver reads and the stats and bar stay their own elements.
	private var card: some View {
		ZStack {
			RoundedRectangle(cornerRadius: Radius.panel).fill(fill)
			Button {
				isShowingActions = true
			} label: {
				RoundedRectangle(cornerRadius: Radius.panel)
					.fill(Color.surfaceScrim.opacity(isHovering ? 0.2 : 0))
					.motion(.instant, value: isHovering)
					.contentShape(.rect(cornerRadius: Radius.panel))
			}
			.buttonStyle(.plain)
			.onHover { isHovering = $0 }
			.veritasPopover(isPresented: $isShowingActions, arrowEdge: .bottom) {
				ToBudgetActionsPopover(screen: screen, close: { isShowingActions = false }, moveToCategory: {
					isShowingActions = false
					moveToCategory()
				})
			}
			.accessibilityLabel(accessibilityText)
			.accessibilityHint("Shows what you can do with it")
			.accessibilityIdentifier("budget.toBudget")
			content
				.padding(.vertical, dense ? Spacing.s3 : Spacing.s5)
				.padding(.horizontal, Spacing.s6)
		}
		.frame(minWidth: dense ? 420 : 560, maxWidth: Self.maxWidth)
		.fixedSize(horizontal: false, vertical: true)
		.motion(.sheet, value: fill)
	}

	private var content: some View {
		VStack(alignment: .leading, spacing: dense ? Spacing.s2 : Spacing.s4) {
			HStack(alignment: .bottom, spacing: Spacing.s5) {
				ZStack(alignment: .leading) {
					if isDone {
						allAssigned
							.motionTransition(.fade)
					} else {
						amount
							.motionTransition(.fade)
					}
				}
				.allowsHitTesting(false)
				.accessibilityHidden(true)
				Spacer(minLength: Spacing.s4)
				HeroStats(stats: hero.stats, ink: ink, dense: dense)
			}
			if !dense, !hero.entries.isEmpty {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					AllocationBar(hero: hero, ink: ink)
					AllocationLegend(hero: hero, ink: ink)
				}
				.allowsHitTesting(false)
				.accessibilityElement(children: .ignore)
				// An element with no role exposes no value, so the breakdown is part of the label.
				.accessibilityLabel("\(ToBudgetHero.allocationLabel), \(hero.spoken)")
				.accessibilityIdentifier("budget.allocation")
			}
		}
	}

	private var amount: some View {
		VStack(alignment: .leading, spacing: dense ? Spacing.s1 : Spacing.s2) {
			Text(ToBudgetWords.label(state))
				.font(.text(dense ? .body : .heading, weight: .semibold))
				.foregroundStyle(ink)
			HStack(spacing: Spacing.s2) {
				Image(systemName: tone.symbol ?? "tray.and.arrow.down")
					.font(.system(size: dense ? 18 : 30, weight: .semibold))
				Text(screen.format.currency(sheet.toBudget))
					.font(.figures(dense ? .title : .showcase, weight: .bold))
					.valueChange(sheet.toBudget)
					.lineLimit(1)
					.minimumScaleFactor(0.5)
			}
			.foregroundStyle(ink)
		}
	}

	/// The $0 state: a check and two words in place of the figure. A $0 amount
	/// is still read to VoiceOver by the card's label.
	private var allAssigned: some View {
		HStack(spacing: Spacing.s3) {
			CheckPop(size: dense ? 30 : 48, symbol: dense ? 16 : 26, fill: ink, mark: .toBudgetDone)
			Text(ToBudgetWords.allAssigned)
				.font(.text(dense ? .heading : .display, weight: .bold))
				.foregroundStyle(ink)
				.lineLimit(1)
				.minimumScaleFactor(0.5)
		}
	}
}

/// The check that comes with "All assigned": it grows from 60% as it fades in,
/// with no overshoot. With Reduce Motion it is simply there.
struct CheckPop: View {
	let size: CGFloat
	let symbol: CGFloat
	let fill: Color
	let mark: Color
	@State private var shown = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		Image(systemName: "checkmark")
			.font(.system(size: symbol, weight: .heavy))
			.foregroundStyle(mark)
			.frame(width: size, height: size)
			.background(fill, in: .circle)
			.scaleEffect(shown || reduceMotion ? 1 : 0.6)
			.opacity(shown || reduceMotion ? 1 : 0)
			.motion(.sheet, value: shown)
			.onAppear { shown = true }
	}
}

/// "Assigned $412.00 to 3 envelopes" with Undo (TB-2.4).
struct ToBudgetResultLine: View {
	let text: String
	let screen: BudgetScreenModel

	var body: some View {
		HStack(spacing: Spacing.s3) {
			Text(text)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("budget.quickResult")
			Button("Undo") { Task { await screen.undoQuickAction() } }
				.buttonStyle(.accentLink)
				.accessibilityIdentifier("budget.quickResult.undo")
			Button {
				screen.dismissQuickResult()
			} label: {
				Image(systemName: "xmark")
					.imageScale(.small)
			}
			.buttonStyle(.icon)
			.help("Dismiss")
			.accessibilityLabel("Dismiss")
		}
	}
}

/// The quick actions (TB-1.2): each row says what it would do, or why it
/// can't (TB-1.3). Opening it writes nothing.
struct ToBudgetActionsPopover: View {
	let screen: BudgetScreenModel
	let close: () -> Void
	let moveToCategory: () -> Void
	@State private var isHolding = false

	var body: some View {
		// The two cross-fade in place and the size is never animated, as with
		// New Budget's steps, so no button slides under the pointer.
		ZStack(alignment: .topLeading) {
			Group {
				if let action = screen.confirming, let actions = screen.toBudgetActions {
					ToBudgetConfirm(screen: screen, action: action, plan: action == .assign ? actions.assign : actions.fundGoals, close: close)
				} else if isHolding, let actions = screen.toBudgetActions {
					HoldPopover(screen: screen, toBudget: actions.hold.defaultAmount, close: close)
				} else {
					rows
				}
			}
			.motionTransition(.fade)
		}
		.onAppear { screen.cancelConfirmation() }
	}

	private var rows: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			if let actions = screen.toBudgetActions {
				let format = screen.format
				let readOnly = screen.isReadOnly
				ToBudgetActionRow(
					title: "Assign to Underfunded",
					subtitle: ToBudgetWords.subtitle(actions.assign, counting: .envelopes, format: format),
					notes: ToBudgetWords.notes(actions.assign),
					fills: actions.assign.fills,
					format: format,
					isEnabled: actions.assign.block == nil && !readOnly,
					id: "toBudget.assign"
				) {
					if !actions.assign.requiresConfirm { close() }
					Task { await screen.startQuickAction(.assign) }
				}
				ToBudgetActionRow(
					title: "Fund Goals for This Month",
					subtitle: ToBudgetWords.subtitle(actions.fundGoals, counting: .goals, format: format),
					notes: ToBudgetWords.notes(actions.fundGoals),
					fills: actions.fundGoals.fills,
					format: format,
					isEnabled: actions.fundGoals.block == nil && !readOnly,
					id: "toBudget.fundGoals"
				) {
					if !actions.fundGoals.requiresConfirm { close() }
					Task { await screen.startQuickAction(.fundGoals) }
				}
				if actions.hold.offered {
					ToBudgetActionRow(
						title: "Hold for Next Month\u{2026}",
						subtitle: ToBudgetWords.hold(actions.hold, format: format),
						isEnabled: actions.hold.block == nil && !readOnly,
						id: "toBudget.hold"
					) {
						isHolding = true
					}
				}
				Divider().padding(.vertical, Spacing.s1)
				if actions.toBudget > 0 {
					ToBudgetActionRow(
						title: "Move to an Envelope",
						isEnabled: !readOnly,
						id: "toBudget.move",
						action: moveToCategory
					)
				}
				if actions.hold.canReset {
					ToBudgetActionRow(
						title: "Release Held Money",
						subtitle: ToBudgetWords.reset(actions.hold, format: format),
						isEnabled: !readOnly,
						id: "toBudget.reset"
					) {
						close()
						Task { await screen.resetHold() }
					}
				}
			} else if screen.toBudgetActionsFailed {
				HStack(spacing: Spacing.s3) {
					Text("We couldn't load the options for To Budget.")
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
					Spacer()
					Button("Try Again") { Task { await screen.reloadToBudgetActions() } }
						.accessibilityIdentifier("toBudget.retry")
				}
				.padding(Spacing.s2)
			} else {
				ScreenState(kind: .loading)
					.frame(height: 120)
			}
		}
		.padding(Spacing.s3)
		.frame(width: Size.popover)
		.containerIdentifier("popover.toBudget")
	}
}

/// TB-2.7: the plan first, then the one command once the user confirms.
private struct ToBudgetConfirm: View {
	let screen: BudgetScreenModel
	let action: BudgetScreenModel.QuickAction
	let plan: ToBudgetPlanView
	let close: () -> Void
	@State private var press = OpeningPress()

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(action == .assign ? "Assign to underfunded" : "Fund goals for this month")
				.font(.text(.heading, weight: .semibold))
			VStack(alignment: .leading, spacing: Spacing.s0) {
				ForEach(Array(plan.fills.enumerated()), id: \.offset) { _, fill in
					HStack(alignment: .firstTextBaseline) {
						Text(fill.name)
						Spacer()
						Text(ToBudgetWords.fill(fill, format: screen.format))
							.font(.figures(.caption))
							.fixedSize()
					}
				}
				Divider().padding(.vertical, Spacing.s1)
				Text(ToBudgetWords.total(plan, format: screen.format))
					.font(.text(.body, weight: .semibold))
			}
			.font(.text(.caption))
			Text(ToBudgetWords.oldScalePlanNote)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("toBudget.confirm.note")
			HStack {
				Spacer()
				Button("Back") { screen.cancelConfirmation() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("toBudget.confirm.back")
				Button(action == .assign ? "Assign" : "Fund Goals") {
					guard !press.isStillArriving() else { return }
					Task { if await screen.confirmQuickAction() { close() } }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("toBudget.confirm")
			}
		}
		.padding(Spacing.s4)
		.frame(width: 360)
		.onAppear { press.shown() }
		.onChange(of: plan) { _, plan in
			press.shownAgain()
			AccessibilityNotification.Announcement(ToBudgetWords.total(plan, format: screen.format)).post()
		}
		.containerIdentifier("popover.toBudget.confirm")
	}
}

/// One quick action: its title, what it would do, its notes, and the list a
/// tap away (TB-3.5).
private struct ToBudgetActionRow: View {
	let title: String
	var subtitle: String?
	var notes: [String] = []
	var fills: [ToBudgetFill] = []
	var format = MoneyFormat()
	let isEnabled: Bool
	let id: String
	let action: () -> Void
	@State private var showsList = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Button(action: action) {
					VStack(alignment: .leading, spacing: Spacing.s0) {
						Text(title)
							.font(.text(.body, weight: .semibold))
							.foregroundStyle(isEnabled ? .textPrimary : .textTertiary)
						if let subtitle {
							Text(subtitle)
								.font(.text(.caption))
								.foregroundStyle(.textSecondary)
								.fixedSize(horizontal: false, vertical: true)
						}
						ForEach(notes, id: \.self) { note in
							Text(note)
								.font(.text(.caption))
								.foregroundStyle(.textTertiary)
						}
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.disabled(!isEnabled)
				.accessibilityIdentifier(id)
				if !fills.isEmpty {
					Button {
						showsList.toggle()
					} label: {
						Image(systemName: showsList ? "chevron.up" : "chevron.down")
							.imageScale(.small)
					}
					.buttonStyle(.icon)
					.help(showsList ? "Hide the list" : "Show the list")
					.accessibilityLabel(showsList ? "Hide the List" : "Show the List")
				}
			}
			if showsList {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					ForEach(Array(fills.enumerated()), id: \.offset) { _, fill in
						HStack(alignment: .firstTextBaseline) {
							VStack(alignment: .leading, spacing: 0) {
								Text(fill.name)
								if let source = ToBudgetWords.source(fill, format: format) {
									Text(source)
								}
							}
							Spacer()
							Text(ToBudgetWords.fill(fill, format: format))
								.font(.figures(.caption))
								.fixedSize()
						}
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel(ToBudgetWords.line(fill, format: format))
					}
				}
				.padding(.leading, Spacing.s2)
			}
		}
		.padding(.vertical, Spacing.s1)
		.padding(.horizontal, Spacing.s2)
	}
}
