import CoreGraphics
import Foundation

/// Reads SVG path data: M L H V C S Q T A Z, absolute and relative.
enum CardPathText {
	static func path(_ text: String) -> CGPath {
		let path = CGMutablePath()
		let bytes = Array(text.utf8)
		var i = 0
		var command: UInt8 = 0
		var at = CGPoint.zero, start = CGPoint.zero
		var lastCubic: CGPoint?, lastQuad: CGPoint?

		func skip() { while i < bytes.count, bytes[i] == 32 || bytes[i] == 44 || bytes[i] == 10 || bytes[i] == 9 { i += 1 } }
		func isLetter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
		func number() -> CGFloat {
			skip()
			let from = i
			if i < bytes.count, bytes[i] == 45 || bytes[i] == 43 { i += 1 }
			var dotted = false
			while i < bytes.count, (48...57).contains(bytes[i]) || (bytes[i] == 46 && !dotted) {
				if bytes[i] == 46 { dotted = true }
				i += 1
			}
			if i + 1 < bytes.count, bytes[i] == 101, bytes[i + 1] == 45 || (48...57).contains(bytes[i + 1]) {
				i += 2
				while i < bytes.count, (48...57).contains(bytes[i]) { i += 1 }
			}
			guard let v = Double(String(decoding: bytes[from..<i], as: UTF8.self)) else { fatalError("card path: \(text)") }
			return v
		}
		func flag() -> Bool { skip(); i += 1; return bytes[i - 1] == 49 }
		func point(_ relative: Bool) -> CGPoint {
			let x = number(), y = number()
			return relative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y)
		}

		while true {
			skip()
			guard i < bytes.count else { break }
			if isLetter(bytes[i]) { command = bytes[i]; i += 1 }
			let relative = command >= 97
			var cubic: CGPoint?, quad: CGPoint?
			switch Character(UnicodeScalar(command & 0xdf)) {
			case "M":
				at = point(relative); start = at
				path.move(to: at)
				command = relative ? 108 : 76
			case "L": at = point(relative); path.addLine(to: at)
			case "H": let x = number(); at.x = relative ? at.x + x : x; path.addLine(to: at)
			case "V": let y = number(); at.y = relative ? at.y + y : y; path.addLine(to: at)
			case "C":
				let a = point(relative), b = point(relative), c = point(relative)
				path.addCurve(to: c, control1: a, control2: b); at = c; cubic = b
			case "S":
				let a = lastCubic.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
				let b = point(relative), c = point(relative)
				path.addCurve(to: c, control1: a, control2: b); at = c; cubic = b
			case "Q":
				let a = point(relative), b = point(relative)
				path.addQuadCurve(to: b, control: a); at = b; quad = a
			case "T":
				let a = lastQuad.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
				let b = point(relative)
				path.addQuadCurve(to: b, control: a); at = b; quad = a
			case "A":
				let rx = number(), ry = number(), turn = number(), large = flag(), sweep = flag()
				let end = point(relative)
				arc(path, from: at, to: end, rx: rx, ry: ry, turn: turn, large: large, sweep: sweep)
				at = end
			case "Z": path.closeSubpath(); at = start
			default: fatalError("card path command in \(text)")
			}
			lastCubic = cubic
			lastQuad = quad
		}
		return path
	}

	private static func arc(_ path: CGMutablePath, from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat, turn: CGFloat, large: Bool, sweep: Bool) {
		guard a != b, rx != 0, ry != 0 else { path.addLine(to: b); return }
		let phi = turn * .pi / 180
		let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
		let x1 = cos(phi) * dx + sin(phi) * dy, y1 = -sin(phi) * dx + cos(phi) * dy
		var rx = abs(rx), ry = abs(ry)
		let fit = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
		if fit > 1 { rx *= sqrt(fit); ry *= sqrt(fit) }
		let bottom = rx * rx * y1 * y1 + ry * ry * x1 * x1
		let top = rx * rx * ry * ry - bottom
		let k = (large == sweep ? -1 : 1) * sqrt(max(0, top / bottom))
		let cx1 = k * rx * y1 / ry, cy1 = -k * ry * x1 / rx
		let center = CGPoint(x: cos(phi) * cx1 - sin(phi) * cy1 + (a.x + b.x) / 2, y: sin(phi) * cx1 + cos(phi) * cy1 + (a.y + b.y) / 2)
		let from = atan2((y1 - cy1) / ry, (x1 - cx1) / rx)
		var sweepAngle = atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx) - from
		if sweep, sweepAngle < 0 { sweepAngle += 2 * .pi }
		if !sweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }
		let place = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: phi).scaledBy(x: rx, y: ry)
		path.addRelativeArc(center: .zero, radius: 1, startAngle: from, delta: sweepAngle, transform: place)
	}

	/// Path data for the SVG writer.
	static func text(_ path: CGPath) -> String {
		var d = ""
		func n(_ v: CGFloat) -> String {
			let r = (Double(v) * 10).rounded() / 10
			return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
		}
		func p(_ q: CGPoint) -> String { n(q.x) + " " + n(q.y) }
		path.applyWithBlock { pointer in
			let e = pointer.pointee, q = e.points
			switch e.type {
			case .moveToPoint: d += "M" + p(q[0])
			case .addLineToPoint: d += "L" + p(q[0])
			case .addQuadCurveToPoint: d += "Q" + p(q[0]) + " " + p(q[1])
			case .addCurveToPoint: d += "C" + p(q[0]) + " " + p(q[1]) + " " + p(q[2])
			case .closeSubpath: d += "Z"
			@unknown default: break
			}
		}
		return d
	}
}
