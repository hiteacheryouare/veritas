import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// What a page or a card shows when its figures can't load.
struct LoadFailureView: View {
	enum Place {
		case page, card
	}

	let failure: LoadFailure
	var place = Place.page
	var identifier = "loadFailure"
	let retry: () async -> Void
	@State private var isRetrying = false
	@State private var hasCopied = false
	@FocusState private var isRetryFocused: Bool
	@Environment(\.openURL) private var openURL

	var body: some View {
		Group {
			if isRetrying {
				ScreenState(kind: .loading, isFullPage: place == .page)
			} else if place == .card {
				card
			} else {
				page
			}
		}
		.containerIdentifier(identifier)
	}

	private var page: some View {
		VStack(spacing: Spacing.s4) {
			ProblemMark("exclamationmark.triangle.fill", tone: .danger)
			VStack(spacing: Spacing.s2) {
				Text(failure.title)
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.accessibilityAddTraits(.isHeader)
				Text(failure.message)
				if failure.pointsToBudgetCheck {
					Text(LoadWords.checkBudget)
						.accessibilityIdentifier("\(identifier).checkBudget")
				}
			}
			.font(.text(.body))
			.foregroundStyle(.textSecondary)
			.multilineTextAlignment(.center)
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: Size.dialogSmall)
			HStack(spacing: Spacing.s2) {
				Button(LoadWords.tryAgain, action: tryAgain)
					.buttonStyle(.primary)
					.focused($isRetryFocused)
					.accessibilityIdentifier("\(identifier).retry")
				Button(hasCopied ? LoadWords.copied : LoadWords.copyDetails, action: copy)
					.buttonStyle(.ghost)
					.accessibilityIdentifier("\(identifier).copy")
				if failure.offersReport, let page = ProblemReport.page {
					Button(ProblemReport.title) { openURL(page) }
						.buttonStyle(.ghost)
						.accessibilityIdentifier("\(identifier).report")
				}
			}
		}
		.padding(Spacing.s6)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.onAppear {
			isRetryFocused = true
			AccessibilityNotification.Announcement(failure.title).post()
		}
	}

	private var card: some View {
		HStack(spacing: Spacing.s2) {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(Color.tone(.danger, .ink))
				.accessibilityHidden(true)
			Text(failure.title)
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
			Button(LoadWords.tryAgain, action: tryAgain)
				.buttonStyle(.ghost)
				.accessibilityIdentifier("\(identifier).retry")
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private func tryAgain() {
		isRetrying = true
		Task {
			await retry()
			isRetrying = false
		}
	}

	private func copy() {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(failure.details, forType: .string)
		hasCopied = true
	}
}

extension View {
	/// The page while its figures load or can't. Old figures go too: a page stands behind what it shows.
	func loads(_ isLoading: Bool, failure: LoadFailure?, in workspace: WorkspaceModel, retry: @escaping () async -> Void) -> some View {
		waits(isLoading && failure == nil)
			.opacity(failure == nil ? 1 : 0)
			.allowsHitTesting(failure == nil)
			.accessibilityHidden(failure != nil)
			.overlay {
				if let failure {
					LoadFailureView(failure: failure, retry: retry)
						.background(.surfaceWindow)
						.motionTransition(.fade)
				}
			}
			.motion(.fast, value: failure == nil)
			.onChange(of: failure != nil, initial: true) { _, fails in workspace.pageFails(fails) }
	}
}
