import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A gift or transit card's number or PIN, hidden until it's asked for (design/components.md, Private details).
struct PrivateRow: View {
	let title: String
	let field: CardDetailField
	let cardID: String
	let workspace: WorkspaceModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	/// A number too long for the line goes under it, and its buttons stay where they were.
	static let height = Size.controlXL - Spacing.s3

	private var secrets: CardSecrets { workspace.cardSecrets }

	var body: some View {
		let digits = secrets.shown(field, on: cardID)
		VStack(alignment: .leading, spacing: 0) {
			ViewThatFits(in: .horizontal) {
				HStack(spacing: Spacing.s2) {
					label
					Spacer(minLength: Spacing.s3)
					value(digits).fixedSize()
					buttons(isShown: digits != nil)
				}
				VStack(alignment: .leading, spacing: 0) {
					HStack(spacing: Spacing.s2) {
						label
						Spacer(minLength: Spacing.s3)
						buttons(isShown: digits != nil)
					}
					.frame(height: Self.height)
					value(digits).fixedSize(horizontal: false, vertical: true)
				}
			}
			.frame(minHeight: Self.height)
			if secrets.isDamaged(field, on: cardID) {
				ProblemNote(text: WalletFormWords.detailDamaged)
					.padding(.bottom, Spacing.s2)
			}
		}
		.font(.text(.body))
		.motion(.fast, value: digits)
		.containerIdentifier("card.\(field)")
		.accessibilityLabel(title)
	}

	private var label: some View {
		Text(title)
			.foregroundStyle(.textSecondary)
			.accessibilityHidden(true)
	}

	@ViewBuilder private func value(_ digits: String?) -> some View {
		if let digits {
			Text(CardSecrets.grouped(digits))
				.monospacedDigit()
				.foregroundStyle(.textPrimary)
				.textSelection(.disabled)
				.accessibilityLabel("\(title), \(CardSecrets.spelled(digits))")
				.motionTransition(.fade)
		} else {
			PrivateDots(title: title)
				.motionTransition(.fade)
		}
	}

	private func buttons(isShown: Bool) -> some View {
		HStack(spacing: 0) {
			Button(isShown ? WalletFormWords.hide : WalletFormWords.show) {
				if isShown { secrets.hide(field, on: cardID) } else { show() }
			}
			.accessibilityIdentifier("card.\(field).show")
			Button(WalletFormWords.copy) {
				Task { await workspace.copyCardDetail(field, of: cardID, toasts: toasts, fromMenu: false) }
			}
			.accessibilityIdentifier("card.\(field).copy")
		}
		.buttonStyle(.ghost)
		.controlSize(.small)
		.padding(.trailing, -Spacing.s2)
	}

	private func show() {
		Task {
			await secrets.show(field, on: cardID)
			if secrets.shown(field, on: cardID) != nil { AccessibilityNotification.Announcement(WalletFormWords.spokenShown).post() }
		}
	}
}

/// Always eight, so they don't give away the length.
struct PrivateDots: View {
	let title: String

	var body: some View {
		Text(verbatim: String(repeating: "•", count: 8))
			.foregroundStyle(.textSecondary)
			.accessibilityLabel(WalletFormWords.spokenHidden(title))
	}
}
