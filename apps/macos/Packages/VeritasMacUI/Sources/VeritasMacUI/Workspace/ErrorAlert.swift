import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

extension View {
	func errorAlert(model: WorkspaceModel) -> some View {
		modifier(ErrorAlertModifier(model: model))
	}
}

private struct ErrorAlertModifier: ViewModifier {
	@Bindable var model: WorkspaceModel
	@Environment(\.openURL) private var openURL

	func body(content: Content) -> some View {
		content.takeoverConfirm(
			item: Binding(get: { model.showsAlertOnFirstScreen ? nil : model.alert }, set: { model.alert = $0 }),
			title: \.title,
			message: \.message,
			cancelTitle: nil
		) { alert in
			if alert.offersRetry {
				ConfirmButton("Cancel", role: .cancel) {}
				ConfirmButton(ErrorAlertWords.retry) { Task { await model.retryFailedAction() } }
			} else if let details = alert.details {
				ConfirmButton(ErrorAlertWords.copyDetails) { ErrorAlertWords.copy(details) }
					.confirmSecondary()
				if let page = ProblemReport.page {
					ConfirmButton(ProblemReport.title) { openURL(page) }
						.confirmSecondary()
				}
				ConfirmButton("Close", role: .cancel) {}
			} else {
				ConfirmButton("Close", role: .cancel) {}
					.accessibilityIdentifier("errorAlert.close")
			}
		}
	}
}

/// What the error alert and the first screen's notice both offer.
enum ErrorAlertWords {
	static let retry = "Try Again"
	static let copyDetails = "Copy Details"

	@MainActor static func copy(_ details: String) {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(details, forType: .string)
	}
}
