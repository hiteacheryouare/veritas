// Draws the card art: sheets to look at, SVGs for the mockups, and the contrast table.
//
//     tools/brand/cards/render.sh sheet <ids or categories, comma separated> <light|dark> <out.png> [columns] [card width]
//     tools/brand/cards/render.sh faces <ids or categories> <light|dark> <out.png> [columns]   every card as narrow as it gets, strip on
//     tools/brand/cards/render.sh speed [ids or categories]                                    milliseconds to draw each card
//     tools/brand/cards/render.sh svg <out folder> <all, or id:colorway,...>
//     tools/brand/cards/render.sh mockup design/mockups/wallet-art
//     tools/brand/cards/render.sh list
//     tools/brand/cards/render.sh contrast

import AppKit

@main
enum Render {
	static func main() throws {
		let a = CommandLine.arguments
		switch a.dropFirst().first {
		case "sheet": try sheet(ids: a[2], isDark: a[3] == "dark", out: a[4], columns: a.count > 5 ? Int(a[5])! : 4, width: a.count > 6 ? CGFloat(Double(a[6])!) : 320)
		case "faces": try faces(ids: a[2], isDark: a[3] == "dark", out: a[4], columns: a.count > 5 ? Int(a[5])! : 5)
		case "speed": speed(ids: a.count > 2 ? a[2] : "all")
		case "svg": try svgs(folder: a[2], jobs: a[3])
		case "mockup": try mockup(folder: a[2])
		case "list": CardDesigns.all.forEach { print($0.category.rawValue, $0.id, $0.colorways.map(\.name).joined(separator: ", "), separator: "\t") }
		case "contrast": contrast()
		default: print("sheet, faces, speed, svg, mockup, list or contrast")
		}
	}

	static func pick(_ ids: String) -> [CardDesign] {
		if ids == "all" { return CardDesigns.all }
		return ids.split(separator: ",").flatMap { word in CardDesigns.all.filter { $0.id == word || $0.category.rawValue == word } }
	}

