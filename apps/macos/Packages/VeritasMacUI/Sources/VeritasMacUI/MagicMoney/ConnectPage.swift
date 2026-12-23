import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// Magic Money's Connect: an AI app that reads this budget through Veritas,
/// or, without one, a snapshot to paste into any AI chat.
struct ConnectPage: View {
	let workspace: WorkspaceModel
	@State private var snapshot: ShareWithAIModel
	@State private var showsSnapshot = false

	init(workspace: WorkspaceModel, pasteboard: any TextPasteboard = SystemPasteboard()) {
		self.workspace = workspace
		let snapshot = ShareWithAIModel(workspace: workspace, pasteboard: pasteboard)
		snapshot.appendInstructions = true
		_snapshot = State(initialValue: snapshot)
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s6) {
				appCard
				snapshotCard
			}
			.frame(maxWidth: Size.conversation, alignment: .leading)
			.padding(Spacing.s5)
			.frame(maxWidth: .infinity)
		}
		.background(.surfaceWindow)
		.task { await snapshot.loadNames() }
		.task(id: snapshot.options) { await snapshot.refresh() }
		.containerIdentifier("magicMoney.connect")
	}

	private var appCard: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			heading(MagicMoneyWords.connectTitle, line: MagicMoneyWords.connectLine)
				.reportsFrame("connect.heading")
			if let bridge = workspace.bridge {
				AIAppAccessToggle(bridge: bridge, isInCard: true)
				if bridge.isOn {
					AIAppAccessDetails(workspace: workspace, bridge: bridge)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
	}

	private var snapshotCard: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			heading(MagicMoneyWords.snapshotTitle, line: MagicMoneyWords.snapshotLine)
			Explainer("The snapshot is plain text, and the choices below set what it lists.")
			SnapshotChoicesForm(choices: $snapshot.choices, names: snapshot.names, identifierPrefix: "shareWithAI")
			if let problem = snapshot.problem {
				ProblemNote(text: problem)
			}
			if snapshot.transactionsAreCut, let export = snapshot.current {
				Text("\(export.transactionsListed) of \(export.transactionsInRange) transactions listed, newest first.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("shareWithAI.cut")
			}
			buttons
			MoreOptions(MagicMoneyWords.showSnapshot, identifier: "shareWithAI.show", isExpanded: $showsSnapshot) {
				preview
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.containerIdentifier("magicMoney.snapshot")
	}

	private func heading(_ title: String, line: String) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(title)
				.font(.text(.title, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			Text(line)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var buttons: some View {
		HStack(spacing: Spacing.s2) {
			Button(snapshot.copied == .markdown ? MagicMoneyWords.copiedSnapshot : MagicMoneyWords.copySnapshot) {
				snapshot.copy(.markdown)
				AccessibilityNotification.Announcement(MagicMoneyWords.copiedSnapshot).post()
			}
			.buttonStyle(.primary)
			.disabled(snapshot.current == nil)
			.accessibilityIdentifier("shareWithAI.copyMarkdown")
			Button(MagicMoneyWords.pasteReply) { workspace.pasteAIReply() }
				.buttonStyle(.secondary)
				.disabled(workspace.readOnly != nil)
				.accessibilityIdentifier("shareWithAI.pasteReply")
			MoreMenu(identifier: "shareWithAI.more") {
				Button(snapshot.copied == .json ? "Copied JSON" : "Copy JSON") {
					snapshot.copy(.json)
					AccessibilityNotification.Announcement("Copied JSON").post()
				}
				.accessibilityIdentifier("shareWithAI.copyJSON")
				Divider()
				Button("Save as Markdown…") { Task { await save(.markdown) } }
					.accessibilityIdentifier("shareWithAI.saveMarkdown")
				Button("Save as JSON…") { Task { await save(.json) } }
					.accessibilityIdentifier("shareWithAI.saveJSON")
			}
			.disabled(snapshot.current == nil)
		}
	}

	@ViewBuilder private var preview: some View {
		if let preview = snapshot.preview {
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
		} else if snapshot.problem == nil {
			ScreenState(kind: .loading)
				.frame(maxWidth: .infinity, minHeight: 280)
		}
	}

	private func save(_ format: ShareWithAIModel.Format) async {
		guard let text = snapshot.text(format) else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [format == .json ? .json : UTType(filenameExtension: "md") ?? .plainText]
		panel.canCreateDirectories = true
		panel.nameFieldStringValue = snapshot.fileName(format)
		panel.prompt = "Save"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		do {
			try text.write(to: url, atomically: true, encoding: .utf8)
		} catch {
			snapshot.fail(error)
		}
	}
}
