import SwiftUI
import VeritasDesign
import VeritasKit

/// The two choices for a PDF of one year's Wrapped, then the save panel.
struct WrappedPDFSheet: View {
	let workspace: WorkspaceModel
	@State private var model: WrappedModel
	@State private var choice = WrappedPDFChoice()
	@Environment(\.dismiss) private var dismiss

	init(workspace: WorkspaceModel, year: Int32) {
		self.workspace = workspace
		_model = State(initialValue: WrappedModel(workspace: workspace, year: year))
	}

	var body: some View {
		@Bindable var choice = choice
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Save \(String(model.year)) as PDF")
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.accessibilityAddTraits(.isHeader)
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Toggle("Show amounts", isOn: $choice.showsAmounts)
					.accessibilityIdentifier("wrapped.pdf.amounts")
				Toggle("Show names", isOn: $choice.showsNames)
					.accessibilityIdentifier("wrapped.pdf.names")
			}
			.toggleStyle(.switch)
			HStack {
				Spacer()
				Button("Done") { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("wrapped.pdf.done")
				Button("Save PDF…") {
					Task { await WrappedExport.savePDF(model: model, choice: choice, workspace: workspace) }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(model.report == nil)
				.accessibilityIdentifier("wrapped.pdf.save")
			}
		}
		.padding(Spacing.s5)
		.frame(width: 340)
		.task { await model.load() }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.pdf.sheet")
	}
}
