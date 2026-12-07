import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

struct ShareWithAISheet: View {
	@State private var model: ShareWithAIModel
	@Environment(\.dismiss) private var dismiss

	init(workspace: WorkspaceModel, pasteboard: any TextPasteboard = SystemPasteboard()) {
		_model = State(initialValue: ShareWithAIModel(workspace: workspace, pasteboard: pasteboard))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Share with an AI")
				.font(.text(.title, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			choices
			preview
			if let problem = model.problem {
				ProblemNote(text: problem)
			}
			if model.transactionsAreCut, let export = model.current {
				Text("\(export.transactionsListed) of \(export.transactionsInRange) transactions listed, newest first.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("shareWithAI.cut")
			}
			buttons
		}
		.padding(Spacing.s5)
		.frame(width: 620)
		.task(id: model.options) { await model.refresh() }
		.background {
			Button("Close", action: { dismiss() })
				.keyboardShortcut(.cancelAction)
				.opacity(0)
				.accessibilityHidden(true)
		}
		.containerIdentifier("sheet.shareWithAI")
	}

	private var choices: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Toggle("Hide payee names", isOn: $model.hidePayees)
				.accessibilityIdentifier("shareWithAI.hidePayees")
			Toggle("Hide notes", isOn: $model.hideNotes)
				.accessibilityIdentifier("shareWithAI.hideNotes")
			Picker("Amounts", selection: $model.amounts) {
				Text("Exact").tag(AiSnapshotAmounts.exact)
				Text("Nearest 10").tag(AiSnapshotAmounts.roundTo10)
				Text("Nearest 100").tag(AiSnapshotAmounts.roundTo100)
			}
			.accessibilityIdentifier("shareWithAI.amounts")
			HStack {
				Toggle("Transactions", isOn: $model.includesTransactions)
					.accessibilityIdentifier("shareWithAI.transactions")
				Picker("Range", selection: $model.transactionMonths) {
					Text("This month").tag(UInt32(1))
					Text("Last 3 months").tag(UInt32(3))
					Text("Last 6 months").tag(UInt32(6))
					Text("Last 12 months").tag(UInt32(12))
				}
				.labelsHidden()
				.fixedSize()
				.disabled(!model.includesTransactions)
				.accessibilityIdentifier("shareWithAI.range")
			}
		}
	}

	@ViewBuilder private var preview: some View {
		if let preview = model.preview {
			ScrollView([.vertical, .horizontal]) {
				Text(preview.isCut ? preview.text + "\n…" : preview.text)
					.font(.mono(.caption))
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(Spacing.s3)
			}
			.frame(height: 280)
			.background(.surfaceField, in: .rect(cornerRadius: 6))
			.accessibilityIdentifier("shareWithAI.preview")
		} else if model.problem == nil {
			ProgressView("Building snapshot").frame(maxWidth: .infinity, minHeight: 280)
		}
	}

	private var buttons: some View {
		HStack {
			Button(model.copied == .markdown ? "Copied Markdown" : "Copy Markdown") { copy(.markdown, announcing: "Copied Markdown") }
				.disabled(model.current == nil)
				.accessibilityIdentifier("shareWithAI.copyMarkdown")
			Button(model.copied == .json ? "Copied JSON" : "Copy JSON") { copy(.json, announcing: "Copied JSON") }
				.disabled(model.current == nil)
				.accessibilityIdentifier("shareWithAI.copyJSON")
			Menu("Save…") {
				Button("Markdown…") { Task { await save(.markdown) } }
				Button("JSON…") { Task { await save(.json) } }
			}
			.fixedSize()
			.disabled(model.current == nil)
			.accessibilityIdentifier("shareWithAI.save")
			Spacer()
			Button("Done") { dismiss() }
				.buttonStyle(.borderedProminent)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("shareWithAI.done")
		}
	}

	private func copy(_ format: ShareWithAIModel.Format, announcing message: String) {
		model.copy(format)
		AccessibilityNotification.Announcement(message).post()
	}

	private func save(_ format: ShareWithAIModel.Format) async {
		guard let text = model.text(format) else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [format == .json ? .json : UTType(filenameExtension: "md") ?? .plainText]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = model.fileName(format)
		panel.prompt = "Save"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		do {
			try text.write(to: url, atomically: true, encoding: .utf8)
		} catch {
			model.fail(error)
		}
	}
}
