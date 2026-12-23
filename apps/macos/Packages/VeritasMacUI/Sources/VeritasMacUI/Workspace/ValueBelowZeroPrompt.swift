import SwiftUI
import VeritasDesign
import VeritasKit

extension View {
	/// VAL-8.4: after a saved row leaves a valued account below 0.
	func valueBelowZeroPrompt(model: WorkspaceModel) -> some View {
		modifier(ValueBelowZeroPrompt(model: model))
	}
}

private struct ValueBelowZeroPrompt: ViewModifier {
	@Bindable var model: WorkspaceModel

	func body(content: Content) -> some View {
		content
			.takeoverConfirm(
				item: Binding(get: { model.alert == nil ? model.valuesBelowZero.first : nil }, set: { if $0 == nil { model.dismissValueBelowZero() } }),
				title: \.message,
				cancelTitle: nil
			) { prompt in
				ConfirmButton("Continue", role: .cancel) {}
					.accessibilityIdentifier("valueBelowZero.continue")
				ConfirmButton("Update Value…") {
					Task { await model.updateValue(after: prompt) }
				}
				.accessibilityIdentifier("valueBelowZero.update")
			}
			.takeover(item: $model.belowZeroEditor, size: .small) { editor in
				UpdateValueSheet(model: editor, delete: nil)
			}
	}
}
