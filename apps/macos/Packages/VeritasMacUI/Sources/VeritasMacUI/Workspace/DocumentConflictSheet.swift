import SwiftUI
import VeritasDesign
import VeritasKit

/// Two versions of one budget, each with Keep This One (D85 section 4). It fills the window,
/// and nothing can be edited until a version is kept or the budget is closed.
struct DocumentConflictSheet: View {
	let conflict: DocumentConflict
	let isResolving: Bool
	let close: () -> Void
	let keep: (ConflictSide) -> Void

	var body: some View {
		CriticalTakeover(
			tone: .warning, symbol: "doc.on.doc.fill", title: DocumentWords.conflictTitle(conflict.name),
			message: conflict.watchesFolder ? DocumentWords.conflictDetail(setAside: conflict.setAsideName) : DocumentWords.conflictDetailAsking
		) {
			HStack(alignment: .top, spacing: Spacing.s4) {
				ForEach(conflict.versions, id: \.side) { version in
					card(version)
				}
			}
			.fixedSize(horizontal: false, vertical: true)
		} ways: {
			Button(DocumentWords.Trouble.close, action: close)
				.buttonStyle(.ghost)
				.disabled(isResolving)
				.accessibilityIdentifier("conflict.close")
		}
		.containerIdentifier("conflictSheet")
	}

	private func card(_ version: ConflictVersion) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(version.side == .thisMac ? DocumentWords.thisMac : version.device)
				.font(.text(.heading, weight: .semibold))
			if version.side == .thisMac {
				Text(version.device)
					.foregroundStyle(.textSecondary)
			} else if let fileName = version.fileName {
				Text(fileName)
					.foregroundStyle(.textSecondary)
					.lineLimit(2)
					.truncationMode(.middle)
			}
			Text(DocumentWords.saved(version.savedAt))
			Text(DocumentWords.transactions(version.transactions))
				.monospacedDigit()
			Spacer(minLength: Spacing.s2)
			Button(DocumentWords.keepThisOne) { keep(version.side) }
				.buttonStyle(.secondary)
				.disabled(isResolving || !version.isReadable)
				.accessibilityIdentifier(version.side == .thisMac ? "conflict.keep.thisMac" : "conflict.keep.other")
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
		.cardSurface()
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(version.side == .thisMac ? "conflict.card.thisMac" : "conflict.card.other")
	}
}

extension View {
	/// What a window asks about a budget's file: which version to keep,
	/// whether to open a budget another Mac has open, and whether to watch
	/// its folder.
	func asksAboutDocuments(_ model: WorkspaceModel) -> some View {
		@Bindable var model = model
		return takeover(item: Binding(get: { model.conflict }, set: { _ in }), size: .window) { conflict in
			DocumentConflictSheet(conflict: conflict, isResolving: model.isResolvingConflict) {
				Task { await model.closeBudget() }
			} keep: { side in
				Task { await model.keep(side) }
			}
		}
		.takeover(item: Binding(get: { model.trouble }, set: { _ in }), size: .window) { trouble in
			DocumentTroubleView(model: model, trouble: model.trouble ?? trouble)
		}
		.takeoverConfirm(
			item: $model.pendingLease,
			title: \.message,
			message: \.detail
		) { lease in
			ConfirmButton(DocumentWords.openAnyway) {
				Task { await model.openLeased(lease, mode: .anyway) }
			}
			.confirmSecondary()
			.accessibilityIdentifier("lease.anyway")
			ConfirmButton(DocumentWords.openReadOnly) {
				Task { await model.openLeased(lease, mode: .readOnly) }
			}
			.accessibilityIdentifier("lease.readOnly")
		}
		.takeoverConfirm(
			item: $model.folderQuestion,
			title: \.title,
			message: \.message,
			cancelTitle: nil
		) { question in
			ConfirmButton(DocumentWords.folderDecline) { model.declineFolder(question) }
				.confirmSecondary()
				.accessibilityIdentifier("folderGrant.deny")
			ConfirmButton(DocumentWords.folderAllow) {
				Task { await model.allowFolder(question) }
			}
			.accessibilityIdentifier("folderGrant.allow")
		}
	}
}
