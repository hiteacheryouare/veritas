// Builds every Veritas brand asset from two sources: the traced wordmark
// (design/brand/source/wordmark-traced.svg, from trace-wordmark.swift) and the
// coin, drawn here from the geometry of Bootstrap Icons' "coin" (MIT).
//
//     swift tools/brand/build-brand.swift          everything
//     swift tools/brand/build-brand.swift icons    only the App icon variants
//
// Run it from the repository root. It rewrites design/brand/ (SVGs, PNGs,
// favicon, menu bar template, the Icon Composer app icon, its variants and the
// previews), apps/macos/Veritas/AppIcon.icon, VeritasDesign's BrandArtwork.swift,
// and the App icon renders and AppIconArtwork.swift in VeritasMacUI.

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let brand = root.appending(path: "design/brand")
let fm = FileManager.default
let ictool = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool")

enum Palette {
	static let primary = "#23169C"
	static let primaryDarkMode = "#98ACFF"
	static let dark = "#141418"
	static let black = "#000000"
	static let white = "#FFFFFF"
}

// MARK: - Path text

func number(_ v: CGFloat) -> String {
	let r = (Double(v) * 100).rounded() / 100
	if r == r.rounded() { return String(Int(r)) }
	var s = String(format: "%.2f", r)
	while s.hasSuffix("0") { s.removeLast() }
	return s
}

func svgPath(_ path: CGPath) -> String {
	var d = ""
	var current = CGPoint.zero
	path.applyWithBlock { pointer in
		let e = pointer.pointee
		let p = e.points
		switch e.type {
		case .moveToPoint:
			d += "M\(number(p[0].x)) \(number(p[0].y))"; current = p[0]
		case .addLineToPoint:
			d += "L\(number(p[0].x)) \(number(p[0].y))"; current = p[0]
		case .addQuadCurveToPoint:
			let c1 = CGPoint(x: current.x + 2 / 3 * (p[0].x - current.x), y: current.y + 2 / 3 * (p[0].y - current.y))
			let c2 = CGPoint(x: p[1].x + 2 / 3 * (p[0].x - p[1].x), y: p[1].y + 2 / 3 * (p[0].y - p[1].y))
			d += "C\(number(c1.x)) \(number(c1.y)) \(number(c2.x)) \(number(c2.y)) \(number(p[1].x)) \(number(p[1].y))"; current = p[1]
		case .addCurveToPoint:
			d += "C\(number(p[0].x)) \(number(p[0].y)) \(number(p[1].x)) \(number(p[1].y)) \(number(p[2].x)) \(number(p[2].y))"; current = p[2]
		case .closeSubpath:
			d += "Z"
		@unknown default:
			break
		}
	}
	return d
}

/// Reads the absolute M/L/C/Z path data this toolchain writes.
func parsePath(_ d: String) -> CGPath {
	let path = CGMutablePath()
	let scanner = Scanner(string: d)
	scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
	func point() -> CGPoint {
		CGPoint(x: scanner.scanDouble() ?? 0, y: scanner.scanDouble() ?? 0)
	}
	while !scanner.isAtEnd {
		guard let command = scanner.scanCharacter() else { break }
		switch command {
		case "M": path.move(to: point())
		case "L": path.addLine(to: point())
		case "C": let a = point(), b = point(), c = point(); path.addCurve(to: c, control1: a, control2: b)
		case "Z": path.closeSubpath()
		default: fatalError("unsupported path command \(command)")
		}
	}
	return path
}

// MARK: - Coin

/// The coin on a 64-unit grid centred on (32, 32), y down. Bootstrap's coin is
/// a 16-unit ring, inner ring and dollar sign; this keeps that idea, redraws the
/// dollar sign as a balanced, point-symmetric S, and sets the ring weights
/// between the wordmark's hairlines and stems.
struct CoinDesign {
	var outerRing: CGFloat = 5
	var innerRing: CGFloat? = 2
	var innerRadius: CGFloat = 23.5
	var sStroke: CGFloat = 4.8
	var sHalfHeight: CGFloat = 10.6
	var sHalfWidth: CGFloat = 6.6
	var bar: CGFloat = 3.3
	var barReach: CGFloat = 16.2
}

func circle(_ r: CGFloat, _ c: CGPoint = CGPoint(x: 32, y: 32)) -> CGPath {
	CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
}

func ring(outer: CGFloat, thickness: CGFloat) -> CGPath {
	circle(outer).subtracting(circle(outer - thickness))
}

func dollar(_ c: CoinDesign) -> CGPath {
	let h = c.sHalfHeight, w = c.sHalfWidth
	let top: CGFloat = 0.94
	func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
		let s = y > 0 ? top : 1
		return CGPoint(x: 32 + x * s, y: 32 - y * (y > 0 ? 1 : 1))
	}
	let spine = CGMutablePath()
	spine.move(to: p(w * 0.93, h * 0.6))
	spine.addCurve(to: p(0, h), control1: p(w * 0.8, h * 0.9), control2: p(w * 0.45, h))
	spine.addCurve(to: p(-w, h * 0.5), control1: p(-w * 0.56, h), control2: p(-w, h * 0.8))
	spine.addCurve(to: p(w, -h * 0.5), control1: p(-w, h * 0.06), control2: p(w, -h * 0.06))
	spine.addCurve(to: p(0, -h), control1: p(w, -h * 0.8), control2: p(w * 0.56, -h))
	spine.addCurve(to: p(-w * 0.93, -h * 0.6), control1: p(-w * 0.45, -h), control2: p(-w * 0.8, -h * 0.9))
	let s = spine.copy(strokingWithWidth: c.sStroke, lineCap: .butt, lineJoin: .round, miterLimit: 4)
	let overlap = c.sStroke / 2
	let topBar = CGPath(rect: CGRect(x: 32 - c.bar / 2, y: 32 - c.barReach, width: c.bar, height: c.barReach - h + overlap), transform: nil)
	let bottomBar = CGPath(rect: CGRect(x: 32 - c.bar / 2, y: 32 + h - overlap, width: c.bar, height: c.barReach - h + overlap), transform: nil)
	return s.union(topBar).union(bottomBar)
}

func coin(_ c: CoinDesign) -> CGPath {
	var shape = ring(outer: 32, thickness: c.outerRing)
	if let inner = c.innerRing { shape = shape.union(ring(outer: c.innerRadius + inner / 2, thickness: inner)) }
	return shape.union(dollar(c)).normalized()
}

let fullCoin = CoinDesign()
let smallCoin = CoinDesign(outerRing: 6.5, innerRing: nil, sStroke: 7, sHalfHeight: 11.5, sHalfWidth: 7.8, bar: 5, barReach: 17.6)
let coinPath = coin(fullCoin)
let coinRings = ring(outer: 32, thickness: fullCoin.outerRing).union(ring(outer: fullCoin.innerRadius + 1, thickness: 2)).normalized()
let coinDollar = dollar(fullCoin).normalized()
let smallCoinPath = coin(smallCoin)
let faviconPath = circle(32).subtracting(dollar(CoinDesign(sStroke: 7.4, sHalfHeight: 12.4, sHalfWidth: 8.6, bar: 5.4, barReach: 19))).normalized()

if CommandLine.arguments.dropFirst().first == "icons" {
	try buildIconVariants()
	exit(0)
}

// MARK: - Wordmark

