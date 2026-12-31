import AppKit
import SwiftUI
import VeritasDesign

/// The current row's fill: neutral, inset like the system's highlight. A sidebar
/// list on macOS 27 doesn't draw `listRowBackground`, so the row's own content draws it.
/// Every row also carries `NoRowHighlight`, so its list never draws the system's.
struct CurrentRowFill: ViewModifier {
	let isCurrent: Bool

	func body(content: Content) -> some View {
		content
			.frame(maxWidth: .infinity, alignment: .leading)
			.background {
				NoRowHighlight()
					.accessibilityHidden(true)
				if isCurrent {
					RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
						.fill(.surfaceSelected)
						.padding(.horizontal, -Spacing.s2)
						.padding(.vertical, -Spacing.s1)
				}
			}
	}
}

/// A selected `Table` row's fill, drawn from its first column: the same neutral fill, across
/// the whole row less 10 pt at each end, as the system's own highlight is. The row's width is the
/// table's own, so a scroll bar that takes room is allowed for.
struct TableRowFill: ViewModifier {
	let isSelected: Bool
	@State private var span: NoRowHighlight.Span?

	func body(content: Content) -> some View {
		content
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(alignment: .topLeading) {
				NoRowHighlight { span = $0 }
					.accessibilityHidden(true)
				if isSelected, let span {
					RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
						.fill(.surfaceSelected)
						.frame(width: max(0, span.row.width - 2 * Self.inset), height: span.row.height)
						.offset(x: Self.inset - span.cell.minX, y: -span.cell.minY)
						.allowsHitTesting(false)
				}
			}
	}

	static let inset: CGFloat = 10
}

/// Turns off the system highlight of the table its row is in. It sits in every row, and a new
/// table brings new rows, so whichever table SwiftUI builds is the one turned off, and no other.
/// Selection itself, and every key and accessibility behaviour that comes with it, stays the table's.
struct NoRowHighlight: NSViewRepresentable {
	/// Where this view sits in its row, and the row's own size, in the row's coordinates.
	struct Span: Equatable {
		let cell: CGRect
		let row: CGSize
	}

	var spans: ((Span) -> Void)?

	func makeNSView(context: Context) -> Anchor { Anchor() }

	func updateNSView(_ view: Anchor, context: Context) {
		view.spans = spans
		view.apply()
	}

	final class Anchor: NSView {
		var spans: ((Span) -> Void)?
		private var reported: Span?

		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		override func viewDidMoveToSuperview() {
			super.viewDidMoveToSuperview()
			apply()
		}

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			apply()
		}

		override func setFrameSize(_ size: NSSize) {
			super.setFrameSize(size)
			apply()
		}

		override func layout() {
			super.layout()
			apply()
		}

		var table: NSTableView? { ancestor(NSTableView.self) }

		func apply() {
			if let table, table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
			guard let spans, let row = ancestor(NSTableRowView.self) else { return }
			var cell = convert(bounds, to: row)
			if !row.isFlipped { cell.origin.y = row.bounds.height - cell.maxY }
			let span = Span(cell: cell, row: row.bounds.size)
			guard span != reported else { return }
			reported = span
			DispatchQueue.main.async { spans(span) }
		}

		private func ancestor<T: NSView>(_ type: T.Type) -> T? {
			sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? T }.first
		}
	}
}
