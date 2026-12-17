import SwiftUI
import VeritasDesign

/// What a screen shows in place of its content: loading, or nothing to show yet.
/// Every screen uses this one view, centered in its content area.
struct ScreenState: View {
	enum Kind {
		case loading
		case empty(title: String, message: String? = nil, emoji: String? = nil, symbol: String = "tray")
	}

	let kind: Kind
	var action: (title: String, run: () -> Void)?
	var isActionDisabled = false
	var identifier = "screenState"
	@State private var isLoadingShown = false

	var body: some View {
		Group {
			switch kind {
			case .loading:
				// A load that finishes inside the ready gate never flashes a spinner.
				ProgressView()
					.controlSize(.small)
					.shown(isLoadingShown)
					.task {
						try? await Task.sleep(for: .seconds(Motion.Duration.readyGate))
						isLoadingShown = true
					}
					.accessibilityLabel("Loading")
					.accessibilityHidden(!isLoadingShown)
			case .empty(let title, let message, let emoji, let symbol):
				EmptyState(emoji.map { "\(title) \($0)" } ?? title, symbol: symbol, message: message) {
					if let action {
						Button(action.title, action: action.run)
							.buttonStyle(.primary)
							.controlSize(.large)
							.disabled(isActionDisabled)
							.accessibilityIdentifier("\(identifier).action")
					}
				}
			}
		}
		.padding(Spacing.s6)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(identifier)
	}
}
