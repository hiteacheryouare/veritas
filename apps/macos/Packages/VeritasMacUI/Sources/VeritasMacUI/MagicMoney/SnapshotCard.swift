import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// A snapshot to paste into any AI chat, for an AI app that can't connect.
struct SnapshotCard: View {
	let workspace: WorkspaceModel
	let names: BudgetNames
	/// Copying the snapshot is the page's main action until an AI app can connect.
	let isPrimary: Bool
	let proposals: ProposalsModel
	let pasteReply: () -> Void
	let openReply: () -> Void
	@State private var snapshot: ShareWithAIModel
	@State private var showsSnapshot = false

	init(workspace: WorkspaceModel, names: BudgetNames, isPrimary: Bool, proposals: ProposalsModel, pasteReply: @escaping () -> Void, openReply: @escaping () -> Void, pasteboard: any TextPasteboard = SystemPasteboard()) {
		self.workspace = workspace
		self.names = names
		self.isPrimary = isPrimary
		self.proposals = proposals
		self.pasteReply = pasteReply
		self.openReply = openReply
		let snapshot = ShareWithAIModel(workspace: workspace, pasteboard: pasteboard)
		snapshot.appendInstructions = true
		_snapshot = State(initialValue: snapshot)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(MagicMoneyWords.snapshotTitle)
					.font(.text(.title, weight: .semibold))
					.accessibilityAddTraits(.isHeader)
				Text(MagicMoneyWords.snapshotLine)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			SnapshotChoicesOptions(title: MagicMoneyWords.whatItIncludes, choices: $snapshot.choices, names: names, identifierPrefix: "shareWithAI")
			if let problem = snapshot.problem {
				ProblemNote(text: problem)
			}
			if snapshot.transactionsAreCut, let export = snapshot.current {
				Text("The snapshot lists the newest \(export.transactionsListed) of the \(export.transactionsInRange) transactions in this range.")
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
		.task(id: SnapshotState(options: snapshot.options, changeCount: workspace.changeCount)) { await snapshot.refresh() }
		.reportsFrame("magicMoney.snapshot")
		.containerIdentifier("magicMoney.snapshot")
	}

	private var buttons: some View {
		HStack(spacing: Spacing.s2) {
			Button(snapshot.copied == .markdown ? MagicMoneyWords.copiedSnapshot : MagicMoneyWords.copySnapshot) {
				snapshot.copy(.markdown)
				AccessibilityNotification.Announcement(MagicMoneyWords.copiedSnapshot).post()
			}
			.buttonStyle(isPrimary ? .primary : .secondary)
			.disabled(snapshot.current == nil)
			.accessibilityIdentifier("shareWithAI.copyMarkdown")
			BusyButton(MagicMoneyWords.pasteReply, isBusy: proposals.isImporting, action: pasteReply)
				.buttonStyle(.secondary)
				.disabled(workspace.readOnly != nil)
				.accessibilityIdentifier("shareWithAI.pasteReply")
			MoreMenu(identifier: "shareWithAI.more", isGlass: true) {
				Button(snapshot.copied == .json ? "Copied JSON" : "Copy JSON") {
					snapshot.copy(.json)
					AccessibilityNotification.Announcement("Copied JSON").post()
				}
				.disabled(snapshot.current == nil)
				.accessibilityIdentifier("shareWithAI.copyJSON")
				Button("Save as Markdown…") { Task { await save(.markdown) } }
					.disabled(snapshot.current == nil)
					.accessibilityIdentifier("shareWithAI.saveMarkdown")
				Button("Save as JSON…") { Task { await save(.json) } }
					.disabled(snapshot.current == nil)
					.accessibilityIdentifier("shareWithAI.saveJSON")
				Divider()
				Button(MagicMoneyWords.openReply, action: openReply)
					.disabled(workspace.readOnly != nil)
					.accessibilityIdentifier("suggestions.open")
				Button(MagicMoneyWords.copyInstructions) { proposals.copyInstructions() }
					.accessibilityIdentifier("suggestions.copyInstructions")
			}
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

private struct SnapshotState: Equatable {
	let options: AiSnapshotOptions
	let changeCount: Int
}
