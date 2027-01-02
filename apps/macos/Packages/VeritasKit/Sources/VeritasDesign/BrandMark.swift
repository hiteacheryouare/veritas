import SwiftUI

/// The Veritas coin, drawn from design/brand's master geometry. `small`
/// drops the inner ring and thickens the $ for 32 pt and below.
public struct CoinMark: Shape {
	public var small: Bool

	public init(small: Bool = false) {
		self.small = small
	}

	public func path(in rect: CGRect) -> Path {
		BrandPath.coin(small: small).fitted(BrandArtwork.coinViewBox, in: rect)
	}

	public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
		let side = min(proposal.width ?? 32, proposal.height ?? 32)
		return CGSize(width: side, height: side)
	}
}

/// The traced "Veritas" wordmark. It keeps its proportions inside any frame.
public struct Wordmark: Shape {
	public init() {}

	public func path(in rect: CGRect) -> Path {
		BrandPath.wordmark.fitted(BrandArtwork.wordmarkViewBox, in: rect)
	}

	public static let aspectRatio = BrandArtwork.wordmarkViewBox.width / BrandArtwork.wordmarkViewBox.height

	/// The frame that gives the wordmark this cap height. The box runs past the
	/// caps to the deepest overshoot, so it is a little taller than the caps.
	public static func width(capHeight: CGFloat) -> CGFloat {
		BrandArtwork.wordmarkViewBox.width * capHeight / BrandArtwork.capHeight
	}

	public static func height(capHeight: CGFloat) -> CGFloat {
		BrandArtwork.wordmarkViewBox.height * capHeight / BrandArtwork.capHeight
	}
}

/// Lattice & Company's horizontal lockup, the rosette and the full name on one line, as
/// design/brand/lattice draws it. Use this one wherever it fits. It takes its color from
/// the foreground style, with the ampersand lighter.
public struct LatticeLockup: View {
	public static let aspectRatio = LatticePaths.horizontal.aspectRatio

	public init() {}

	public var body: some View {
		LatticeDrawing(paths: .horizontal)
	}
}

/// The same lockup with the name on two lines, for a space too narrow for `LatticeLockup`.
public struct LatticeStackedLockup: View {
	public static let aspectRatio = LatticePaths.stacked.aspectRatio

	public init() {}

	public var body: some View {
		LatticeDrawing(paths: .stacked)
	}
}

private struct LatticePaths {
	let viewBox: CGRect
	let letters: Path
	let ampersand: Path

	var aspectRatio: CGFloat { viewBox.width / viewBox.height }

	init(_ artwork: LatticeArtwork) {
		viewBox = artwork.viewBox
		letters = Path(svg: artwork.letters)
		ampersand = Path(svg: artwork.ampersand)
	}

	static let horizontal = LatticePaths(.horizontal)
	static let stacked = LatticePaths(.stacked)
	static let rosette: Path = {
		let ellipse = Path(ellipseIn: CGRect(x: -250, y: -95, width: 500, height: 190))
		var rings = Path()
		for step in 0..<8 {
			let turn = CGAffineTransform(rotationAngle: Double(step) * .pi / 8)
				.concatenating(CGAffineTransform(translationX: LatticeArtwork.rosetteCenter.x, y: LatticeArtwork.rosetteCenter.y))
			rings.addPath(ellipse, transform: turn)
		}
		return rings.strokedPath(StrokeStyle(lineWidth: LatticeArtwork.rosetteStroke))
	}()
}

private struct LatticeDrawing: View {
	let paths: LatticePaths

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		ZStack {
			LatticePart(path: LatticePaths.rosette, viewBox: paths.viewBox)
			LatticePart(path: paths.letters, viewBox: paths.viewBox)
			LatticePart(path: paths.ampersand, viewBox: paths.viewBox)
				.opacity(contrast == .increased ? 1 : colorScheme == .dark ? 0.75 : 0.4)
		}
		.aspectRatio(paths.aspectRatio, contentMode: .fit)
		.accessibilityElement()
		.accessibilityLabel("Lattice & Company")
		.accessibilityAddTraits(.isImage)
	}
}

private struct LatticePart: Shape {
	let path: Path
	let viewBox: CGRect

	func path(in rect: CGRect) -> Path {
		path.fitted(viewBox, in: rect)
	}
}

/// Coin and wordmark side by side, spaced as design/brand/svg/lockup-horizontal.svg.
/// `capHeight` sets the size; the lockup takes its color from the foreground style.
public struct VeritasLockup: View {
	public var capHeight: CGFloat

	public init(capHeight: CGFloat) {
		self.capHeight = capHeight
	}

	public var body: some View {
		LockupFrame(capHeight: capHeight) { diameter in
			CoinMark(small: diameter < 33)
		} wordmark: {
			Wordmark()
		}
	}

	/// How wide the lockup draws at `capHeight`.
	public static func width(capHeight: CGFloat) -> CGFloat {
		(BrandArtwork.lockupCoinDiameter + BrandArtwork.lockupGap + BrandArtwork.wordmarkViewBox.width) * capHeight / BrandArtwork.capHeight
	}

