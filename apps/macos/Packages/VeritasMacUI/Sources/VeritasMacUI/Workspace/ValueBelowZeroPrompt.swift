import SwiftUI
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
			.alert(
				model.valuesBelowZero.first?.message ?? "",
				isPresented: Binding(get: { model.valuesBelowZero.first != nil && model.alert == nil }, set: { if !$0 { model.dismissValueBelowZero() } }),
				presenting: model.valuesBelowZero.first
			) { prompt in
				Button("Update value…") { Task { await model.updateValue(after: prompt) } }
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("valueBelowZero.update")
				Button("Continue", role: .cancel) {}
					.accessibilityIdentifier("valueBelowZero.continue")
			}
			.sheet(item: $model.belowZeroEditor) { editor in
				UpdateValueSheet(model: editor, delete: nil)
			}
	}
}
