import SwiftUI
import VeritasDesign
import VeritasKit

/// The budget's file is gone, in the Trash or can't be written. It fills the window until the
/// file is safe again or the budget is closed.
struct DocumentTroubleView: View {
	let model: WorkspaceModel
	let trouble: DocumentTrouble
	@State private var isClosing = false
	@FocusState private var isPrimaryFocused: Bool

	private typealias Words = DocumentWords.Trouble

	var body: some View {
		CriticalTakeover(
			tone: trouble.isCleared ? .success : .danger,
			symbol: trouble.isCleared ? "checkmark.circle.fill" : "xmark.octagon.fill",
			title: trouble.title, message: trouble.message
		) {
			if !trouble.isCleared { facts }
		} ways: {
			if trouble.isCleared {
				Button { model.troubleSeen() } label: { wide(Words.carryOn) }
					.buttonStyle(.primary)
					.controlSize(.extraLarge)
					.keyboardShortcut(.defaultAction)
					.focused($isPrimaryFocused)
					.accessibilityIdentifier("trouble.continue")
			} else {
				ways
			}
		} details: {
			if !trouble.isCleared, let file = model.overview?.document {
				Details(.document, identifier: "trouble.details") {
					VStack(alignment: .leading, spacing: Spacing.s0) {
						Text(Words.budgetFile)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
						Text(file.path(percentEncoded: false))
							.textSelection(.enabled)
							.fixedSize(horizontal: false, vertical: true)
					}
					.accessibilityElement(children: .combine)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
			}
		}
		.takeoverConfirm(Words.closeTitle(trouble.notice), isPresented: $isClosing, message: Words.closeMessage(trouble.notice), cancelTakesReturn: true) {
			ConfirmButton(Words.close) { Task { await model.closeBudget() } }
				.accessibilityIdentifier("trouble.close.confirm")
		}
		.takeoverConfirm(
			Words.closeTitle(trouble.notice),
			isPresented: Binding(get: { model.isAskingToReplaceDeleted }, set: { if !$0 { model.answerReplacingDeleted(false) } }),
			message: Words.closeMessage(trouble.notice), cancelTakesReturn: true
		) {
			ConfirmButton(Words.close) { model.answerReplacingDeleted(true) }
				.accessibilityIdentifier("trouble.replace.confirm")
		}
		.windowDismissBehavior(trouble.isDeleted ? .disabled : .automatic)
		.onAppear { isPrimaryFocused = true }
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			Task { await model.retrySave(quietly: true) }
		}
		.task(id: trouble.isCleared) {
			while !trouble.isCleared, !Task.isCancelled {
				try? await Task.sleep(for: .seconds(10))
				if !Task.isCancelled { await model.retrySave(quietly: true) }
			}
		}
		.containerIdentifier("documentTrouble")
	}

	private var facts: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			CriticalFact(safe: Words.safe)
			CriticalFact(atRisk: Words.risk(notice: trouble.notice, lastSaved: trouble.state?.lastSaved, changes: trouble.state?.unsavedChanges))
			if let triedAt = trouble.triedAt {
				Text(Words.triedAgain(triedAt))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("trouble.triedAgain")
			}
		}
		.padding(Spacing.s4)
		.cardSurface()
	}

	@ViewBuilder private var ways: some View {
		switch trouble.notice {
		case .inTrash where trouble.state?.canPutBack == true:
			primary(Words.putBack, id: "trouble.putBack") { await model.putBackDocument() }
			secondary(Words.saveElsewhere, id: "trouble.saveElsewhere") { await model.saveElsewhere() }
		case .deleted:
			primary(Words.saveElsewhere, id: "trouble.saveElsewhere") { await model.saveElsewhere() }
		case .inTrash, .missing, .replaced, .changedOnDisk, .diverged, .cloudConflict:
			primary(Words.saveElsewhere, id: "trouble.saveElsewhere") { await model.saveElsewhere() }
			secondary(Words.tryAgain, id: "trouble.tryAgain") { await model.retrySave() }
		default:
			primary(Words.tryAgain, id: "trouble.tryAgain") { await model.retrySave() }
			secondary(Words.saveElsewhere, id: "trouble.saveElsewhere") { await model.saveElsewhere() }
		}
		Button(Words.close) {
			if trouble.asksBeforeClosing {
				isClosing = true
			} else {
				Task { await model.closeBudget() }
			}
		}
		.buttonStyle(.ghost)
		.disabled(model.isFixingTrouble)
		.accessibilityIdentifier("trouble.close")
	}

	private func primary(_ title: String, id: String, run: @escaping () async -> Void) -> some View {
		Button { Task { await run() } } label: { wide(title) }
			.buttonStyle(.primary)
			.controlSize(.extraLarge)
			.keyboardShortcut(.defaultAction)
			.focused($isPrimaryFocused)
			.disabled(model.isFixingTrouble)
			.accessibilityIdentifier(id)
	}

	private func secondary(_ title: String, id: String, run: @escaping () async -> Void) -> some View {
		Button { Task { await run() } } label: { wide(title) }
			.buttonStyle(.secondary)
			.disabled(model.isFixingTrouble)
			.accessibilityIdentifier(id)
	}

	private func wide(_ title: String) -> some View {
		Text(title).frame(maxWidth: .infinity)
	}
}
