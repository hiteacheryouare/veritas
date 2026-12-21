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
				Button("Cancel", role: .cancel) {}
				Button("Try again") { Task { await model.retryFailedAction() } }
			} else if let details = alert.details {
				Button("Copy details") { copy(details) }
					.confirmSecondary()
				Button("Close", role: .cancel) {}
			} else {
				Button("Close", role: .cancel) {}
			}
		}
	}

	private func copy(_ details: String) {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(details, forType: .string)
	}
}
