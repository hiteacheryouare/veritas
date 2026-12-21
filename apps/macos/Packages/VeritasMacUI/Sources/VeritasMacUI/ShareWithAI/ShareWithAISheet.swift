import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

struct ShareWithAISheet: View {
	@State private var model: ShareWithAIModel
	@Environment(\.dismissTakeover) private var dismiss

	init(workspace: WorkspaceModel, pasteboard: any TextPasteboard = SystemPasteboard()) {
		_model = State(initialValue: ShareWithAIModel(workspace: workspace, pasteboard: pasteboard))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Share with an AI")
				.font(.text(.title, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			Explainer("This is plain text you paste into an AI yourself. Nothing is sent from here.")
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
		.task { await model.loadNames() }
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
			SnapshotChoicesForm(choices: $model.choices, names: model.names, identifierPrefix: "shareWithAI")
			Toggle("Add proposal instructions", isOn: $model.appendInstructions)
				.help("Adds to the Markdown only.")
				.accessibilityIdentifier("shareWithAI.instructions")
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
			.background(.surfaceField, in: .rect(cornerRadius: Radius.field))
			.accessibilityIdentifier("shareWithAI.preview")
		} else if model.problem == nil {
			ProgressView("Building snapshot").frame(maxWidth: .infinity, minHeight: 280)
		}
	}

	private var buttons: some View {
		HStack {
			Button(model.copied == .markdown ? "Copied Markdown" : "Copy Markdown") { copy(.markdown, announcing: "Copied Markdown") }
				.buttonStyle(.secondary)
				.disabled(model.current == nil)
				.accessibilityIdentifier("shareWithAI.copyMarkdown")
			MoreMenu(identifier: "shareWithAI.more") {
				Button(model.copied == .json ? "Copied JSON" : "Copy JSON") { copy(.json, announcing: "Copied JSON") }
					.accessibilityIdentifier("shareWithAI.copyJSON")
				Divider()
				Button("Save as Markdown…") { Task { await save(.markdown) } }
					.accessibilityIdentifier("shareWithAI.saveMarkdown")
				Button("Save as JSON…") { Task { await save(.json) } }
					.accessibilityIdentifier("shareWithAI.saveJSON")
			}
			.disabled(model.current == nil)
			Spacer()
			Button("Done") { dismiss() }
				.buttonStyle(.primary)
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
