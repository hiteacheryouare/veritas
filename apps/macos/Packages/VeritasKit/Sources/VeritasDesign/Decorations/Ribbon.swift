import SwiftUI

/// A tied bow in the accent.
public struct RibbonBow: View {
	static let width: CGFloat = 12
	static let size = CGSize(width: width, height: width * 0.92)

	private static let loops = Path(svg: "M31 26C24 10 6 6 5 16C4 27 20 31 31 28ZM33 26C40 10 58 6 59 16C60 27 44 31 33 28Z")
	private static let tails = Path(svg: "M29 27L16 54L24 51L29 57L34 31ZM35 27L48 54L40 51L35 57L30 31Z")
	private static let knot = Path(svg: "M26 20H38V33H26Z")

	public init() {}

	static var outline: Path { loops.union(tails).union(knot) }

	public var body: some View {
		Canvas { context, size in
			var grid = context
			grid.scaleBy(x: size.width / 64, y: size.width / 64)
			grid.fill(Self.outline, with: .color(.accent))
			grid.stroke(Self.knot, with: .color(.accentSoft), lineWidth: 3)
		}
		.frame(width: Self.size.width, height: Self.size.height)
		.accessibilityHidden(true)
	}
}

extension View {
	/// Ties a bow on the top corner of a small icon, which makes room for it.
	@ViewBuilder public func ribboned(_ isOn: Bool) -> some View {
		if isOn {
			overlay(alignment: .topTrailing) {
				Canvas { context, size in
					var grid = context
					let scale = RibbonBow.width / 64
					grid.translateBy(x: (size.width - RibbonBow.size.width) / 2, y: (size.height - RibbonBow.size.height) / 2)
					grid.scaleBy(x: scale, y: scale)
					grid.fill(RibbonBow.outline, with: .color(.accent))
					grid.stroke(RibbonBow.outline, with: .color(.accent), style: StrokeStyle(lineWidth: 14, lineJoin: .round))
				}
				.frame(width: RibbonBow.width + 6, height: RibbonBow.width + 6)
				.offset(x: 9, y: -7)
				.blendMode(.destinationOut)
			}
			.compositingGroup()
			.overlay(alignment: .topTrailing) { RibbonBow().offset(x: 6, y: -4) }
		} else {
			self
		}
	}
}