let traced = try String(contentsOf: brand.appending(path: "source/wordmark-traced.svg"), encoding: .utf8)
let tracedD = String(traced.firstMatch(of: #/ d="([^"]+)"/#)!.1)
let wordmark = parsePath(tracedD)
let wordBox = wordmark.boundingBoxOfPath
let capHeight: CGFloat = 700

func moved(_ path: CGPath, scale: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPath {
	var t = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
	return path.copy(using: &t)!
}

func coinAt(diameter: CGFloat, center: CGPoint, path: CGPath = coinPath) -> CGPath {
	let s = diameter / 64
	return moved(path, scale: s, dx: center.x - 32 * s, dy: center.y - 32 * s)
}

// MARK: - Assets

struct Artwork {
	let name: String
	let paths: [(id: String, path: CGPath)]
	var box: CGRect { paths.map { $0.path.boundingBoxOfPath }.reduce(CGRect.null) { $0.union($1) } }
	/// Clear space on every side, in the artwork's own units.
	let clearSpace: CGFloat
}

// Ryan's lockup sets the coin a little taller than the capitals with a quarter
// cap of air. Round forms read small, so the coin is 8% taller than the caps
// and centred on them; the V's slant opens the gap at mid-height, so the gap
// tightens to a fifth of the cap height.
let horizontalCoin: CGFloat = capHeight * 1.08
let horizontalGap: CGFloat = capHeight * 0.2
let horizontal = Artwork(
	name: "lockup-horizontal",
	paths: [
		("coin", coinAt(diameter: horizontalCoin, center: CGPoint(x: horizontalCoin / 2, y: -capHeight / 2))),
		("wordmark", moved(wordmark, dx: horizontalCoin + horizontalGap - wordBox.minX))
	],
	clearSpace: capHeight / 2
)

let stackedCoin: CGFloat = capHeight * 2
let stacked = Artwork(
	name: "lockup-stacked",
	paths: [
		("coin", coinAt(diameter: stackedCoin, center: CGPoint(x: wordBox.midX, y: -capHeight - capHeight * 0.42 - stackedCoin / 2))),
		("wordmark", wordmark)
	],
	clearSpace: capHeight / 2
)

let artworks: [Artwork] = [
	Artwork(name: "coin", paths: [("coin", coinPath)], clearSpace: 16),
	Artwork(name: "coin-small", paths: [("coin", smallCoinPath)], clearSpace: 16),
	Artwork(name: "wordmark", paths: [("wordmark", wordmark)], clearSpace: capHeight / 2),
	horizontal,
	stacked
]

struct Variant {
	let suffix: String
	let ink: String
	let background: String?
}

let variants = [
	Variant(suffix: "primary-on-light", ink: Palette.primary, background: nil),
	Variant(suffix: "white-on-primary", ink: Palette.white, background: Palette.primary),
	Variant(suffix: "white-on-dark", ink: Palette.white, background: Palette.dark),
	Variant(suffix: "black", ink: Palette.black, background: nil),
	Variant(suffix: "white", ink: Palette.white, background: nil)
]

func svg(_ art: Artwork, ink: String, background: String?) -> String {
	var box = art.box
	if background != nil { box = box.insetBy(dx: -art.clearSpace, dy: -art.clearSpace) }
	let viewBox = [box.minX, box.minY, box.width, box.height].map(number).joined(separator: " ")
	var body = ""
	if let background {
		body += "<rect x=\"\(number(box.minX))\" y=\"\(number(box.minY))\" width=\"\(number(box.width))\" height=\"\(number(box.height))\" fill=\"\(background)\"/>\n"
	}
	let fillAttribute = ink == "currentColor" ? "fill=\"currentColor\"" : "fill=\"\(ink)\""
	body += "<g \(fillAttribute)>\n"
	for (id, path) in art.paths { body += "<path id=\"\(id)\" d=\"\(svgPath(path))\"/>\n" }
	body += "</g>\n"
	return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(viewBox)\" role=\"img\" aria-label=\"Veritas\">\n<title>Veritas</title>\n\(body)</svg>\n"
}

func write(_ text: String, _ path: String) throws {
	let url = brand.appending(path: path)
	try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
	try text.write(to: url, atomically: true, encoding: .utf8)
}

try? fm.removeItem(at: brand.appending(path: "svg"))
for art in artworks {
	try write(svg(art, ink: "currentColor", background: nil), "svg/\(art.name).svg")
	for v in variants { try write(svg(art, ink: v.ink, background: v.background), "svg/\(art.name)-\(v.suffix).svg") }
}

// MARK: - Rasterising

func render(svgFile: URL, width: Int, height: Int? = nil, background: NSColor? = nil, inset: CGFloat = 0) -> NSBitmapImageRep {
	let image = NSImage(contentsOf: svgFile)!
	let h = height ?? Int((CGFloat(width) * image.size.height / image.size.width).rounded())
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
	NSGraphicsContext.current?.imageInterpolation = .high
	if let background { background.setFill(); NSRect(x: 0, y: 0, width: width, height: h).fill() }
	image.draw(in: NSRect(x: inset, y: inset, width: CGFloat(width) - 2 * inset, height: CGFloat(h) - 2 * inset))
	NSGraphicsContext.restoreGraphicsState()
	return rep
}

func savePNG(_ rep: NSBitmapImageRep, _ path: String) throws {
	let url = brand.appending(path: path)
	try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
	try rep.representation(using: .png, properties: [:])!.write(to: url)
}

// MARK: - Small sizes

func squareSVG(_ path: CGPath, fill: String, size: CGFloat = 64) -> String {
	"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(number(size)) \(number(size))\">\n<path fill=\"\(fill)\" d=\"\(svgPath(path))\"/>\n</svg>\n"
}

try? fm.removeItem(at: brand.appending(path: "favicon"))
try write(squareSVG(faviconPath, fill: Palette.primary), "favicon/favicon.svg")
var icoImages: [Data] = []
for size in [16, 32, 48, 180, 512] {
	let rep = render(svgFile: brand.appending(path: "favicon/favicon.svg"), width: size)
	try savePNG(rep, "favicon/favicon-\(size).png")
	if size <= 48 { icoImages.append(rep.representation(using: .png, properties: [:])!) }
}

/// An ICO container holding PNG frames, which every current browser reads.
func ico(_ frames: [Data], sizes: [Int]) -> Data {
	var data = Data()
	func le16(_ v: Int) { data.append(contentsOf: [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)]) }
	func le32(_ v: Int) { le16(v & 0xffff); le16(v >> 16 & 0xffff) }
	le16(0); le16(1); le16(frames.count)
	var offset = 6 + 16 * frames.count
	for (frame, size) in zip(frames, sizes) {
		data.append(contentsOf: [UInt8(size % 256), UInt8(size % 256), 0, 0])
		le16(1); le16(32); le32(frame.count); le32(offset)
		offset += frame.count
	}
	frames.forEach { data.append($0) }
	return data
}
try ico(icoImages, sizes: [16, 32, 48]).write(to: brand.appending(path: "favicon/favicon.ico"))

// 16 and 32 px coins: no inner ring, a heavier $.
try? fm.removeItem(at: brand.appending(path: "small"))
for size in [16, 32] {
	for (suffix, ink) in [("primary", Palette.primary), ("black", Palette.black), ("white", Palette.white)] {
		try write(squareSVG(smallCoinPath, fill: ink), "small/coin-\(size)-\(suffix).svg")
		for scale in [1, 2] {
			let rep = render(svgFile: brand.appending(path: "small/coin-\(size)-\(suffix).svg"), width: size * scale)
			try savePNG(rep, "small/coin-\(size)-\(suffix)\(scale == 2 ? "@2x" : "").png")
		}
	}
}

// Menu bar: a 16 pt coin in an 18 pt template image, black on clear.
try? fm.removeItem(at: brand.appending(path: "menubar"))
let menubarPath = moved(smallCoinPath, scale: 16 / 64, dx: 1, dy: 1)
try write(squareSVG(menubarPath, fill: Palette.black, size: 18), "menubar/MenuBarTemplate.svg")
for scale in [1, 2, 3] {
	let rep = render(svgFile: brand.appending(path: "menubar/MenuBarTemplate.svg"), width: 18 * scale)
	try savePNG(rep, "menubar/MenuBarTemplate\(scale == 1 ? "" : "@\(scale)x").png")
}

// MARK: - App icon (Icon Composer)

// Liquid Glass icons are layers on a 1024 canvas; the system draws the squircle,
// the glass and the light, dark, clear and tinted appearances from them. The
// rings sit behind the $ so the glass gives the coin real depth.
let iconCoinDiameter: CGFloat = 620
let iconScale = iconCoinDiameter / 64
let iconOffset = (1024 - iconCoinDiameter) / 2
func iconLayer(_ path: CGPath) -> String {
	squareSVG(moved(path, scale: iconScale, dx: iconOffset, dy: iconOffset), fill: Palette.white, size: 1024)
}

func srgb(_ hex: String) -> String {
	let v = UInt32(hex.dropFirst(), radix: 16)!
	let parts = [v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff].map { String(format: "%.5f", Double($0) / 255) }
	return "srgb:\(parts.joined(separator: ",")),1.00000"
}

let iconJSON = """
{
  "fill" : {
    "automatic-gradient" : "\(srgb(Palette.primary))"
  },
  "fill-specializations" : [
    {
      "appearance" : "dark",
      "value" : {
        "automatic-gradient" : "\(srgb("#1B1A24"))"
      }
    }
  ],
  "groups" : [
    {
      "layers" : [
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "solid" : "\(srgb(Palette.primaryDarkMode))"
              }
            }
          ],
          "glass" : true,
          "image-name" : "2-dollar.svg",
          "name" : "2-dollar"
        }
      ],
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.5
      },
      "translucency" : {
        "enabled" : true,
        "value" : 0.2
      }
    },
    {
      "layers" : [
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "solid" : "\(srgb(Palette.primaryDarkMode))"
              }
            }
          ],
          "glass" : true,
          "image-name" : "1-rings.svg",
          "name" : "1-rings"
        }
      ],
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.5
      },
      "translucency" : {
        "enabled" : true,
        "value" : 0.3
      }
    }
  ],
  "supported-platforms" : {
    "squares" : [
      "macOS"
    ]
  }
}

"""

let iconBundle = brand.appending(path: "app-icon/AppIcon.icon")
try? fm.removeItem(at: iconBundle)
try write(iconLayer(coinRings), "app-icon/AppIcon.icon/Assets/1-rings.svg")
try write(iconLayer(coinDollar), "app-icon/AppIcon.icon/Assets/2-dollar.svg")
try write(iconJSON, "app-icon/AppIcon.icon/icon.json")

let appIcon = root.appending(path: "apps/macos/Veritas/AppIcon.icon")
try? fm.removeItem(at: appIcon)
try fm.copyItem(at: iconBundle, to: appIcon)

func renderIcon(_ bundle: URL, rendition: String, size: Int, scale: Int, to out: URL) throws {
	try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
	let process = Process()
	process.executableURL = ictool
	process.arguments = [bundle.path, "--export-image", "--output-file", out.path, "--platform", "macOS", "--rendition", rendition,
		"--width", "\(size)", "--height", "\(size)", "--scale", "\(scale)"]
	process.standardOutput = FileHandle.nullDevice
	try process.run()
	process.waitUntilExit()
	guard process.terminationStatus == 0, fm.fileExists(atPath: out.path) else { throw CocoaError(.fileWriteUnknown) }
}

func exportIcon(rendition: String, size: Int, scale: Int, to path: String) throws {
	try renderIcon(iconBundle, rendition: rendition, size: size, scale: scale, to: brand.appending(path: path))
}

try? fm.removeItem(at: brand.appending(path: "app-icon/png"))
let renditions = ["Default", "Dark", "ClearLight", "ClearDark", "TintedLight", "TintedDark"]
if fm.fileExists(atPath: ictool.path) {
	for size in [16, 32, 128, 256, 512] {
		for scale in [1, 2] {
			try exportIcon(rendition: "Default", size: size, scale: scale, to: "app-icon/png/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png")
		}
	}
	for rendition in renditions {
		try exportIcon(rendition: rendition, size: 256, scale: 2, to: "app-icon/png/appearance-\(rendition.lowercased()).png")
	}
} else {
	print("Icon Composer's ictool is missing; skipped the app icon PNGs")
}

// MARK: - Swift artwork

let swift = """
// Generated by tools/brand/build-brand.swift. Edit the generator, not this file.

enum BrandArtwork {
	static let coinViewBox = CGRect(x: 0, y: 0, width: 64, height: 64)
	static let coin = "\(svgPath(coinPath))"
	static let smallCoin = "\(svgPath(smallCoinPath))"
	static let dollar = "\(svgPath(coinDollar))"
	static let outerRing = (radius: CGFloat(\(number(32 - fullCoin.outerRing / 2))), width: CGFloat(\(number(fullCoin.outerRing))))
	static let innerRing = (radius: CGFloat(\(number(fullCoin.innerRadius))), width: CGFloat(\(number(fullCoin.innerRing ?? 0))))
	static let wordmarkViewBox = CGRect(x: \(number(wordBox.minX)), y: \(number(wordBox.minY)), width: \(number(wordBox.width)), height: \(number(wordBox.height)))
	static let wordmark = "\(svgPath(wordmark))"
	static let capHeight: CGFloat = \(number(capHeight))
	static let lockupCoinDiameter: CGFloat = \(number(horizontalCoin))
	static let lockupGap: CGFloat = \(number(horizontalGap))
}

"""
try ("import CoreGraphics\n\n" + swift).write(
	to: root.appending(path: "apps/macos/Packages/VeritasKit/Sources/VeritasDesign/BrandArtwork.swift"),
	atomically: true, encoding: .utf8
)

// MARK: - Previews

func hex(_ s: String) -> NSColor {
	let v = UInt32(s.dropFirst(), radix: 16)!
	return NSColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
}

func label(_ text: String, at point: NSPoint, size: CGFloat = 22, color: NSColor = hex("#55555E")) {
	(text as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color])
}

func sheet(width: Int, height: Int, draw: () -> Void) -> NSBitmapImageRep {
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
	cg.translateBy(x: 0, y: CGFloat(height))
	cg.scaleBy(x: 1, y: -1)
	let context = NSGraphicsContext(cgContext: cg, flipped: true)
	NSGraphicsContext.current = context
	context.imageInterpolation = .high
	hex("#F4F4F6").setFill()
	NSRect(x: 0, y: 0, width: width, height: height).fill()
	draw()
	NSGraphicsContext.restoreGraphicsState()
	return rep
}

func drawSVG(_ path: String, in rect: NSRect) {
	let image = NSImage(contentsOf: brand.appending(path: path))!
	let fit = min(rect.width / image.size.width, rect.height / image.size.height)
	let size = NSSize(width: image.size.width * fit, height: image.size.height * fit)
	image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
		from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

let tile = NSSize(width: 520, height: 300)
let columns = variants.count
let rowNames = ["lockup-horizontal", "lockup-stacked", "wordmark", "coin", "coin-small"]
let margin: CGFloat = 60
let sheetWidth = Int(margin * 2 + CGFloat(columns) * tile.width + CGFloat(columns - 1) * 20)
let smallRowHeight: CGFloat = 260
let iconRowHeight: CGFloat = 340
let sheetHeight = Int(margin + 70 + CGFloat(rowNames.count) * (tile.height + 60) + smallRowHeight + iconRowHeight + margin + 60)
let preview = sheet(width: sheetWidth, height: sheetHeight) {
	label("Veritas brand", at: NSPoint(x: margin, y: margin - 10), size: 34, color: hex("#1C1C21"))
	var y = margin + 70
	for name in rowNames {
		label(name, at: NSPoint(x: margin, y: y))
		y += 36
		for (i, v) in variants.enumerated() {
			let rect = NSRect(x: margin + CGFloat(i) * (tile.width + 20), y: y, width: tile.width, height: tile.height - 36)
			let checker = v.ink == Palette.white && v.background == nil
			(checker ? hex("#3A3A44") : hex("#FFFFFF")).setFill()
			NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
			drawSVG("svg/\(name)-\(v.suffix).svg", in: rect.insetBy(dx: v.background == nil ? 50 : 24, dy: v.background == nil ? 40 : 24))
			if name == rowNames.first { label(v.suffix, at: NSPoint(x: rect.minX, y: rect.maxY + 2), size: 18) }
		}
		y += tile.height + 24
	}
	label("16 px and 32 px coins, favicon, menu bar template, enlarged with hard pixels", at: NSPoint(x: margin, y: y))
	y += 40
	var x = margin
	for file in ["small/coin-16-primary.png", "small/coin-32-primary.png", "small/coin-16-primary@2x.png", "small/coin-32-primary@2x.png",
		"favicon/favicon-16.png", "favicon/favicon-32.png", "favicon/favicon-48.png", "menubar/MenuBarTemplate.png", "menubar/MenuBarTemplate@2x.png"] {
		let image = NSImage(contentsOf: brand.appending(path: file))!
		let pixels = CGFloat(image.representations.first!.pixelsWide)
		let box = NSRect(x: x, y: y, width: 150, height: 150)
		hex("#FFFFFF").setFill()
		NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
		let zoom = max(1, (128 / pixels).rounded(.down))
		let side = pixels * zoom
		NSGraphicsContext.current?.imageInterpolation = .none
		image.draw(in: NSRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
		NSGraphicsContext.current?.imageInterpolation = .high
		label("\(Int(pixels)) px, shown \(Int(zoom))×", at: NSPoint(x: box.minX + 4, y: box.maxY + 4), size: 15)
		x += 170
	}
	y += smallRowHeight - 40
	label("App icon: default, dark, clear light, clear dark, tinted light, tinted dark", at: NSPoint(x: margin, y: y))
	y += 40
	for (i, rendition) in renditions.enumerated() {
		let file = brand.appending(path: "app-icon/png/appearance-\(rendition.lowercased()).png")
		guard let image = NSImage(contentsOf: file) else { continue }
		let box = NSRect(x: margin + CGFloat(i) * 300, y: y, width: 270, height: 270)
		(rendition.hasSuffix("Dark") || rendition == "Dark" ? hex("#2A2A30") : hex("#DCDCE2")).setFill()
		NSBezierPath(roundedRect: box, xRadius: 16, yRadius: 16).fill()
		image.draw(in: box.insetBy(dx: 10, dy: 10), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
	}
}
try savePNG(preview, "preview.png")

// The trace beside Ryan's PNG, and the trace drawn over it.
let sourcePNG = NSImage(contentsOf: root.appending(path: "brand/Veritas.png"))!
let sourceRep = sourcePNG.representations.first!
let pngScale = CGFloat(sourceRep.pixelsWide) / sourcePNG.size.width
func traceMeta(_ key: String) -> CGFloat {
	let start = traced.range(of: "data-\(key)=\"")!.upperBound
	let end = traced[start...].firstIndex(of: "\"")!
	return CGFloat(Double(traced[start..<end])!)
}
let tracedLeft = traceMeta("left"), tracedBaseline = traceMeta("baseline"), tracedCap = traceMeta("cap")
let cropOrigin = CGPoint(x: (tracedLeft - 6).rounded(), y: (tracedBaseline - tracedCap - 6).rounded())
let cropSize = CGSize(width: 340, height: 85)
let sourceCrop = NSRect(x: cropOrigin.x / pngScale, y: (CGFloat(sourceRep.pixelsHigh) - cropOrigin.y - cropSize.height) / pngScale, width: cropSize.width / pngScale, height: cropSize.height / pngScale)
let comparison = sheet(width: 2160, height: 1850) {
	let target = NSRect(x: 60, y: 90, width: 2040, height: 2040 * cropSize.height / cropSize.width)
	label("Ryan's PNG (Canva, ITC Benguiat), enlarged 6×", at: NSPoint(x: 60, y: 40))
	hex("#FFFFFF").setFill(); target.fill()
	NSGraphicsContext.current?.imageInterpolation = .high
	sourcePNG.draw(in: target, from: sourceCrop, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
	let lower = target.offsetBy(dx: 0, dy: target.height + 110)
	label("Traced outline (wordmark.svg) drawn over the PNG in red", at: NSPoint(x: 60, y: lower.minY - 50))
	hex("#FFFFFF").setFill(); lower.fill()
	sourcePNG.draw(in: lower, from: sourceCrop, operation: .sourceOver, fraction: 0.55, respectFlipped: true, hints: nil)
	if let ctx = NSGraphicsContext.current?.cgContext {
		let pixels = lower.width / cropSize.width
		let scale = pixels * tracedCap / capHeight
		ctx.saveGState()
		ctx.translateBy(x: lower.minX + (tracedLeft - cropOrigin.x) * pixels, y: lower.minY + (tracedBaseline - cropOrigin.y) * pixels)
		ctx.scaleBy(x: scale, y: scale)
		ctx.addPath(wordmark)
		ctx.setStrokeColor(NSColor.systemRed.cgColor)
		ctx.setLineWidth(2 / scale)
		ctx.strokePath()
		ctx.restoreGState()
		let clean = lower.offsetBy(dx: 0, dy: lower.height + 110)
		label("wordmark.svg on its own", at: NSPoint(x: 60, y: clean.minY - 50))
		hex("#FFFFFF").setFill(); clean.fill()
		ctx.saveGState()
		ctx.translateBy(x: clean.minX + (tracedLeft - cropOrigin.x) * pixels, y: clean.minY + (tracedBaseline - cropOrigin.y) * pixels)
		ctx.scaleBy(x: scale, y: scale)
		ctx.addPath(wordmark)
		ctx.setFillColor(hex(Palette.primary).cgColor)
		ctx.fillPath()
		ctx.restoreGState()
	}
}
try savePNG(comparison, "trace-comparison.png")

try buildIconVariants()

print("Built \(artworks.count * (variants.count + 1)) SVGs, favicons, menu bar template, app icon and previews in design/brand")

// MARK: - App icon variants

// The App icon setting sets the Dock icon at runtime to a flat bitmap, so each
// variant is its own Icon Composer bundle, rendered by ictool with its glass
// already applied, once per appearance.
//
// Everything below is a type or a function: `icons` mode runs it before the
// rest of the script's globals exist.

enum IconOutput {
	static let variants = brand.appending(path: "app-icon/variants")
	static let renders = root.appending(path: "apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Resources/AppIcons")
	static let artwork = root.appending(path: "apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/AppIcon/AppIconArtwork.swift")
	static let accentSource = root.appending(path: "apps/macos/Packages/VeritasKit/Sources/VeritasDesign/AccentChoice.swift")
	static let canvas: CGFloat = 1024
	static let standardCoin = (center: CGPoint(x: 512, y: 512), radius: CGFloat(310))
}

struct IconLayer {
	let name: String
	let light: String
	var dark: String? = nil
	var glass = false
	var darkFill: String? = nil
}

struct IconGroup {
	let layers: [IconLayer]
	var shadow = (kind: "neutral", opacity: 0.5)
	var translucency: Double? = nil
}

struct IconVariant {
	let id: String
	var fill: (light: String, dark: String) = ("#1B1A24", "#1B1A24")
	var gradientFill = false
	/// Front to back, as Icon Composer lists them. At most four.
	let groups: [IconGroup]
	let coin: (center: CGPoint, radius: CGFloat)
}

func iconJSON(_ v: IconVariant) throws -> Data {
	let fillKind = v.gradientFill ? "automatic-gradient" : "solid"
	let groups: [[String: Any]] = v.groups.map { group in
		[
			"layers": group.layers.map { layer -> [String: Any] in
				var json: [String: Any] = ["name": layer.name, "glass": layer.glass]
				if layer.dark != nil {
					json["image-name-specializations"] = [["value": "\(layer.name).svg"], ["appearance": "dark", "value": "\(layer.name)-dark.svg"]]
				} else {
					json["image-name"] = "\(layer.name).svg"
				}
				if let ink = layer.darkFill { json["fill-specializations"] = [["appearance": "dark", "value": ["solid": srgb(ink)]]] }
				return json
			},
			"shadow": ["kind": group.shadow.kind, "opacity": group.shadow.opacity],
			"translucency": ["enabled": group.translucency != nil, "value": group.translucency ?? 0]
		]
	}
	let json: [String: Any] = [
		"fill": [fillKind: srgb(v.fill.light)],
		"fill-specializations": [["appearance": "dark", "value": [fillKind: srgb(v.fill.dark)]]],
		"groups": groups,
		"supported-platforms": ["squares": ["macOS"]]
	]
	return try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
}

func writeIconBundle(_ v: IconVariant, to bundle: URL) throws {
	try? fm.removeItem(at: bundle)
	let assets = bundle.appending(path: "Assets")
	try fm.createDirectory(at: assets, withIntermediateDirectories: true)
	for layer in v.groups.flatMap(\.layers) {
		try layer.light.write(to: assets.appending(path: "\(layer.name).svg"), atomically: true, encoding: .utf8)
		try layer.dark?.write(to: assets.appending(path: "\(layer.name)-dark.svg"), atomically: true, encoding: .utf8)
	}
	try iconJSON(v).write(to: bundle.appending(path: "icon.json"))
}

// MARK: SVG drawing

struct SVG {
	private var defs: [String] = []
	private var body: [String] = []
	mutating func def(_ s: String) { defs.append(s) }
	mutating func add(_ s: String) { body.append(s) }
	var text: String {
		"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1024 1024\">\n<defs>\n\(defs.joined(separator: "\n"))\n</defs>\n\(body.joined(separator: "\n"))\n</svg>\n"
	}
}

typealias Stop = (offset: CGFloat, color: String, opacity: CGFloat)
func stop(_ offset: CGFloat, _ color: String, _ opacity: CGFloat = 1) -> Stop { (offset, color, opacity) }

func stopList(_ stops: [Stop]) -> String {
	stops.map { "<stop offset=\"\(number($0.offset))\" stop-color=\"\($0.color)\"\($0.opacity < 1 ? " stop-opacity=\"\(number($0.opacity))\"" : "")/>" }.joined()
}

func linearGradient(_ id: String, _ stops: [Stop], from a: CGPoint, to b: CGPoint) -> String {
	"<linearGradient id=\"\(id)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(number(a.x))\" y1=\"\(number(a.y))\" x2=\"\(number(b.x))\" y2=\"\(number(b.y))\">\(stopList(stops))</linearGradient>"
}

func radialGradient(_ id: String, _ stops: [Stop], center c: CGPoint, radius r: CGFloat, focus: CGPoint? = nil) -> String {
	let f = focus ?? c
	return "<radialGradient id=\"\(id)\" gradientUnits=\"userSpaceOnUse\" cx=\"\(number(c.x))\" cy=\"\(number(c.y))\" r=\"\(number(r))\" fx=\"\(number(f.x))\" fy=\"\(number(f.y))\">\(stopList(stops))</radialGradient>"
}

func blurFilter(_ id: String, _ deviation: CGFloat) -> String {
	"<filter id=\"\(id)\" x=\"-50%\" y=\"-50%\" width=\"200%\" height=\"200%\"><feGaussianBlur stdDeviation=\"\(number(deviation))\"/></filter>"
}

func disc(_ c: CGPoint, _ r: CGFloat, _ attributes: String) -> String {
	"<circle cx=\"\(number(c.x))\" cy=\"\(number(c.y))\" r=\"\(number(r))\" \(attributes)/>"
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ attributes: String) -> String {
	"<rect x=\"\(number(x))\" y=\"\(number(y))\" width=\"\(number(w))\" height=\"\(number(h))\" \(attributes)/>"
}

func full(_ attributes: String) -> String { box(0, 0, 1024, 1024, attributes) }

/// The coin mark's rings and $ as one path, `diameter` across, centred on `center`.
func mark(diameter: CGFloat, center: CGPoint, rim: CGFloat = 1) -> CGPath {
	let rings = ring(outer: 32, thickness: fullCoin.outerRing * rim).union(ring(outer: fullCoin.innerRadius + 1, thickness: 2))
	let s = diameter / 64
	return moved(rings.union(dollar(fullCoin)).normalized(), scale: s, dx: center.x - 32 * s, dy: center.y - 32 * s)
}

func markLayerSVG(_ path: CGPath, diameter: CGFloat = 620, fill: String) -> String {
	let s = diameter / 64, offset = (IconOutput.canvas - diameter) / 2
	return squareSVG(moved(path, scale: s, dx: offset, dy: offset), fill: fill, size: IconOutput.canvas)
}

struct SeededRandom {
	var state: UInt64
	mutating func next() -> CGFloat {
		state = state &* 6364136223846793005 &+ 1442695040888963407
		return CGFloat(state >> 33) / CGFloat(UInt64(1) << 31)
	}
	mutating func next(_ range: ClosedRange<CGFloat>) -> CGFloat { range.lowerBound + next() * (range.upperBound - range.lowerBound) }
}

// MARK: Coins

struct Metal {
	let hi, base, low, deep: String
	static let copper = Metal(hi: "#FFD9BC", base: "#DA8A57", low: "#A85A30", deep: "#5E2B13")
	static let nickel = Metal(hi: "#F1F0EA", base: "#B4B2AA", low: "#86847D", deep: "#4A4843")
	static let silver = Metal(hi: "#FFFFFF", base: "#D2D6DC", low: "#9BA2AB", deep: "#545B65")
	static let manganeseBrass = Metal(hi: "#FFF1B8", base: "#D6B25A", low: "#A1812F", deep: "#56400F")
	static let gold = Metal(hi: "#FFF4B5", base: "#F2C348", low: "#C48D1F", deep: "#6B470A")
}

enum CoinEdge { case smooth, reeded(Int) }

/// A struck coin seen almost face on: its face, the band of its edge below the
/// face (how thick it is), and the mark raised in relief with the outer ring as
/// its rim.
struct CoinArt {
	let center: CGPoint
	let radius: CGFloat
	let metal: Metal
	var thickness: CGFloat = 0
	var edge = CoinEdge.smooth
	var rim: CGFloat = 1

	var markPath: CGPath { mark(diameter: radius * 2, center: center, rim: rim) }
	var fieldRadius: CGFloat { radius * (32 - fullCoin.outerRing * rim) / 32 }

	func body() -> String {
		var svg = SVG()
		let c = center, r = radius, t = thickness, m = metal
		if t > 0 {
			svg.def(linearGradient("edge", [stop(0, m.deep), stop(0.16, m.low), stop(0.38, m.base), stop(0.5, m.hi), stop(0.66, m.base), stop(0.86, m.low), stop(1, m.deep)],
				from: CGPoint(x: c.x - r, y: 0), to: CGPoint(x: c.x + r, y: 0)))
			svg.add("<path d=\"M\(number(c.x - r)) \(number(c.y))V\(number(c.y + t))A\(number(r)) \(number(r)) 0 0 0 \(number(c.x + r)) \(number(c.y + t))V\(number(c.y))Z\" fill=\"url(#edge)\"/>")
			if case .reeded(let count) = edge {
				let visible = count / 2
				var reeds = "", shine = ""
				for i in 0..<visible {
					let a = CGFloat.pi * (CGFloat(i) + 0.5) / CGFloat(visible)
					let x = c.x + r * cos(a), y = c.y + r * sin(a)
					let w = max(0.8, 2 * .pi * r / CGFloat(count) * sin(a) * 0.42)
					reeds += box(x - w / 2, y - 2, w, t + 2, "")
					shine += box(x + w / 2, y - 2, w * 0.6, t + 2, "")
				}
				svg.add("<g fill=\"\(m.deep)\" fill-opacity=\"0.6\">\(reeds)</g><g fill=\"\(m.hi)\" fill-opacity=\"0.35\">\(shine)</g>")
			}
			svg.def(linearGradient("lip", [stop(0, "#000000", 0), stop(1, "#000000", 0.28)], from: CGPoint(x: 0, y: c.y), to: CGPoint(x: 0, y: c.y + r + t)))
			svg.add("<path d=\"M\(number(c.x - r)) \(number(c.y))V\(number(c.y + t))A\(number(r)) \(number(r)) 0 0 0 \(number(c.x + r)) \(number(c.y + t))V\(number(c.y))Z\" fill=\"url(#lip)\"/>")
		}
		svg.def(linearGradient("face", [stop(0, m.hi), stop(0.45, m.base), stop(1, m.low)],
			from: CGPoint(x: c.x - r * 0.75, y: c.y - r * 0.75), to: CGPoint(x: c.x + r * 0.75, y: c.y + r * 0.75)))
		svg.add(disc(c, r, "fill=\"url(#face)\""))
		svg.def(linearGradient("field", [stop(0, m.low), stop(0.55, m.base), stop(1, m.hi)],
			from: CGPoint(x: c.x - fieldRadius, y: c.y - fieldRadius), to: CGPoint(x: c.x + fieldRadius, y: c.y + fieldRadius)))
		svg.add(disc(c, fieldRadius, "fill=\"url(#field)\" fill-opacity=\"0.85\""))
		svg.def(radialGradient("sheen", [stop(0, "#FFFFFF", 0.42), stop(0.6, "#FFFFFF", 0.08), stop(1, "#FFFFFF", 0)],
			center: CGPoint(x: c.x - r * 0.28, y: c.y - r * 0.34), radius: r * 0.95))
		svg.add(disc(c, r, "fill=\"url(#sheen)\""))
		svg.def(blurFilter("soft", r * 0.014))
		svg.add("<path d=\"\(svgPath(markPath))\" fill=\"\(m.deep)\" fill-opacity=\"0.8\" transform=\"translate(\(number(r * 0.016)) \(number(r * 0.026)))\" filter=\"url(#soft)\"/>")
		return svg.text
	}

	func relief() -> String {
		var svg = SVG()
		let c = center, r = radius, m = metal
		svg.def(linearGradient("relief", [stop(0, m.hi), stop(0.6, m.hi), stop(1, m.base)],
			from: CGPoint(x: c.x - r * 0.7, y: c.y - r * 0.7), to: CGPoint(x: c.x + r * 0.7, y: c.y + r * 0.7)))
		svg.add("<path d=\"\(svgPath(markPath))\" fill=\"url(#relief)\"/>")
		return svg.text
	}

	var snowCap: (center: CGPoint, radius: CGFloat) { (center, radius) }
}

struct USCoin {
	let id: String
	let millimeters: CGFloat
	let thickness: CGFloat
	let metal: Metal
	let edge: CoinEdge
	var rim: CGFloat = 1

	static let all = [
		USCoin(id: "copper", millimeters: 19.05, thickness: 1.52, metal: .copper, edge: .smooth),
		USCoin(id: "nickel", millimeters: 21.21, thickness: 1.95, metal: .nickel, edge: .smooth),
		USCoin(id: "dime", millimeters: 17.91, thickness: 1.35, metal: .silver, edge: .reeded(118)),
		USCoin(id: "quarter", millimeters: 24.26, thickness: 1.75, metal: .silver, edge: .reeded(119)),
		USCoin(id: "half-dollar", millimeters: 30.61, thickness: 2.15, metal: .silver, edge: .reeded(150)),
		USCoin(id: "golden-dollar", millimeters: 26.49, thickness: 2.0, metal: .manganeseBrass, edge: .smooth, rim: 1.7)
	]

	/// Diameters map linearly from the dime's 17.91 mm to the half dollar's
	/// 30.61 mm onto 600 to 800 px, so a row of them reads as a set. The edge
	/// band is the true thickness at the coin's own scale, foreshortened.
	var art: CoinArt {
		let diameter = 600 + (millimeters - 17.91) / (30.61 - 17.91) * 200
		let band = thickness * diameter / millimeters * 0.6
		return CoinArt(center: CGPoint(x: 512, y: 512 - band / 2), radius: diameter / 2, metal: metal, thickness: band, edge: edge, rim: rim)
	}
}

func coinVariant(id: String, art: CoinArt) -> IconVariant {
	IconVariant(id: id, fill: ("#2A1CA8", "#1B1A24"), groups: [
		IconGroup(layers: [IconLayer(name: "2-relief", light: art.relief(), glass: true)], shadow: ("neutral", 0.25)),
		IconGroup(layers: [IconLayer(name: "1-coin", light: art.body())], shadow: ("neutral", 0.6)),
		IconGroup(layers: [IconLayer(name: "0-ground", light: brandGround(dark: false), dark: brandGround(dark: true))], shadow: ("none", 0))
	], coin: art.snowCap)
}

// MARK: Variants

func accentPresets() throws -> [(id: String, fill: String, inkDark: String)] {
	let source = try String(contentsOf: IconOutput.accentSource, encoding: .utf8)
	var rawValues: [String: String] = [:]
	for match in source.matches(of: #/case (\w+)(?: = "(\w+)")?\R/#) { rawValues[String(match.1)] = String(match.2 ?? match.1) }
	return source.matches(of: #/case \.(\w+): \(0x([0-9a-f]{6}), 0x([0-9a-f]{6}), 0x([0-9a-f]{6}), 0x([0-9a-f]{6})\)/#).map { match in
		(rawValues[String(match.1)] ?? String(match.1), "#" + match.4.uppercased(), "#" + match.3.uppercased())
	}.filter { $0.id != "amethyst" }
}

/// Standard's recipe on a preset's fill: white glass rings and $ in light, the
/// preset's dark ink on graphite in dark.
func accentVariant(id: String, fill: String, inkDark: String) -> IconVariant {
	IconVariant(id: "accent-\(id)", fill: (fill, "#1B1A24"), gradientFill: true, groups: [
		IconGroup(layers: [IconLayer(name: "2-dollar", light: markLayerSVG(coinDollar, fill: Palette.white), glass: true, darkFill: inkDark)], translucency: 0.2),
		IconGroup(layers: [IconLayer(name: "1-rings", light: markLayerSVG(coinRings, fill: Palette.white), glass: true, darkFill: inkDark)], translucency: 0.3)
	], coin: IconOutput.standardCoin)
}

func funVariants() -> [IconVariant] {
	[ledger(), nightDeposit(), envelope(), pixel(.arcade), receipt()]
		+ USCoin.all.map { coinVariant(id: $0.id, art: $0.art) }
}

// MARK: Ledger

func ledgerPaper(dark: Bool) -> String {
	var svg = SVG()
	let paper = dark ? ("#272C24", "#1C201A") : ("#F5F6E8", "#E5EAD3")
	let rule = dark ? "#3F5E4E" : "#A9CDB9"
	let heavy = dark ? "#5A8670" : "#6FA88C"
	let red = dark ? "#8E4C4C" : "#D97C7C"
	svg.def(linearGradient("paper", [stop(0, paper.0), stop(1, paper.1)], from: .zero, to: CGPoint(x: 0, y: 1024)))
	svg.add(full("fill=\"url(#paper)\""))
	svg.add(box(0, 0, 1024, 168, "fill=\"\(heavy)\" fill-opacity=\"0.13\""))
	let rows = stride(from: CGFloat(236), through: 1024, by: 56).map { box(0, $0 - 1.5, 1024, 3, "") }.joined()
	let columns = [CGFloat(600), 664, 728, 860, 924].map { box($0 - 1.5, 0, 3, 1024, "") }.joined()
	svg.add("<g fill=\"\(rule)\">\(rows)\(columns)</g>")
	svg.add("<g fill=\"\(heavy)\">\(box(0, 166, 1024, 4, ""))\(box(0, 176, 1024, 4, ""))</g>")
	svg.add("<g fill=\"\(red)\">\(box(124, 0, 4, 1024, ""))\(box(134, 0, 4, 1024, ""))\(box(790, 0, 4, 1024, ""))\(box(800, 0, 4, 1024, ""))</g>")
	return svg.text
}

func ledger() -> IconVariant {
	IconVariant(id: "ledger", fill: ("#F1F3E3", "#22261F"), groups: [
		IconGroup(layers: [IconLayer(name: "2-dollar", light: markLayerSVG(coinDollar, fill: Palette.primary), glass: true, darkFill: Palette.primaryDarkMode)], shadow: ("neutral", 0.35)),
		IconGroup(layers: [IconLayer(name: "1-rings", light: markLayerSVG(coinRings, fill: Palette.primary), glass: true, darkFill: Palette.primaryDarkMode)], shadow: ("neutral", 0.35)),
		IconGroup(layers: [IconLayer(name: "0-paper", light: ledgerPaper(dark: false), dark: ledgerPaper(dark: true))], shadow: ("none", 0))
	], coin: IconOutput.standardCoin)
}

// MARK: Night deposit

func sparkle(_ c: CGPoint, _ length: CGFloat) -> String {
	let w = length * 0.22
	let points = [(0, -length), (w, -w), (length, 0), (w, w), (0, length), (-w, w), (-length, 0), (-w, -w)]
	return "M" + points.map { "\(number(c.x + $0.0)) \(number(c.y + $0.1))" }.joined(separator: "L") + "Z"
}

func nightSky(dark: Bool, moon: CoinArt) -> String {
	var svg = SVG()
	let sky = dark ? ("#03051A", "#111A48") : ("#101C5C", "#4B58B4")
	let night = dark ? "#020309" : "#060A22"
	let lamp = "#FFCB5C"
	svg.def(linearGradient("sky", [stop(0, sky.0), stop(1, sky.1)], from: .zero, to: CGPoint(x: 0, y: 960)))
	svg.add(full("fill=\"url(#sky)\""))
	if !dark {
		svg.def(linearGradient("dusk", [stop(0, "#F59E6B", 0), stop(1, "#F59E6B", 0.45)], from: CGPoint(x: 0, y: 640), to: CGPoint(x: 0, y: 1000)))
		svg.add(full("fill=\"url(#dusk)\""))
	}
	svg.def(radialGradient("halo", [stop(0.5, lamp, dark ? 0.4 : 0.5), stop(0.72, lamp, 0.12), stop(1, lamp, 0)], center: moon.center, radius: moon.radius * 1.9))
	svg.add(full("fill=\"url(#halo)\""))

	var random = SeededRandom(state: 11)
	var dots = "", twinkles = ""
	var placed = 0
	while placed < 52 {
		let p = CGPoint(x: random.next(36...988), y: random.next(36...720))
		let size = random.next(), brightness = random.next(0.45...1)
		guard hypot(p.x - moon.center.x, p.y - moon.center.y) > moon.radius * 1.22 else { continue }
		placed += 1
		if size > 0.9 {
			twinkles += "<path d=\"\(sparkle(p, 16 + size * 10))\" fill-opacity=\"\(number(brightness))\"/>"
		} else {
			dots += disc(p, 1.6 + size * 3.2, "fill-opacity=\"\(number(brightness * (dark ? 0.75 : 0.9)))\"")
		}
	}
	svg.add("<g fill=\"#FFFFFF\">\(dots)\(twinkles)</g>")

	// A sleeping street with the bank in the middle, its night deposit lit.
	var buildings = "", windows = ""
	var x: CGFloat = -10
	while x < 1034 {
		let width = random.next(64...118)
		if x + width > 330, x < 694 { x = 694; continue }
		let height = x < 0 || x > 860 ? random.next(260...340) : random.next(150...250)
		buildings += box(x, 1024 - height, width - 4, height, "")
		var wy = 1024 - height + 24
		while wy < 1000 {
			var wx = x + 14
			while wx + 12 < x + width - 14 {
				if random.next() < 0.22 { windows += box(wx, wy, 12, 16, "") }
				wx += 24
			}
			wy += 34
		}
		x += width
	}
	svg.add("<g fill=\"\(night)\">\(buildings)</g>")
	svg.add("<g fill=\"\(lamp)\" fill-opacity=\"\(dark ? 0.55 : 0.75)\">\(windows)</g>")
	svg.add(box(392, 842, 240, 92, "fill=\"\(lamp)\" fill-opacity=\"\(dark ? 0.5 : 0.65)\""))
	let columns = (0..<6).map { box(400 + CGFloat($0) * 42.4, 842, 20, 92, "") }.joined()
	svg.add("<g fill=\"\(night)\">"
		+ "<path d=\"M352 822L512 744L672 822Z\"/>"
		+ box(366, 820, 292, 24, "") + columns
		+ box(374, 930, 276, 22, "") + box(358, 950, 308, 22, "") + box(342, 970, 340, 60, "")
		+ "</g>")
	return svg.text
}

func nightDeposit() -> IconVariant {
	let moon = CoinArt(center: CGPoint(x: 512, y: 418), radius: 252, metal: .gold)
	return IconVariant(id: "night-deposit", fill: ("#0A1238", "#03051A"), groups: [
		IconGroup(layers: [IconLayer(name: "2-relief", light: moon.relief(), glass: true)], shadow: ("neutral", 0.2)),
		IconGroup(layers: [IconLayer(name: "1-moon", light: moon.body())], shadow: ("none", 0)),
		IconGroup(layers: [IconLayer(name: "0-sky", light: nightSky(dark: false, moon: moon), dark: nightSky(dark: true, moon: moon))], shadow: ("none", 0))
	], coin: moon.snowCap)
}

// MARK: Envelope

func kraftEnvelope(dark: Bool) -> String {
	var svg = SVG()
	let k = dark ? (hi: "#8C6E48", base: "#6F5536", low: "#59432A", crease: "#3A2A19") : (hi: "#E4C796", base: "#CFA971", low: "#B48B53", crease: "#8E6A38")
	svg.def(linearGradient("paper", [stop(0, k.hi), stop(1, k.base)], from: .zero, to: CGPoint(x: 0, y: 1024)))
	svg.add(full("fill=\"url(#paper)\""))
	svg.def(linearGradient("bottom", [stop(0, k.low, 0.2), stop(1, k.low, 0.75)], from: CGPoint(x: 0, y: 540), to: CGPoint(x: 0, y: 1024)))
	svg.add("<path d=\"M-20 1044L512 548L1044 1044Z\" fill=\"url(#bottom)\"/>")
	svg.add("<path d=\"M-20 1044L512 548L1044 1044\" fill=\"none\" stroke=\"\(k.crease)\" stroke-opacity=\"0.45\" stroke-width=\"4\"/>")
	let flap = "M-20 -20H1044V40L548 590Q512 622 476 590L-20 40Z"
	svg.def(blurFilter("drop", 14))
	svg.add("<path d=\"\(flap)\" fill=\"#000000\" fill-opacity=\"\(dark ? 0.45 : 0.3)\" transform=\"translate(0 16)\" filter=\"url(#drop)\"/>")
	svg.def(linearGradient("flap", [stop(0, k.hi), stop(1, k.base)], from: .zero, to: CGPoint(x: 0, y: 620)))
	svg.add("<path d=\"\(flap)\" fill=\"url(#flap)\"/>")
	svg.add("<path d=\"M-20 40L476 590Q512 622 548 590L1044 40\" fill=\"none\" stroke=\"\(k.crease)\" stroke-opacity=\"0.5\" stroke-width=\"3\"/>")
	return svg.text
}

struct WaxSeal {
	let center: CGPoint
	let radius: CGFloat
	let dark: Bool

	var wax: (hi: String, base: String, low: String) { dark ? ("#5E52D8", "#3125A8", "#1A1170") : ("#4A3CC8", "#23169C", "#140A5E") }
	var impressionLight: String { dark ? "#9C92FF" : "#8C80F0" }
	var impression: CGFloat { radius * 0.76 }

	func wobble(_ a: CGFloat) -> CGFloat { 1 + 0.045 * sin(5 * a + 0.7) + 0.03 * sin(9 * a + 2.1) + 0.018 * sin(14 * a + 0.3) }
	/// The snow cap rests on the top of the blob, where the wobble pulls it in a little.
	var snowCap: (center: CGPoint, radius: CGFloat) { (center, radius * wobble(1.5 * .pi)) }

	var outline: String {
		var d = ""
		for i in 0...180 {
			let a = CGFloat(i) / 180 * 2 * .pi
			let p = CGPoint(x: center.x + cos(a) * radius * wobble(a), y: center.y + sin(a) * radius * wobble(a))
			d += (i == 0 ? "M" : "L") + "\(number(p.x)) \(number(p.y))"
		}
		return d + "Z"
	}

	func body() -> String {
		var svg = SVG()
		let c = center, r = radius
		svg.def(radialGradient("wax", [stop(0, wax.hi), stop(0.55, wax.base), stop(1, wax.low)], center: c, radius: r * 1.15, focus: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4)))
		svg.add("<path d=\"\(outline)\" fill=\"url(#wax)\"/>")
		svg.def(linearGradient("well", [stop(0, wax.low), stop(1, wax.base)], from: CGPoint(x: c.x, y: c.y - impression), to: CGPoint(x: c.x, y: c.y + impression)))
		svg.add(disc(c, impression, "fill=\"url(#well)\""))
		svg.def(blurFilter("inner", r * 0.025))
		svg.add(disc(CGPoint(x: c.x + r * 0.015, y: c.y + r * 0.03), impression, "fill=\"none\" stroke=\"#000000\" stroke-opacity=\"0.45\" stroke-width=\"\(number(r * 0.04))\" filter=\"url(#inner)\""))
		return svg.text
	}

	func relief() -> String {
		var svg = SVG()
		let c = center, d = impression * 2
		svg.def(linearGradient("relief", [stop(0, impressionLight), stop(1, wax.hi)], from: CGPoint(x: c.x - d / 2, y: c.y - d / 2), to: CGPoint(x: c.x + d / 2, y: c.y + d / 2)))
		svg.add("<path d=\"\(svgPath(mark(diameter: d, center: c)))\" fill=\"url(#relief)\"/>")
		return svg.text
	}
}

func envelope() -> IconVariant {
	let light = WaxSeal(center: CGPoint(x: 512, y: 600), radius: 214, dark: false)
	let dark = WaxSeal(center: light.center, radius: light.radius, dark: true)
	return IconVariant(id: "envelope", fill: ("#CFA971", "#6F5536"), groups: [
		IconGroup(layers: [IconLayer(name: "2-relief", light: light.relief(), dark: dark.relief(), glass: true)], shadow: ("neutral", 0.3)),
		IconGroup(layers: [IconLayer(name: "1-seal", light: light.body(), dark: dark.body(), glass: true)], shadow: ("neutral", 0.55)),
		IconGroup(layers: [IconLayer(name: "0-envelope", light: kraftEnvelope(dark: false), dark: kraftEnvelope(dark: true))], shadow: ("none", 0))
	], coin: light.snowCap)
}

// MARK: Receipt

enum ReceiptLayout {
	static let left: CGFloat = 262, right: CGFloat = 762, top: CGFloat = 92, bottom: CGFloat = 920
	static let logo = (center: CGPoint(x: 512, y: 246), radius: CGFloat(124))
}

func receiptSlip(dark: Bool) -> String {
	typealias L = ReceiptLayout
	var svg = SVG()
	let paper = dark ? ("#E2E0D8", "#C9C6BC") : ("#FFFFFF", "#ECEBE5")
	let ink = dark ? "#24232A" : "#1E1D24"
	let faint = dark ? "#8D8B84" : "#ABAAA3"
	let teeth = 20
	let tooth = (L.right - L.left) / CGFloat(teeth)
	var edge = "M\(number(L.left)) \(number(L.top))H\(number(L.right))V\(number(L.bottom))"
	for i in 0..<teeth {
		let x = L.right - CGFloat(i) * tooth
		edge += "L\(number(x - tooth / 2)) \(number(L.bottom + 20))L\(number(x - tooth)) \(number(L.bottom))"
	}
	edge += "Z"
	svg.def(linearGradient("paper", [stop(0, paper.1), stop(0.05, paper.0), stop(0.7, paper.0), stop(1, paper.1)], from: CGPoint(x: 0, y: L.top), to: CGPoint(x: 0, y: L.bottom + 20)))
	svg.add("<path d=\"\(edge)\" fill=\"url(#paper)\"/>")
	svg.add("<path d=\"\(svgPath(mark(diameter: L.logo.radius * 2, center: L.logo.center)))\" fill=\"\(Palette.primary)\"/>")

	func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: String) -> String { box(x, y - h / 2, w, h, "rx=\"\(number(h / 2))\" fill=\"\(color)\"") }
	let inner = (left: L.left + 44, right: L.right - 44)
	var print = bar(512 - 120, 420, 240, 16, faint) + bar(512 - 84, 452, 168, 12, faint)
	for (i, width) in [CGFloat(190), 236, 150].enumerated() {
		let y = 556 + CGFloat(i) * 46
		print += bar(inner.left, y, width, 14, faint) + bar(inner.right - 72, y, 72, 14, faint)
	}
	print += bar(inner.left, 744, 124, 22, ink) + bar(inner.right - 112, 744, 112, 22, ink)
	svg.add(print)
	svg.add("<path d=\"M\(number(inner.left)) 500H\(number(inner.right))M\(number(inner.left)) 696H\(number(inner.right))\" stroke=\"\(faint)\" stroke-width=\"5\" stroke-dasharray=\"14 10\"/>")
	var random = SeededRandom(state: 5)
	var x = inner.left + 20, bars = ""
	while x < inner.right - 24 {
		let w = [3, 3, 5, 7, 9][Int(random.next() * 5) % 5]
		bars += box(x, 800, CGFloat(w), 74, "")
		x += CGFloat(w) + [4, 5, 7, 9][Int(random.next() * 4) % 4]
	}
	svg.add("<g fill=\"\(ink)\">\(bars)</g>")
	return svg.text
}

func brandGround(dark: Bool) -> String {
	var svg = SVG()
	let ground = dark ? ("#2C2A38", "#17161E") : ("#3B2FC0", "#1C1180")
	svg.def(linearGradient("ground", [stop(0, ground.0), stop(1, ground.1)], from: .zero, to: CGPoint(x: 0, y: 1024)))
	svg.add(full("fill=\"url(#ground)\""))
	return svg.text
}

func receipt() -> IconVariant {
	IconVariant(id: "receipt", fill: ("#2A1CA8", "#1B1A24"), groups: [
		IconGroup(layers: [IconLayer(name: "1-slip", light: receiptSlip(dark: false), dark: receiptSlip(dark: true))], shadow: ("neutral", 0.6)),
		IconGroup(layers: [IconLayer(name: "0-ground", light: brandGround(dark: false), dark: brandGround(dark: true))], shadow: ("none", 0))
	], coin: ReceiptLayout.logo)
}

// MARK: Pixel

// The coin as a sprite on a 32-cell grid: one cell is 32 px at 1024 and one
// pixel at 32, so every Dock size is a whole multiple of the grid. Circles are
// cut by distance from the centre, the $ is placed by hand.

enum PixelDirection: String, CaseIterable {
	case arcade, handheld, oneBit = "one-bit"
}

enum PixelRole { case outline, rimLight, rim, rimShadow, ring, field, glyph, glint, glintSoft, shadow }

enum PixelCoin {
	static let size = 32
	static let cell: CGFloat = 32
	/// Cells whose centres fall inside these radii make the coin, the rim and
	/// the inner ring. 10.2 cuts the classic 20-cell circle (4, 6, 7, 8, 9, 9, 10…).
	static let edges = (coin: CGFloat(10.2), rim: CGFloat(8.3), ring: CGFloat(7.3))
	static let radius: CGFloat = 10
	static let dollar = [
		"..##..",
		".####.",
		"##..##",
		"##....",
		".###..",
		"..###.",
		"....##",
		"##..##",
		".####.",
		"..##.."
	]
	static let glints: [(x: Int, y: Int, role: PixelRole)] = [
		(22, 8, .glint), (21, 8, .glintSoft), (23, 8, .glintSoft), (22, 7, .glintSoft), (22, 9, .glintSoft), (24, 8, .glintSoft), (22, 6, .glintSoft),
		(9, 10, .glint), (10, 9, .glint), (8, 11, .glintSoft), (11, 8, .glintSoft)
	]

	static let cells: [[PixelRole?]] = {
		var cells = [[PixelRole?]](repeating: [PixelRole?](repeating: nil, count: size), count: size)
		let middle = CGFloat(size) / 2
		for y in 0..<size {
			for x in 0..<size {
				let d = hypot(CGFloat(x) + 0.5 - middle, CGFloat(y) + 0.5 - middle)
				guard d < edges.coin else { continue }
				let lean = CGFloat(x + y + 1 - size)
				cells[y][x] = d >= edges.rim ? (lean <= -5 ? .rimLight : lean >= 5 ? .rimShadow : .rim) : d >= edges.ring ? .ring : .field
			}
		}
		let coin = cells
		for y in 1..<size - 1 {
			for x in 1..<size - 1 where coin[y][x] != nil {
				if [coin[y][x - 1], coin[y][x + 1], coin[y - 1][x], coin[y + 1][x]].contains(where: { $0 == nil }) { cells[y][x] = .outline }
			}
		}
		let top = size / 2 - dollar.count / 2, left = size / 2 - dollar[0].count / 2
		for (row, line) in dollar.enumerated() {
			for (column, character) in line.enumerated() where character == "#" { cells[top + row][left + column] = .glyph }
		}
		for y in 1..<size {
			for x in 1..<size where coin[y][x] == nil && coin[y - 1][x - 1] != nil { cells[y][x] = .shadow }
		}
		for glint in glints { cells[glint.y][glint.x] = glint.role }
		return cells
	}()
}

struct PixelPalette {
	let roles: [PixelRole: String]
	let ground: (Int, Int) -> String

	static func of(_ direction: PixelDirection, dark: Bool) -> PixelPalette {
		switch direction {
		case .arcade:
			let bands = dark ? ["#2D2B3A", "#262432", "#201E2A", "#1A1923"] : ["#3E31C6", "#3426B6", "#2A1CA8", "#21149A"]
			let gold: [PixelRole: String] = [
				.outline: "#3D1E00", .rimLight: "#FFF0A0", .rim: "#FFCB36", .rimShadow: "#DD8F0A", .ring: "#B86A00",
				.field: "#F5B42A", .glyph: "#7A3E00", .glint: "#FFFFFF", .glintSoft: "#FFF3C4",
				.shadow: dark ? "#0D0C13" : "#120A5C"
			]
			return PixelPalette(roles: gold) { x, y in
				let band = min(y / 8, bands.count - 1)
				let blending = y % 8 >= 6 && band < bands.count - 1 && (x + y) % 2 == 0
				return bands[blending ? band + 1 : band]
			}
		case .handheld:
			let shades = dark ? ["#E0F8D0", "#88C070", "#346856", "#081820"] : ["#0F380F", "#306230", "#8BAC0F", "#9BBC0F"]
			let roles: [PixelRole: String] = [
				.outline: shades[0], .rimLight: shades[3], .rim: shades[2], .rimShadow: shades[1], .ring: shades[1],
				.field: shades[2], .glyph: shades[0], .glint: shades[3], .glintSoft: shades[2], .shadow: shades[1]
			]
			return PixelPalette(roles: roles) { _, _ in shades[3] }
		case .oneBit:
			let ink = dark ? "#F4F4EE" : "#111111", paper = dark ? "#111111" : "#F4F4EE"
			let roles: [PixelRole: String] = [
				.outline: ink, .rimLight: paper, .rim: paper, .rimShadow: "dither", .ring: ink,
				.field: paper, .glyph: ink, .glint: ink, .glintSoft: ink, .shadow: "dither"
			]
			return PixelPalette(roles: roles) { _, _ in paper }
		}
	}

	func color(_ x: Int, _ y: Int) -> String {
		guard let role = PixelCoin.cells[y][x], let color = roles[role] else { return ground(x, y) }
		guard color == "dither" else { return color }
		return (x + y) % 2 == 0 ? roles[.outline]! : ground(x, y)
	}
}

func pixelArt(_ direction: PixelDirection, dark: Bool) -> String {
	var svg = SVG()
	let palette = PixelPalette.of(direction, dark: dark)
	let s = PixelCoin.cell, n = PixelCoin.size
	if direction == .handheld {
		svg.add(full("fill=\"\(palette.ground(0, 0))\""))
		svg.add(full("fill=\"#000000\" fill-opacity=\"0.12\""))
		for y in 0..<n {
			for x in 0..<n { svg.add(box(CGFloat(x) * s + 1.5, CGFloat(y) * s + 1.5, s - 3, s - 3, "fill=\"\(palette.color(x, y))\"")) }
		}
		return svg.text
	}
	for y in 0..<n {
		var x = 0
		while x < n {
			let color = palette.color(x, y)
			var end = x + 1
			while end < n, palette.color(end, y) == color { end += 1 }
			svg.add(box(CGFloat(x) * s, CGFloat(y) * s, CGFloat(end - x) * s, s, "fill=\"\(color)\""))
			x = end
		}
	}
	if direction == .arcade {
		svg.def("<pattern id=\"scan\" width=\"8\" height=\"8\" patternUnits=\"userSpaceOnUse\">\(box(0, 5, 8, 3, "fill=\"#000000\" fill-opacity=\"0.16\""))</pattern>")
		svg.add(full("fill=\"url(#scan)\""))
		svg.def(radialGradient("tube", [stop(0.6, "#000000", 0), stop(1, "#000000", 0.32)], center: CGPoint(x: 512, y: 512), radius: 740))
		svg.add(full("fill=\"url(#tube)\""))
	}
	return svg.text
}

func pixel(_ direction: PixelDirection) -> IconVariant {
	let ground = PixelPalette.of(direction, dark: false).ground(0, 16)
	return IconVariant(id: direction == .arcade ? "pixel" : "pixel-\(direction.rawValue)", fill: (ground, PixelPalette.of(direction, dark: true).ground(0, 16)), groups: [
		IconGroup(layers: [IconLayer(name: "0-sprite", light: pixelArt(direction, dark: false), dark: pixelArt(direction, dark: true))], shadow: ("none", 0))
	], coin: (CGPoint(x: 512, y: 512), PixelCoin.radius * PixelCoin.cell))
}

/// The proposal's Pixel sketch, kept for the preview: the coin thresholded onto
/// 24 cells, each cell a rounded-off square with an offset shade.
func pixelSketch() -> IconVariant {
	let n = 24
	let context = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
	context.translateBy(x: 0, y: CGFloat(n))
	context.scaleBy(x: CGFloat(n) / 1024, y: -CGFloat(n) / 1024)
	context.addPath(moved(coinRings.union(coinDollar), scale: 620 / 64, dx: 202, dy: 202))
	context.setFillColor(gray: 1, alpha: 1)
	context.fillPath()
	let data = context.data!.assumingMemoryBound(to: UInt8.self)
	let s = CGFloat(1024) / CGFloat(n)
	func art(dark: Bool) -> String {
		var svg = SVG()
		svg.def(linearGradient("ground", [stop(0, dark ? "#1D1B3A" : "#2D2A58"), stop(1, dark ? "#121126" : "#1D1B3A")], from: .zero, to: CGPoint(x: 0, y: 1024)))
		svg.add(full("fill=\"url(#ground)\""))
		var shade = "", gold = ""
		for y in 0..<n {
			for x in 0..<n where data[y * n + x] > 90 {
				shade += box(CGFloat(x) * s + 8, CGFloat(y) * s + 8, s - 2, s - 2, "")
				gold += box(CGFloat(x) * s, CGFloat(y) * s, s - 2, s - 2, "")
			}
		}
		svg.add("<g fill=\"\(dark ? "#5A3B00" : "#8A5A00")\">\(shade)</g><g fill=\"#F5C542\">\(gold)</g>")
		return svg.text
	}
	return IconVariant(id: "pixel-sketch", groups: [
		IconGroup(layers: [IconLayer(name: "0-sprite", light: art(dark: false), dark: art(dark: true))], shadow: ("none", 0))
	], coin: IconOutput.standardCoin)
}

// MARK: Rendering

func saveHEIC(_ image: CGImage, to url: URL) throws {
	guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
	CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
	guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

func loadImage(_ url: URL) -> CGImage {
	let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
	return CGImageSourceCreateImageAtIndex(source, 0, nil)!
}

/// What the Dock does with the 1024 px bitmap at small sizes.
func downsample(_ image: CGImage, to size: Int) -> CGImage {
	let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
		space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
	context.interpolationQuality = .high
	context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
	return context.makeImage()!
}

func renderAll(_ jobs: [(bundle: URL, rendition: String, out: URL)]) throws {
	let lock = NSLock()
	var failures: [String] = []
	DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
		let job = jobs[i]
		do { try renderIcon(job.bundle, rendition: job.rendition, size: 512, scale: 2, to: job.out) } catch {
			lock.lock(); failures.append(job.out.lastPathComponent); lock.unlock()
		}
	}
	guard failures.isEmpty else { fatalError("ictool failed for \(failures.joined(separator: ", "))") }
}

func appIconArtworkSwift(_ coins: [(id: String, coin: (center: CGPoint, radius: CGFloat))]) -> String {
	let entries = coins.map { "\t\t\"\($0.id)\": (CGPoint(x: \(number($0.coin.center.x)), y: \(number($0.coin.center.y))), \(number($0.coin.radius)))," }
	return """
	// Generated by tools/brand/build-brand.swift. Edit the generator, not this file.

	import CoreGraphics

	enum AppIconArtwork {
		static let canvas: CGFloat = 1024
		/// Where each rendered icon's coin sits in its 1024 px image: center and outer radius.
		static let coins: [String: (center: CGPoint, radius: CGFloat)] = [
	\(entries.joined(separator: "\n"))
		]
	}

	"""
}

func buildIconVariants() throws {
	guard fm.fileExists(atPath: ictool.path) else {
		print("Icon Composer's ictool is missing; skipped the App icon variants")
		return
	}
	let scratch = fm.temporaryDirectory.appending(path: "veritas-app-icons-\(ProcessInfo.processInfo.processIdentifier)")
	defer { try? fm.removeItem(at: scratch) }

	let standard = (id: "standard", bundle: brand.appending(path: "app-icon/AppIcon.icon"), coin: IconOutput.standardCoin)
	let fun = funVariants()
	let accents = try accentPresets().map { accentVariant(id: $0.id, fill: $0.fill, inkDark: $0.inkDark) }
	let explorations = [pixelSketch(), pixel(.handheld), pixel(.oneBit)]

	try? fm.removeItem(at: IconOutput.variants)
	var shipped = [standard]
	for v in fun {
		let bundle = IconOutput.variants.appending(path: "\(v.id).icon")
		try writeIconBundle(v, to: bundle)
		shipped.append((v.id, bundle, v.coin))
	}
	for v in accents {
		let bundle = scratch.appending(path: "\(v.id).icon")
		try writeIconBundle(v, to: bundle)
		shipped.append((v.id, bundle, v.coin))
	}
	var everything = shipped.map { (id: $0.id, bundle: $0.bundle) }
	for v in explorations {
		let bundle = scratch.appending(path: "\(v.id).icon")
		try writeIconBundle(v, to: bundle)
		everything.append((v.id, bundle))
	}

	let pngs = scratch.appending(path: "png")
	func png(_ id: String, _ form: String) -> URL { pngs.appending(path: "\(id)-\(form).png") }
	try renderAll(everything.flatMap { item in
		[(item.bundle, "Default", png(item.id, "light")), (item.bundle, "Dark", png(item.id, "dark"))]
	})

	try? fm.removeItem(at: IconOutput.renders)
	try fm.createDirectory(at: IconOutput.renders, withIntermediateDirectories: true)
	for item in shipped {
		for form in ["light", "dark"] { try saveHEIC(loadImage(png(item.id, form)), to: IconOutput.renders.appending(path: "\(item.id)-\(form).heic")) }
	}
	try fm.createDirectory(at: IconOutput.artwork.deletingLastPathComponent(), withIntermediateDirectories: true)
	try appIconArtworkSwift(shipped.map { ($0.id, $0.coin) }).write(to: IconOutput.artwork, atomically: true, encoding: .utf8)

	let sections: [(title: String, ids: [String])] = [
		("Standard and the fun icons", ["standard", "ledger", "night-deposit", "envelope", "pixel", "receipt"]),
		("Coins: penny (copper), nickel, dime, quarter, half dollar, golden dollar", USCoin.all.map(\.id)),
		("Match accent", accents.map(\.id)),
		("Pixel: the proposal's sketch, then arcade (the pick), handheld and one-bit", ["pixel-sketch", "pixel", "pixel-handheld", "pixel-one-bit"])
	]
	try savePNG(variantsPreview(sections) { id, form in loadImage(png(id, form)) }, "app-icon/variants-preview.png")
	let bytes = try fm.contentsOfDirectory(at: IconOutput.renders, includingPropertiesForKeys: [.fileSizeKey]).reduce(0) {
		$0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
	}
	print("Built \(shipped.count) App icons, \(fun.count) source bundles and \(bytes / 1024) KB of renders")
}

func variantsPreview(_ sections: [(title: String, ids: [String])], image: (String, String) -> CGImage) -> NSBitmapImageRep {
	let margin: CGFloat = 60, columns = 4, gap: CGFloat = 24
	let ground = NSSize(width: 330, height: 220), tile = NSSize(width: ground.width * 2, height: ground.height + 34)
	let rows = sections.map { ($0.ids.count + columns - 1) / columns }.reduce(0, +)
	let width = Int(margin * 2 + CGFloat(columns) * tile.width + CGFloat(columns - 1) * gap)
	let height = Int(margin + 70 + CGFloat(sections.count) * 56 + CGFloat(rows) * (tile.height + gap) + margin)
	func draw(_ cg: CGImage, in rect: NSRect, smooth: Bool = true) {
		NSGraphicsContext.current?.imageInterpolation = smooth ? .high : .none
		NSImage(cgImage: cg, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
	}
	return sheet(width: width, height: height) {
		label("App icon variants: light and dark at 1024 (shown at 180), 32 and 16 px at actual size, and 32 px enlarged 3×", at: NSPoint(x: margin, y: margin - 10), size: 30, color: hex("#1C1C21"))
		var y = margin + 70
		for section in sections {
			label(section.title, at: NSPoint(x: margin, y: y + 6), size: 24, color: hex("#1C1C21"))
			y += 56
			for (i, id) in section.ids.enumerated() {
				if i > 0, i % columns == 0 { y += tile.height + gap }
				let x = margin + CGFloat(i % columns) * (tile.width + gap)
				label(id, at: NSPoint(x: x, y: y))
				for (j, form) in ["light", "dark"].enumerated() {
					let rect = NSRect(x: x + CGFloat(j) * ground.width, y: y + 34, width: ground.width, height: ground.height)
					hex(form == "light" ? "#E9E9EE" : "#1E1E23").setFill()
					rect.fill()
					let icon = image(id, form)
					draw(icon, in: NSRect(x: rect.minX + 16, y: rect.minY + 20, width: 180, height: 180))
					let small = downsample(icon, to: 32)
					draw(small, in: NSRect(x: rect.minX + 214, y: rect.minY + 20, width: 32, height: 32), smooth: false)
					draw(downsample(icon, to: 16), in: NSRect(x: rect.minX + 262, y: rect.minY + 28, width: 16, height: 16), smooth: false)
					draw(small, in: NSRect(x: rect.minX + 214, y: rect.minY + 84, width: 96, height: 96), smooth: false)
				}
			}
			y += tile.height + gap
		}
	}
}
