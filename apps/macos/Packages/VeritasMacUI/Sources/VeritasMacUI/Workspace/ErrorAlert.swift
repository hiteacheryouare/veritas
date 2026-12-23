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

	func body(content: Content) -> some View {
		content.takeoverConfirm(
			item: $model.alert,
			title: \.title,
			message: \.message,
			cancelTitle: nil
		) { alert in
			if alert.offersRetry {
				ConfirmButton("Cancel", role: .cancel) {}
				ConfirmButton("Try Again") { Task { await model.retryFailedAction() } }
			} else if let details = alert.details {
				ConfirmButton("Copy Details") { copy(details) }
					.confirmSecondary()
				ConfirmButton("Close", role: .cancel) {}
			} else {
				ConfirmButton("Close", role: .cancel) {}
					.accessibilityIdentifier("errorAlert.close")
			}
		}
	}

	private func copy(_ details: String) {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(details, forType: .string)
	}
}
