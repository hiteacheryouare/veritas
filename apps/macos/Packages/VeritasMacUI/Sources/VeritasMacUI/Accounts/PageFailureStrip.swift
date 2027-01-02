import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// A page of the register that couldn't be read, said where its rows would be
/// (design/components.md, "When figures can't load"). It stands in the table's scroll view,
/// so a scroll that starts on it still moves the rows.
final class PageFailureStrip: NSView {
	/// Two rows of the table, less the hairline under them.
	static let height: CGFloat = 63

	private struct Content: View {
		let failure: LoadFailure
		let retry: () async -> Void

		var body: some View {
			LoadFailureView(failure: failure, place: .card, identifier: "register.pageFailure", retry: retry)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background(.surfaceField)
		}
	}

	private var hosting: NSHostingView<AnyView>?

	override var isFlipped: Bool { true }

	/// `gap` is every missing row and `visible` the rows' part of the scroll view, both in its space.
	func show(_ failure: LoadFailure, over gap: CGRect, within visible: CGRect, retry: @escaping () async -> Void) {
		let content = Content(failure: failure, retry: retry)
		if let hosting {
			hosting.rootView = AnyView(content.veritasRootTint())
		} else {
			let hosting = NSHostingView(rootView: AnyView(content.veritasRootTint()))
			hosting.sizingOptions = []
			hosting.safeAreaRegions = []
			clipsToBounds = true
			addSubview(hosting)
			self.hosting = hosting
		}
		let whole = min(gap.height, Self.height)
		let shown = gap.intersection(visible)
		frame = CGRect(x: shown.minX, y: shown.minY, width: shown.width, height: min(shown.height, whole))
		let isLeavingUnderTheHeader = gap.minY < visible.minY
		hosting?.frame = CGRect(x: 0, y: isLeavingUnderTheHeader ? frame.height - whole : 0, width: frame.width, height: whole)
	}
}
