import SwiftUI
import VeritasDesign
import VeritasKit

/// Two versions of one budget, each with Keep This One (D85 section 4). The
/// sheet can't be dismissed: the budget stays visible under it, and nothing
/// can be edited until a version is kept.
struct DocumentConflictSheet: View {
	let conflict: DocumentConflict
	let isResolving: Bool
	let keep: (ConflictSide) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text(DocumentWords.conflictTitle(conflict.name))
				.font(.text(.title, weight: .semibold))
			Text(conflict.watchesFolder ? DocumentWords.conflictDetail(setAside: conflict.setAsideName) : DocumentWords.conflictDetailAsking)
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
			HStack(alignment: .top, spacing: Spacing.s4) {
				ForEach(conflict.versions, id: \.side) { version in
					card(version)
				}
			}
		}
		.padding(Spacing.s5)
		.frame(width: 560)
		.interactiveDismissDisabled()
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
				.disabled(isResolving || !version.isReadable)
				.accessibilityIdentifier(version.side == .thisMac ? "conflict.keep.thisMac" : "conflict.keep.other")
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier(version.side == .thisMac ? "conflict.card.thisMac" : "conflict.card.other")
	}
}

extension View {
	/// What a window asks about a budget's file: which version to keep,
	/// whether to open a budget another Mac has open, and whether to watch
	/// its folder.
	func asksAboutDocuments(_ model: WorkspaceModel) -> some View {
		sheet(item: Binding(get: { model.conflict }, set: { _ in })) { conflict in
			DocumentConflictSheet(conflict: conflict, isResolving: model.isResolvingConflict) { side in
				Task { await model.keep(side) }
			}
		}
		.confirmationDialog(
			model.pendingLease?.message ?? "",
			isPresented: Binding(get: { model.pendingLease != nil }, set: { if !$0 { model.pendingLease = nil } }),
			titleVisibility: .visible,
			presenting: model.pendingLease
		) { lease in
			Button(DocumentWords.openReadOnly) {
				Task { await model.openLeased(lease, mode: .readOnly) }
			}
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("lease.readOnly")
			Button(DocumentWords.openAnyway) {
				Task { await model.openLeased(lease, mode: .anyway) }
			}
			.accessibilityIdentifier("lease.anyway")
		}
		.alert(
			model.folderQuestion?.title ?? "",
			isPresented: Binding(get: { model.folderQuestion != nil }, set: { if !$0 { model.folderQuestion = nil } }),
			presenting: model.folderQuestion
		) { question in
			Button(DocumentWords.folderDecline) { model.declineFolder(question) }
				.accessibilityIdentifier("folderGrant.deny")
			Button(DocumentWords.folderAllow) {
				Task { await model.allowFolder(question) }
			}
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("folderGrant.allow")
		} message: { question in
			if let message = question.message {
				Text(message)
			}
		}
	}
}
