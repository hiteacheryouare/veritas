import SwiftUI
import VeritasDesign
import VeritasKit

/// The card for the moment being looked at, or the whole wall, with amounts
/// and names off until turned on. Saving writes the picture as it shows here.
struct WrappedShareSheet: View {
	let card: WrappedShareCard
	let workspace: WorkspaceModel
	@Environment(\.dismissTakeover) private var dismiss

	private static let preview: CGFloat = 0.6
	private static let wallPreview: CGFloat = 0.3

	var body: some View {
		@Bindable var card = card
		TakeoverDialog(card.title) {
			VStack(spacing: Spacing.s4) {
			if card.isWall {
				WrappedExport.wall(card.wallMoments, year: card.year, credit: card.credit)
					.scaleEffect(Self.wallPreview)
					.frame(width: WrappedCanvas.wall.width * Self.wallPreview, height: WrappedCanvas.wall.height * Self.wallPreview)
					.clipShape(RoundedRectangle(cornerRadius: 14))
					.shadow(color: .black.opacity(0.25), radius: 12, y: 4)
					.accessibilityIdentifier("wrapped.share.wall")
			} else if let moment = card.moment {
				WrappedMomentView(moment: moment, style: .card(credit: card.credit))
					.frame(width: WrappedCanvas.card.width, height: WrappedCanvas.card.height)
					.scaleEffect(Self.preview)
					.frame(width: WrappedCanvas.card.width * Self.preview, height: WrappedCanvas.card.height * Self.preview)
					.clipShape(RoundedRectangle(cornerRadius: 14))
					.shadow(color: .black.opacity(0.25), radius: 12, y: 4)
					.accessibilityIdentifier("wrapped.share.card")
			}
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Toggle("Show amounts", isOn: $card.showsAmounts)
					.disabled(!card.hasAmounts)
					.accessibilityIdentifier("wrapped.share.amounts")
				Toggle("Show names", isOn: $card.showsNames)
					.disabled(!card.hasNames)
					.accessibilityIdentifier("wrapped.share.names")
			}
			.toggleStyle(.switch).veritasToggle()
			.frame(maxWidth: .infinity, alignment: .leading)
			}
		} footer: {
			Button("Done") { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("wrapped.share.done")
			Button("Save Image…") {
				Task { await WrappedExport.savePNG(card: card, workspace: workspace) }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("wrapped.share.save")
		}
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.share.sheet")
	}
}
