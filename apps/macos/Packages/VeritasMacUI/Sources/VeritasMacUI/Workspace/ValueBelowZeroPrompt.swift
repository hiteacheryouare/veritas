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
				model.valuesBelowZero.first?.message ?? "",
				isPresented: Binding(get: { model.valuesBelowZero.first != nil && model.alert == nil }, set: { if !$0 { model.dismissValueBelowZero() } }),
				cancelTitle: nil
			) {
				Button("Continue", role: .cancel) {}
					.accessibilityIdentifier("valueBelowZero.continue")
				Button("Update value…") {
					if let prompt = model.valuesBelowZero.first { Task { await model.updateValue(after: prompt) } }
				}
				.accessibilityIdentifier("valueBelowZero.update")
			}
			.takeover(item: $model.belowZeroEditor, size: .small) { editor in
				UpdateValueSheet(model: editor, delete: nil)
			}
	}
}
