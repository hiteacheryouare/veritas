import AppKit
import Charts
import SwiftUI
import VeritasDesign

/// How a bar tells itself apart without colour, with Differentiate Without Color on:
/// solid, a soft fill inside an edge, or the overspent hatch inside an edge.
enum BarFill: Hashable {
	case solid
	case outlined(edge: Color)
	case hatched(edge: Color)
}

extension BarFill {
	/// Expenses beside income: a soft bar inside an edge with Differentiate Without Color on.
	static func expenses(withoutColor: Bool) -> (color: Color, fill: BarFill) {
		withoutColor ? (.chartExpenseSoft, .outlined(edge: .chartEdge(.chartExpense))) : (.chartExpense, .solid)
	}
}

/// A bar less a point on each side, the inside of an outlined or hatched bar.
struct InsetBar: Shape {
	func path(in rect: CGRect) -> Path {
		Path(rect.insetBy(dx: min(1, rect.width / 4), dy: min(1, rect.height / 4)))
	}
}

/// One month's bar for a series beside others, drawn in `fill`'s way.
struct StyledBar: ChartContent {
	let month: String
	let amount: Double
	let series: String
	let color: Color
	var fill: BarFill = .solid
	var width: MarkDimension = .automatic

	var body: some ChartContent {
		switch fill {
		case .solid:
			mark.foregroundStyle(color)
		case .outlined(let edge):
			mark.foregroundStyle(edge)
			mark.foregroundStyle(Color.surfaceGrouped).clipShape(InsetBar()).accessibilityHidden(true)
			mark.foregroundStyle(color).clipShape(InsetBar()).accessibilityHidden(true)
		case .hatched(let edge):
			mark.foregroundStyle(edge)
			mark.foregroundStyle(Color.surfaceGrouped).clipShape(InsetBar()).accessibilityHidden(true)
			mark.foregroundStyle(ChartHatch.paint(color)).clipShape(InsetBar()).accessibilityHidden(true)
		}
	}

	private var mark: some ChartContent {
		BarMark(x: .value("Month", month), y: .value("Amount", amount), width: width, stacking: .unstacked)
			.position(by: .value("Series", series))
	}
}

/// The diagonal stripes DrainBar draws on an overspent envelope, as a paint a chart mark can take.
enum ChartHatch {
	static func paint(_ color: Color) -> ImagePaint {
		let stripe = NSColor(color)
		let tile = NSImage(size: CGSize(width: 6, height: 6), flipped: false) { rect in
			let path = NSBezierPath()
			path.move(to: CGPoint(x: -1, y: -1))
			path.line(to: CGPoint(x: rect.maxX + 1, y: rect.maxY + 1))
			path.move(to: CGPoint(x: -1, y: rect.maxY - 1))
			path.line(to: CGPoint(x: 1, y: rect.maxY + 1))
			path.move(to: CGPoint(x: rect.maxX - 1, y: -1))
			path.line(to: CGPoint(x: rect.maxX + 1, y: 1))
			path.lineWidth = 2
			stripe.setStroke()
			path.stroke()
			return true
		}
		return ImagePaint(image: Image(nsImage: tile))
	}
}
