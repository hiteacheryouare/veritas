import SwiftUI
import VeritasDesign
import VeritasKit

/// What a window shows with no budget open (design/layouts.md §19):
/// onboarding's split layout with its source question. The launch logo lands
/// on this lockup, and the rest arrives once it has.
struct FirstScreenView: View {
	@Bindable var model: WorkspaceModel
	let start: (OnboardingFlow.Source) -> Void
	/// The launch logo still covers the window.
	var isCovered = false
	/// Where the lockup draws, in global coordinates, for the launch logo to land on.
	var lockupMoved: (CGRect) -> Void = { _ in }

	private static let recentLimit = 3

	private var isWorking: Bool { model.phase == .working }
	private var recents: [RecentBudgets.Entry] {
		Array(model.recents.entries.filter(model.recents.isAvailable).prefix(Self.recentLimit))
	}

	/// With recent budgets, the newest is what Return opens, so no tile is chosen for the person.
	private var chosen: OnboardingFlow.Source? { model.chosenSource ?? (recents.isEmpty ? .fresh : nil) }

	var body: some View {
		SplitQuestion {
			VStack(spacing: 0) {
				StartHeader(progress: nil, isCovered: isCovered, lockupMoved: lockupMoved)
				failure
					.arrives(isCovered: isCovered)
				question
					.arrives(isCovered: isCovered)
			}
		} preview: {
			SourcePreview(source: chosen ?? .veritas)
				.opacity(isCovered ? 0 : 1)
		}
		.background(Color.surfaceWindow.ignoresSafeArea())
		.dropDestination(for: URL.self) { urls, _ in model.start(withDropped: urls) }
		.navigationTitle("Veritas")
		.toolbar(removing: .title)
		.toolbar(.hidden, for: .windowToolbar)
		.containerIdentifier("screen.importFrom")
	}

	/// Above the scrolling part, so a failure shows wherever the tiles are scrolled to.
	private var failure: some View {
		let alert = model.showsAlertOnFirstScreen ? model.alert : nil
		return VStack(spacing: 0) {
			if let alert {
				FailureNotice(model: model, alert: alert)
					.padding(.horizontal, Spacing.s7)
					.padding(.top, Spacing.s4)
					.motionTransition(.reveal)
			}
		}
		.motion(.settle, value: alert?.title)
	}

	private var question: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Source.title)
				.accessibilityIdentifier("importFrom.title")
			SourceTiles(
				sources: OnboardingFlow.sources(offeringBankFile: model.offersBankFileImport),
				chosen: chosen,
				identifier: \.firstScreenIdentifier,
				choose: { model.chosenSource = $0 },
				open: start
			)
			.disabled(isWorking)
		} accessory: {
			if !recents.isEmpty {
				RecentBudgetsRow(budgets: recents, isDefault: model.chosenSource == nil) { budget in
					model.alert = nil
					Task { await model.openListedBudget(budget) }
				}
				.disabled(isWorking)
			}
		} actions: {
			WhenBusy(isWorking) { WorkingMark() }
			Button(OnboardingWords.Chrome.continue) { if let chosen { start(chosen) } }
				.buttonStyle(.primary)
				.controlSize(.extraLarge)
				.keyboardShortcut(chosen == nil ? nil : .defaultAction)
				.disabled(chosen == nil || isWorking)
				.accessibilityIdentifier("importFrom.continue")
		}
	}
}

/// Up to three budgets this Mac opened last. Return opens the newest until a tile is chosen.
private struct RecentBudgetsRow: View {
	let budgets: [RecentBudgets.Entry]
	let isDefault: Bool
	let open: (RecentBudgets.Entry) -> Void
	@FocusState private var focused: RecentBudgets.Entry.ID?

	var body: some View {
		HStack(spacing: Spacing.s1) {
			Text(OnboardingWords.Source.recent)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize()
			ForEach(budgets) { budget in
				let isNewest = budget.id == budgets.first?.id
				Button { open(budget) } label: {
					Text(DocumentNames.name(of: budget.document))
						.lineLimit(1)
						.truncationMode(.middle)
				}
				.buttonStyle(.ghost)
				.controlSize(.regular)
				.keyboardShortcut(isNewest && isDefault ? .defaultAction : nil)
				.focused($focused, equals: budget.id)
				.help(budget.document.path(percentEncoded: false))
				.accessibilityIdentifier("importFrom.recent.\(budgets.firstIndex(of: budget) ?? 0)")
			}
		}
		.onAppear {
			guard isDefault else { return }
			Task { @MainActor in focused = budgets.first?.id }
		}
		.accessibilityElement(children: .contain)
	}
}

/// What went wrong opening or importing, with Continue still below to try again.
private struct FailureNotice: View {
	@Bindable var model: WorkspaceModel
	let alert: ErrorAlert

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Notice(.error, alert.title, action: action, link: report) { model.alert = nil }
			if let message = alert.message {
				SaysLine(message)
					.onAppear { AccessibilityNotification.Announcement(message).post() }
			}
		}
		.containerIdentifier("importFrom.failure")
	}

	private var action: Notice.Action? {
		if alert.offersRetry {
			return Notice.Action(ErrorAlertWords.retry) {
				model.alert = nil
				Task { await model.retryFailedAction() }
			}
		}
		return alert.details.map { details in
			Notice.Action(ErrorAlertWords.copyDetails) { ErrorAlertWords.copy(details) }
		}
	}

	private var report: Notice.Link? {
		guard alert.details != nil, !alert.offersRetry, let page = ProblemReport.page else { return nil }
		return Notice.Link(ProblemReport.title, url: page)
	}
}

extension OnboardingFlow.Source {
	/// The identifiers UI tests already use stay on their tiles.
	var firstScreenIdentifier: String {
		switch self {
		case .fresh: "newBudget"
		case .actual: "importFromActual"
		case .ynab: "importFromYnab"
		case .bankFile: "importBankFile"
		case .appCsv: "importAppCsv"
		case .veritas: "openVeritasBudget"
		}
	}

	var symbol: String {
		switch self {
		case .fresh: "envelope"
		case .actual: "shippingbox"
		case .ynab: "tray.and.arrow.down"
		case .bankFile: "building.columns"
		case .appCsv: "tablecells"
		case .veritas: "folder"
		}
	}
}