	/// How tall the lockup draws at `capHeight`: the coin, which stands taller than the caps.
	public static func height(capHeight: CGFloat) -> CGFloat {
		BrandArtwork.lockupCoinDiameter * capHeight / BrandArtwork.capHeight
	}
}

/// The lockup's geometry with any coin and wordmark in it, so the launch
/// animation draws in exactly the place the still lockup does.
struct LockupFrame<Coin: View, Word: View>: View {
	let capHeight: CGFloat
	@ViewBuilder let coin: (CGFloat) -> Coin
	@ViewBuilder let wordmark: () -> Word

	var body: some View {
		let unit = capHeight / BrandArtwork.capHeight
		let box = BrandArtwork.wordmarkViewBox
		let diameter = BrandArtwork.lockupCoinDiameter * unit
		HStack(alignment: .center, spacing: BrandArtwork.lockupGap * unit) {
			coin(diameter)
				.frame(width: diameter, height: diameter)
			wordmark()
				.frame(width: box.width * unit, height: box.height * unit)
				// The wordmark's box runs from cap height to its deepest overshoot; centre on the caps.
				.offset(y: (box.maxY + box.minY + BrandArtwork.capHeight) / 2 * unit)
		}
		.accessibilityElement()
		.accessibilityLabel("Veritas")
	}
}

/// design/brand's stacked lockup: the coin twice the cap height, centred
/// 0.42 cap heights above the wordmark.
public struct VeritasStackedLockup: View {
	public var capHeight: CGFloat

	public init(capHeight: CGFloat) {
		self.capHeight = capHeight
	}

	public var body: some View {
		VStack(spacing: capHeight * 0.42) {
			CoinMark(small: capHeight * 2 < 33)
				.frame(width: capHeight * 2, height: capHeight * 2)
			Wordmark()
				.frame(width: Wordmark.aspectRatio * capHeight, height: capHeight)
		}
		.accessibilityElement()
		.accessibilityLabel("Veritas")
	}
}

enum BrandPath {
	static let fullCoin = Path(svg: BrandArtwork.coin)
	static let smallCoin = Path(svg: BrandArtwork.smallCoin)
	static let wordmark = Path(svg: BrandArtwork.wordmark)
	static let dollar = Path(svg: BrandArtwork.dollar)

	static func coin(small: Bool) -> Path { small ? smallCoin : fullCoin }

	/// The wordmark's letters in reading order, V first. A subpath whose middle
	/// falls inside a letter already found belongs to it: the e's and a's
	/// counters, the i's dot. Letters can't be split by plain overlap, because
	/// the V's serif reaches past where the e begins.
	static let glyphs: [Path] = {
		let parts = wordmark.subpaths.sorted { $0.boundingRect.minX < $1.boundingRect.minX }
		var letters: [(span: ClosedRange<CGFloat>, path: Path)] = []
		for part in parts {
			let box = part.boundingRect
			if let index = letters.firstIndex(where: { $0.span.contains(box.midX) }) {
				let letter = letters[index]
				var path = letter.path
				path.addPath(part)
				letters[index] = (min(letter.span.lowerBound, box.minX)...max(letter.span.upperBound, box.maxX), path)
			} else {
				letters.append((box.minX...box.maxX, part))
			}
		}
		return letters.map(\.path)
	}()
}

extension Path {
	/// Each closed outline on its own.
	var subpaths: [Path] {
		var parts: [Path] = []
		var current = Path()
		forEach { element in
			switch element {
			case .move(let point):
				if !current.isEmpty { parts.append(current) }
				current = Path()
				current.move(to: point)
			case .line(let point):
				current.addLine(to: point)
			case .quadCurve(let point, let control):
				current.addQuadCurve(to: point, control: control)
			case .curve(let point, let control1, let control2):
				current.addCurve(to: point, control1: control1, control2: control2)
			case .closeSubpath:
				current.closeSubpath()
			}
		}
		if !current.isEmpty { parts.append(current) }
		return parts
	}
}

extension Path {
	/// Reads the absolute M, L, H, V, C and Z commands that tools/brand/build-brand.swift and the decorations write.
	init(svg: String) {
		self.init()
		let scanner = Scanner(string: svg)
		scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,")
		func point() -> CGPoint { CGPoint(x: scanner.scanDouble() ?? 0, y: scanner.scanDouble() ?? 0) }
		while let command = scanner.scanCharacter() {
			switch command {
			case "M": move(to: point())
			case "L": addLine(to: point())
			case "H": addLine(to: CGPoint(x: scanner.scanDouble() ?? 0, y: currentPoint?.y ?? 0))
			case "V": addLine(to: CGPoint(x: currentPoint?.x ?? 0, y: scanner.scanDouble() ?? 0))
			case "C":
				let control1 = point(), control2 = point(), end = point()
				addCurve(to: end, control1: control1, control2: control2)
			case "Z": closeSubpath()
			default: return
			}
		}
	}

	func fitted(_ box: CGRect, in rect: CGRect) -> Path {
		let scale = min(rect.width / box.width, rect.height / box.height)
		let x = rect.midX - box.width * scale / 2 - box.minX * scale
		let y = rect.midY - box.height * scale / 2 - box.minY * scale
		return applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y))
	}
}
