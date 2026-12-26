import CoreGraphics
import Foundation

/// Draws card art into a CoreGraphics context. In the app this sits behind a SwiftUI `Canvas`.
public enum CardCanvas {
	/// `context` is y down with the card's 856 by 540 mapped onto the target.
	/// A line far under a pixel is left out, so a small card stays clean.
	public static func draw(_ marks: [CardMark], in context: CGContext, pixelsPerUnit: CGFloat) {
		for mark in marks {
			switch mark {
			case .fill(let path, let ink, let opacity, let evenOdd):
				context.addPath(path)
				context.setFillColor(color(ink, opacity))
				context.fillPath(using: evenOdd ? .evenOdd : .winding)
			case .line(let path, let ink, let width, let opacity, let dash, let round):
				guard width * pixelsPerUnit > 0.16 else { continue }
				context.addPath(path)
				context.setStrokeColor(color(ink, opacity))
				context.setLineWidth(width)
				context.setLineCap(round ? .round : .butt)
				context.setLineJoin(.round)
				context.setLineDash(phase: 0, lengths: dash)
				context.strokePath()
			case .lamp(let center, let radius):
				let colors = [color(0x7a5cff, 0.5), color(0x4a2fc4, 0.16), color(0x1a0f4a, 0)] as CFArray
				let blend = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.55, 1])!
				context.drawRadialGradient(blend, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
			case .haze(let center, let radius, let ink, let opacity):
				let colors = Self.haze.map { color(ink, opacity * $0.1) } as CFArray
				let blend = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: Self.haze.map(\.0))!
				context.drawRadialGradient(blend, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
			case .group(let inner, let place, let clip, let opacity):
				context.saveGState()
				if let clip { context.addPath(clip); context.clip() }
				context.concatenate(place)
				if opacity < 1 {
					context.setAlpha(opacity)
					context.beginTransparencyLayer(auxiliaryInfo: nil)
				}
				draw(inner, in: context, pixelsPerUnit: pixelsPerUnit * sqrt(abs(place.a * place.d - place.b * place.c)))
				if opacity < 1 { context.endTransparencyLayer() }
				context.restoreGState()
			}
		}
	}

	/// How a haze falls away: eased, so it has no edge.
	static let haze: [(CGFloat, CGFloat)] = [(0, 1), (0.25, 0.86), (0.5, 0.5), (0.75, 0.14), (1, 0)]

	static func color(_ ink: CardInk, _ opacity: CGFloat) -> CGColor {
		CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: opacity)
	}

	/// The same marks as SVG, for the mockups, the website and a port's asset step.
	public static func svg(_ marks: [CardMark]) -> String {
		var defs = "", clips = 0, hazes = 0
		func alpha(_ v: CGFloat) -> String { v < 1 ? " opacity=\"\(String(format: "%.3g", v))\"" : "" }
		func body(_ marks: [CardMark]) -> String {
			var out = ""
			for mark in marks {
				switch mark {
				case .fill(let path, let ink, let opacity, let evenOdd):
					out += "<path fill=\"\(ink.hex)\"\(alpha(opacity))\(evenOdd ? " fill-rule=\"evenodd\"" : "") d=\"\(CardPathText.text(path))\"/>"
				case .line(let path, let ink, let width, let opacity, let dash, let round):
					let dashes = dash.isEmpty ? "" : " stroke-dasharray=\"\(dash.map { String(format: "%g", $0) }.joined(separator: " "))\""
					out += "<path fill=\"none\" stroke=\"\(ink.hex)\" stroke-width=\"\(String(format: "%.4g", width))\"\(alpha(opacity))\(dashes)\(round ? " stroke-linecap=\"round\"" : "") stroke-linejoin=\"round\" d=\"\(CardPathText.text(path))\"/>"
				case .lamp(let center, let radius):
					defs += "<radialGradient id=\"lamp\" gradientUnits=\"userSpaceOnUse\" cx=\"\(center.x)\" cy=\"\(center.y)\" r=\"\(radius)\"><stop offset=\"0\" stop-color=\"#7a5cff\" stop-opacity=\".5\"/><stop offset=\".55\" stop-color=\"#4a2fc4\" stop-opacity=\".16\"/><stop offset=\"1\" stop-color=\"#1a0f4a\" stop-opacity=\"0\"/></radialGradient>"
					out += "<rect width=\"856\" height=\"540\" fill=\"url(#lamp)\"/>"
				case .haze(let center, let radius, let ink, let opacity):
					hazes += 1
					let stops = haze.map { String(format: "<stop offset=\"%g\" stop-color=\"\(ink.hex)\" stop-opacity=\"%.3g\"/>", $0.0, $0.1 * opacity) }.joined()
					defs += "<radialGradient id=\"h\(hazes)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(center.x)\" cy=\"\(center.y)\" r=\"\(radius)\">\(stops)</radialGradient>"
					out += "<circle cx=\"\(center.x)\" cy=\"\(center.y)\" r=\"\(radius)\" fill=\"url(#h\(hazes))\"/>"
				case .group(let inner, let place, let clip, let opacity):
					var open = "<g" + alpha(opacity)
					if let clip {
						clips += 1
						let id = "c\(clips)"
						defs += "<clipPath id=\"\(id)\"><path d=\"\(CardPathText.text(clip))\"/></clipPath>"
						open += " clip-path=\"url(#\(id))\""
					}
					if !place.isIdentity {
						let numbers = [place.a, place.b, place.c, place.d, place.tx, place.ty].map { String(format: "%.5g", Double($0)) }
						open += " transform=\"matrix(\(numbers.joined(separator: " ")))\""
					}
					out += open + ">" + body(inner) + "</g>"
				}
			}
			return out
		}
		let art = body(marks)
		return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 856 540\"><defs>\(defs)</defs>\(art)</svg>\n"
	}
}
