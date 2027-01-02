import SwiftUI

public struct RibbonBow: View {
	static let width: CGFloat = 12
	static let size = CGSize(width: width, height: width * 0.92)
	static let overhang = CGSize(width: 6, height: 4)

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
	@ViewBuilder public func ribboned(_ isOn: Bool) -> some View {
		if isOn {
			mask {
				Canvas { context, size in
					context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.textPrimary))
					var gap = context
					gap.blendMode = .destinationOut
					gap.translateBy(x: size.width - RibbonBow.width + RibbonBow.overhang.width, y: -RibbonBow.overhang.height)
					gap.scaleBy(x: RibbonBow.width / 64, y: RibbonBow.width / 64)
					gap.fill(RibbonBow.outline, with: .color(.textPrimary))
					gap.stroke(RibbonBow.outline, with: .color(.textPrimary), style: StrokeStyle(lineWidth: 18, lineJoin: .round))
				}
			}
			.overlay(alignment: .topTrailing) { RibbonBow().offset(x: RibbonBow.overhang.width, y: -RibbonBow.overhang.height) }
		} else {
			self
		}
	}
}