	static func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, trailing: Bool = false, rounded: Bool = false) {
		var font = NSFont.systemFont(ofSize: size, weight: weight)
		if rounded, let d = font.fontDescriptor.withDesign(.rounded) { font = NSFont(descriptor: d, size: size)! }
		let line = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
		line.draw(at: CGPoint(x: trailing ? x - line.size().width : x, y: y))
	}

	static func ns(_ ink: CardInk) -> NSColor { NSColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 1) }

	/// One card at a size in points, on a y-down context.
	static func card(_ design: CardDesign, _ way: Int, isDark: Bool, in rect: CGRect, scale: CGFloat, strip: Bool, small: Bool = false) {
		let context = NSGraphicsContext.current!.cgContext
		let corner = rect.width * CardPen.corner / CardPen.size.width
		let shape = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
		context.saveGState()
		context.addPath(shape)
		context.clip()
		context.saveGState()
		let zoom = small ? design.focus.zoom : 1
		let unit = rect.width / CardPen.size.width * zoom
		context.translateBy(x: rect.minX, y: rect.minY)
		if small {
			let w = CardPen.size.width / zoom, h = CardPen.size.height / zoom
			let x = min(max(design.focus.x - w / 2, 0), CardPen.size.width - w), y = min(max(design.focus.y - h / 2, 0), CardPen.size.height - h)
			context.translateBy(x: -x * unit, y: -y * unit)
		}
		context.scaleBy(x: unit, y: unit)
		CardCanvas.draw(design.marks(way, isDark: isDark), in: context, pixelsPerUnit: unit * scale)
		context.restoreGState()
		if strip {
			let tints = CardTints(design.colorways[way], isDark: isDark)
			let height: CGFloat = max(rect.width >= 200 ? 52 : 0, rect.height * 0.274)
			ns(tints.strip).setFill()
			CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height).fill()
			if rect.width >= 200 {
				text(design.name, rect.minX + 14, rect.maxY - 43, size: 13, weight: .semibold, color: ns(tints.stripText))
				text(design.colorways[way].name, rect.minX + 14, rect.maxY - 25, size: 11, color: ns(tints.stripSecondary))
				text("42.18", rect.maxX - 14, rect.maxY - 46, size: 20, weight: .semibold, color: ns(tints.stripText), trailing: true, rounded: true)
				text("left", rect.maxX - 14, rect.maxY - 22, size: 11, color: ns(tints.stripSecondary), trailing: true)
			}
		}
		context.restoreGState()
		context.addPath(shape)
		context.setStrokeColor(CGColor(gray: isDark ? 1 : 0, alpha: isDark ? 0.12 : 0.12))
		context.setLineWidth(0.5)
		context.strokePath()
	}

	static func sheet(ids: String, isDark: Bool, out: String, columns: Int, width: CGFloat) throws {
		let designs = pick(ids)
		let height = width / 856 * 540, gap: CGFloat = 28, other = (width - 24) / 4, scale: CGFloat = 2
		let rowHeight = height + 12 + other / 856 * 540 + 12 + 18 + 26
		let rows = (designs.count + columns - 1) / columns
		let total = CGSize(width: CGFloat(columns) * (width + gap) + gap, height: CGFloat(rows) * rowHeight + gap)
		let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total.width * scale), pixelsHigh: Int(total.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
		let base = NSGraphicsContext(bitmapImageRep: rep)!
		base.cgContext.translateBy(x: 0, y: total.height * scale)
		base.cgContext.scaleBy(x: scale, y: -scale)
		NSGraphicsContext.current = NSGraphicsContext(cgContext: base.cgContext, flipped: true)
		(isDark ? ns(0x1e1e22) : ns(0xf3f3f6)).setFill()
		CGRect(origin: .zero, size: total).fill()
		for (i, design) in designs.enumerated() {
			let x = gap + CGFloat(i % columns) * (width + gap), y = gap + CGFloat(i / columns) * rowHeight
			card(design, 0, isDark: isDark, in: CGRect(x: x, y: y, width: width, height: height), scale: scale, strip: false)
			var pen = x
			let below = y + height + 12
			for way in 1..<max(design.colorways.count, 1) where way < design.colorways.count && way < 4 {
				card(design, way, isDark: isDark, in: CGRect(x: pen, y: below, width: other, height: other / 856 * 540), scale: scale, strip: true)
				pen += other + 8
			}
			for w in [24, 20] as [CGFloat] {
				card(design, 0, isDark: isDark, in: CGRect(x: x + width - (w == 24 ? 24 : 52), y: below + 4, width: w, height: w / 856 * 540), scale: scale, strip: false, small: true)
			}
			text(design.name, x, below + other / 856 * 540 + 6, size: 12, weight: .medium, color: isDark ? ns(0xececf0) : ns(0x1c1c21))
		}
		try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
	}

	static func canvas(_ size: CGSize, scale: CGFloat) -> (NSBitmapImageRep, CGContext) {
		let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
		let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
		context.translateBy(x: 0, y: size.height * scale)
		context.scaleBy(x: scale, y: -scale)
		return (rep, context)
	}

	static func faces(ids: String, isDark: Bool, out: String, columns: Int) throws {
		let designs = pick(ids), gap: CGFloat = 20, wide: CGFloat = 240, high = wide / 856 * 540
		let size = CGSize(width: CGFloat(columns) * (wide + gap) + gap, height: CGFloat((designs.count + columns - 1) / columns) * (high + gap + 24) + gap)
		let (rep, context) = canvas(size, scale: 2)
		NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
		(isDark ? ns(0x1e1e22) : ns(0xf3f3f6)).setFill()
		CGRect(origin: .zero, size: size).fill()
		for (i, design) in designs.enumerated() {
			let x = gap + CGFloat(i % columns) * (wide + gap), y = gap + CGFloat(i / columns) * (high + gap + 24)
			card(design, 0, isDark: isDark, in: CGRect(x: x, y: y, width: wide, height: high), scale: 2, strip: true)
			card(design, 0, isDark: isDark, in: CGRect(x: x, y: y + high + 7, width: 24, height: 24 / 856 * 540), scale: 2, strip: false, small: true)
			text(design.name, x + 32, y + high + 7, size: 11, color: isDark ? ns(0xececf0) : ns(0x1c1c21))
		}
		try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
	}

	/// Building the marks and drawing them at 480 points on a 2x display, the median of five.
	static func speed(ids: String) {
		let (rep, context) = canvas(CGSize(width: 480, height: 303), scale: 2)
		defer { withExtendedLifetime(rep) {} }
		context.scaleBy(x: 480 / 856, y: 480 / 856)
		let times = pick(ids).map { design -> (String, Double) in
			let runs = (0..<5).map { _ -> Double in
				let start = CFAbsoluteTimeGetCurrent()
				CardCanvas.draw(design.marks(0, isDark: true), in: context, pixelsPerUnit: 960 / 856)
				return (CFAbsoluteTimeGetCurrent() - start) * 1000
			}.sorted()
			return (design.id, runs[2])
		}
		for (id, time) in times.sorted(by: { $0.1 > $1.1 }) { print(String(format: "%6.1f ms  ", time) + id) }
		print(String(format: "%6.1f ms  average", times.map(\.1).reduce(0, +) / Double(max(times.count, 1))))
	}

	static func svgs(folder: String, jobs: String) throws {
		try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
		let list = jobs == "all" ? CardDesigns.all.map { "\($0.id):0" } : jobs.split(separator: ",").map(String.init)
		for job in list {
			let parts = job.split(separator: ":")
			let design = CardDesigns.all.first { $0.id == parts[0] }!
			let way = parts.count > 1 ? Int(parts[1])! : 0
			for isDark in [false, true] {
				let file = "\(folder)/\(design.id)-\(way)-\(isDark ? "dark" : "light").svg"
				try CardCanvas.svg(design.marks(way, isDark: isDark)).write(toFile: file, atomically: true, encoding: .utf8)
			}
		}
	}

	/// What the HTML mockups load: each design's first colorway as a picture, and strips.js with the strip colors.
	static func mockup(folder: String) throws {
		try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
		func hex(_ ink: CardInk) -> String { String(format: "\"#%02x%02x%02x\"", Int((ink.red * 255).rounded()), Int((ink.green * 255).rounded()), Int((ink.blue * 255).rounded())) }
		var strips: [String] = []
		let way = 0
		for design in CardDesigns.all {
			for isDark in [false, true] {
				let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 642, pixelsHigh: 405, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
				let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
				context.translateBy(x: 0, y: 405)
				context.scaleBy(x: 0.75, y: -0.75)
				CardCanvas.draw(design.marks(way, isDark: isDark), in: context, pixelsPerUnit: 0.75)
				try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(design.id)-\(isDark ? "dark" : "light").png"))
			}
			let looks = [("light", false), ("dark", true)].map { name, isDark in
				let t = CardTints(design.colorways[way], isDark: isDark)
				return "\(name): [\([t.strip, t.stripText, t.stripSecondary].map(hex).joined(separator: ", "))]"
			}
			strips.append("\t\"\(design.id)\": { \(looks.joined(separator: ", ")), focus: [\(design.focus.x), \(design.focus.y), \(design.focus.zoom)], name: \"\(design.name)\", category: \"\(design.category.rawValue)\", grounds: [\(design.colorways.map { "[\(hex($0.ground)), \(hex($0.main))]" }.joined(separator: ", "))] }")
		}
		try "const strips = {\n\(strips.joined(separator: ",\n"))\n};\n".write(toFile: "\(folder)/strips.js", atomically: true, encoding: .utf8)
	}

	static func contrast() {
		var worst = (text: 99.0, second: 99.0, warning: 99.0)
		var count = 0
		for design in CardDesigns.all {
			for way in design.colorways {
				for isDark in [false, true] {
					let t = CardTints(way, isDark: isDark)
					count += 1
					worst.text = min(worst.text, t.stripText.contrast(with: t.strip))
					worst.second = min(worst.second, t.stripSecondary.contrast(with: t.strip))
					worst.warning = min(worst.warning, (isDark ? CardInk(integerLiteral: 0xf5b700) : 0x7c5b02).contrast(with: t.strip))
				}
			}
		}
		print(String(format: "%d strips. Worst: text %.2f, secondary %.2f, warning ink %.2f", count, worst.text, worst.second, worst.warning))
	}
}
