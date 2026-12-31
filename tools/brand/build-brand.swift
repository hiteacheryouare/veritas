// Builds every Veritas brand asset from two sources: the traced wordmark
// (design/brand/source/wordmark-traced.svg, from trace-wordmark.swift) and the
// coin, drawn here from the geometry of Bootstrap Icons' "coin" (MIT).
//
//     swift tools/brand/build-brand.swift          everything
//     swift tools/brand/build-brand.swift icons    only the App icon variants
//     swift tools/brand/build-brand.swift social   only the link preview, social/og.png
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
if CommandLine.arguments.dropFirst().first == "social" {
	try buildSocialCard()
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

// Link previews: the white lockup centred on primary, at the 1200 × 630 size sites read for og:image.
func buildSocialCard() throws {
	let lockup = NSImage(contentsOf: brand.appending(path: "svg/lockup-horizontal-white-on-primary.svg"))!
	let width = 1200, height = 630
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
	NSGraphicsContext.current?.imageInterpolation = .high
	hex(Palette.primary).setFill()
	NSRect(x: 0, y: 0, width: width, height: height).fill()
	let w: CGFloat = 760
	let h = w * lockup.size.height / lockup.size.width
	lockup.draw(in: NSRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
	NSGraphicsContext.restoreGraphicsState()
	try savePNG(rep, "social/og.png")
}

try buildSocialCard()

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
		+ BankNotes.all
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

// MARK: Bank notes

extension DefaultStringInterpolation {
	mutating func appendInterpolation(_ v: CGFloat) { appendLiteral(number(v)) }
}

/// Thirteen notes from design/mockups/bank-notes.html, each drawn by a function
/// of its own. The light form is the note by day and the dark form is the same
/// note under a UV lamp, where only what design/bank-notes.md lists glows.
enum BankNotes {
	struct Art {
		var paper = ""
		/// What passes in front of the coin: the wave, the ship, the swan.
		var front = ""
		var numerals = ""
		var ink: String
		var face: String
	}

	struct Coin {
		let x: CGFloat, y: CGFloat, size: CGFloat
		let symbol: Symbol
	}

	static let all: [IconVariant] = [
		note("note-dollar-1", Coin(x: 512, y: 500, size: 472, symbol: .dollar), dollar1),
		note("note-dollar-10", Coin(x: 596, y: 530, size: 548, symbol: .dollar), dollar10),
		note("note-dollar-20", Coin(x: 590, y: 546, size: 588, symbol: .dollar), dollar20),
		note("note-dollar-100", Coin(x: 320, y: 512, size: 470, symbol: .dollar), dollar100),
		note("note-euro-50", Coin(x: 566, y: 520, size: 420, symbol: .euro), euro50),
		note("note-euro-rivers", Coin(x: 610, y: 620, size: 470, symbol: .euro), euroRivers),
		note("note-pound-20", Coin(x: 640, y: 420, size: 500, symbol: .pound), pound20),
		note("note-franc-10", Coin(x: 680, y: 560, size: 500, symbol: .franc), franc10),
		note("note-franc-50", Coin(x: 560, y: 446, size: 470, symbol: .franc), franc50),
		note("note-yen-1000", Coin(x: 632, y: 470, size: 500, symbol: .yen), yen1000),
		note("note-yen-10000", Coin(x: 600, y: 484, size: 540, symbol: .yen), yen10000),
		note("note-rupee-500", Coin(x: 370, y: 464, size: 556, symbol: .rupee), rupee500),
		note("note-dollar-au-50", Coin(x: 640, y: 440, size: 520, symbol: .dollar), australian50)
	]

	private static func note(_ id: String, _ coin: Coin, _ draw: (Bool) -> Art) -> IconVariant {
		let light = draw(false), dark = draw(true)
		func layer(_ name: String, _ part: (Art) -> String, glass: Bool = false) -> IconLayer? {
			guard !part(light).isEmpty else { return nil }
			return IconLayer(name: name, light: svg(part(light)), dark: svg(part(dark)), glass: glass)
		}
		let layers: [(layer: IconLayer?, shadow: Double)] = [
			(layer("3-numerals", \.numerals), 0),
			(layer("2-front", \.front), 0.35),
			(layer("1-coin", { struck(coin, ink: $0.ink, face: $0.face) }, glass: true), 0.5),
			(layer("0-paper", \.paper), 0)
		]
		return IconVariant(id: id, groups: layers.compactMap { item in
			item.layer.map { IconGroup(layers: [$0], shadow: item.shadow > 0 ? ("neutral", item.shadow) : ("none", 0)) }
		}, coin: (CGPoint(x: coin.x, y: coin.y), coin.size / 2))
	}

	private static func svg(_ body: String) -> String {
		"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1024 1024\">\n\(body)\n</svg>\n"
	}

	// MARK: Coin and currency signs

	private static let dollarSign = svgPath(dollar(fullCoin).normalized())

	enum Symbol {
		case dollar, euro, pound, yen, rupee, franc

		/// On the coin's 64-unit grid. $ is the brand's own and the rest are drawn to match it.
		func drawing(_ ink: String) -> String {
			func stem(_ d: String) -> String { "<path d=\"\(d)\"/>" }
			func bar(_ d: String, _ width: CGFloat = 3.3) -> String { "<path d=\"\(d)\" stroke-width=\"\(width)\"/>" }
			return switch self {
			case .dollar: "<path d=\"\(BankNotes.dollarSign)\" stroke=\"none\" fill=\"\(ink)\"/>"
			case .euro: stem("M42.2 24.2A11.6 11.6 0 1 0 42.2 39.8") + bar("M19.4 29.3H36M19.4 34.7H34.6")
			case .pound: stem("M40.4 26C39.6 22.2 37.4 20.6 34.4 20.6C30.6 20.6 28.4 23.2 28.4 26.8C28.4 31 30.4 33.6 30.4 37.4C30.4 40.4 28.6 42.4 25 43.6H41.4") + bar("M23.4 32.8H37")
			case .yen: stem("M22.6 18.4L32 32.4L41.4 18.4M32 31V46") + bar("M24 33.6H40M24 39H40")
			case .rupee: bar("M23 20.4H41M23 27.2H41", 3.6) + stem("M23 20.4H28.6C33.4 20.4 35.6 23.4 35.6 26.8C35.6 30.8 32.8 33.6 28.4 33.6H24.2L36.6 46.6")
			case .franc: stem("M22.6 45V21.4H34.4M22.6 32.6H32.6M37 45V28.4M37 36C37 31.6 39.6 29.8 43.6 30.6")
			}
		}
	}

	static func struck(_ coin: Coin, ink: String, face: String) -> String {
		"""
		<g transform="translate(\(coin.x - coin.size / 2) \(coin.y - coin.size / 2)) scale(\(Double(coin.size / 64)))" fill="none" stroke="\(ink)">
		<circle cx="32" cy="32" r="31.6" fill="\(face)" stroke="none"/><circle cx="32" cy="32" r="29.5" stroke-width="5"/><circle cx="32" cy="32" r="23.5" stroke-width="2"/>
		<g stroke-width="4.8">\(coin.symbol.drawing(ink))</g></g>
		"""
	}

	static func sign(_ symbol: Symbol, _ x: CGFloat, _ y: CGFloat, height: CGFloat, _ color: String, weight: CGFloat) -> String {
		"<g transform=\"translate(\(x) \(y)) scale(\(Double(height / 28))) translate(-22 -18.4)\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"\(weight)\">\(symbol.drawing(color))</g>"
	}

	// MARK: Numerals

	enum Digits {
		case engraved, fine, plain(weight: CGFloat)

		var gap: CGFloat {
			switch self {
			case .engraved: 6
			case .fine: 10
			case .plain: 14
			}
		}

		func glyph(_ digit: Character) -> (d: String, width: CGFloat) {
			switch (self, digit) {
			case (.engraved, "0"): ("M50 0C80 0 98 30 98 70C98 110 80 140 50 140C20 140 2 110 2 70C2 30 20 0 50 0ZM50 10C36 10 31 36 31 70C31 104 36 130 50 130C64 130 69 104 69 70C69 36 64 10 50 10Z", 100)
			case (.engraved, "1"): ("M32 0L60 0L60 120C60 129 66 132 80 132L80 140L12 140L12 132C26 132 32 129 32 120L32 32C32 24 26 22 10 25L10 16Z", 88)
			case (.engraved, "2"): ("M6 40C6 14 24 0 50 0C78 0 94 16 94 40C94 62 78 76 56 94C44 104 36 110 32 116L72 116C84 116 88 110 90 98L98 98L94 140L4 140L4 130C12 112 28 98 42 84C58 68 66 58 66 40C66 20 60 9 49 9C38 9 31 15 31 22C31 28 38 30 38 40C38 48 31 54 22 54C12 54 6 48 6 40Z", 100)
			case (.fine, "0"): ("M50 0C80 0 96 30 96 70C96 110 80 140 50 140C20 140 4 110 4 70C4 30 20 0 50 0ZM50 6C30 6 22 34 22 70C22 106 30 134 50 134C70 134 78 106 78 70C78 34 70 6 50 6Z", 100)
			case (.fine, "2"): ("M10 38C10 14 26 0 50 0C76 0 90 16 90 38C90 58 76 76 56 94L22 126L76 126C86 126 88 120 91 108L97 108L92 140L4 140L4 134L46 92C64 74 72 58 72 38C72 18 64 7 49 7C34 7 24 14 22 24C30 24 34 28 34 34C34 41 29 46 22 46C14 46 10 42 10 38Z", 100)
			case (.plain, "0"): ("M48 12C70 12 82 34 82 70C82 106 70 128 48 128C26 128 14 106 14 70C14 34 26 12 48 12Z", 96)
			case (.plain, "1"): ("M14 36L46 14V140", 62)
			case (.plain, "2"): ("M14 40C16 22 28 12 46 12C68 12 80 24 80 42C80 60 68 74 14 128H88", 94)
			case (.plain, "5"): ("M80 12H28L22 66C30 58 38 56 48 56C70 56 84 70 84 92C84 116 68 128 46 128C32 128 20 124 10 116", 96)
			default: fatalError("no \(digit) drawn in this style")
			}
		}
	}

	private struct Setting {
		let glyphs: [(d: String, x: CGFloat)]
		let origin: CGPoint
		let scale: (x: CGFloat, y: CGFloat)

		init(_ text: String, _ style: Digits, _ x: CGFloat, _ y: CGFloat, height: CGFloat, squeeze: CGFloat, endsAtX: Bool) {
			var pen: CGFloat = 0
			glyphs = text.map { digit in
				let glyph = style.glyph(digit)
				defer { pen += glyph.width + style.gap }
				return (glyph.d, pen)
			}
			scale = (height / 140 * squeeze, height / 140)
			origin = CGPoint(x: endsAtX ? x - (pen - style.gap) * scale.x : x, y: y)
		}
	}

	/// An outline is a wide copy under the plain one: ictool may not honor `paint-order`.
	static func numeral(_ text: String, _ style: Digits, _ x: CGFloat, _ y: CGFloat, height: CGFloat, _ color: String, edge: String? = nil, squeeze: CGFloat = 1, endsAtX: Bool = false) -> String {
		let set = Setting(text, style, x, y, height: height, squeeze: squeeze, endsAtX: endsAtX)
		let glyphs = set.glyphs.map { "<path transform=\"translate(\($0.x) 0)\" fill-rule=\"evenodd\" d=\"\($0.d)\"/>" }.joined()
		func pass(_ paint: String) -> String {
			"<g transform=\"translate(\(set.origin.x) \(set.origin.y)) scale(\(Double(set.scale.x)) \(Double(set.scale.y)))\" \(paint)>\(glyphs)</g>"
		}
		if case .plain(let weight) = style { return pass("fill=\"none\" stroke=\"\(color)\" stroke-width=\"\(weight)\"") }
		return (edge.map { pass("fill=\"\($0)\" stroke=\"\($0)\" stroke-width=\"22\"") } ?? "") + pass("fill=\"\(color)\"")
	}

	/// A numeral as one outline, for the £20's checks.
	static func numeralPath(_ text: String, _ style: Digits, _ x: CGFloat, _ y: CGFloat, height: CGFloat, endsAtX: Bool) -> CGPath {
		let set = Setting(text, style, x, y, height: height, squeeze: 1, endsAtX: endsAtX)
		let path = CGMutablePath()
		for glyph in set.glyphs {
			var place = CGAffineTransform(translationX: set.origin.x, y: set.origin.y).scaledBy(x: set.scale.x, y: set.scale.y).translatedBy(x: glyph.x, y: 0)
			path.addPath(parsePath(glyph.d).copy(using: &place)!)
		}
		return path.normalized(using: .evenOdd)
	}

	// MARK: Shapes

	static let rounded = "stroke-linecap=\"round\" stroke-linejoin=\"round\""

	static func fill(_ d: String, _ color: String, _ extra: String = "") -> String { "<path d=\"\(d)\" fill=\"\(color)\" \(extra)/>" }
	static func line(_ d: String, _ color: String, _ width: CGFloat, _ extra: String = "") -> String { "<path d=\"\(d)\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"\(width)\" \(extra)/>" }
	static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: String, _ extra: String = "") -> String { box(x, y, w, h, "fill=\"\(color)\" \(extra)") }
	static func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ color: String, _ extra: String = "") -> String {
		"<ellipse cx=\"\(x)\" cy=\"\(y)\" rx=\"\(rx)\" ry=\"\(ry)\" fill=\"\(color)\" \(extra)/>"
	}
	static func each(_ count: Int, _ draw: (CGFloat) -> String) -> String { (0..<count).map { draw(CGFloat($0)) }.joined() }
	static func each<Item>(_ items: [Item], _ draw: (Item) -> String) -> String { items.map(draw).joined() }
	static func turned(_ x: CGFloat, _ y: CGFloat, _ angle: CGFloat, _ art: String) -> String { "<g transform=\"translate(\(x) \(y)) rotate(\(angle))\">\(art)</g>" }
	static func scaled(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ art: String) -> String { "<g transform=\"translate(\(x) \(y)) scale(\(scale))\">\(art)</g>" }
	static func faded(_ opacity: CGFloat, _ art: String) -> String { "<g opacity=\"\(opacity)\">\(art)</g>" }
	static func polygon(_ points: [CGPoint]) -> String { "M" + points.map { "\($0.x) \($0.y)" }.joined(separator: "L") + "Z" }

	/// The whole tile in a gradient that runs from the top leading corner to a point given in tiles.
	static func ground(_ stops: [(CGFloat, String)], to end: (x: CGFloat, y: CGFloat), id: String = "ground") -> String {
		"<defs>\(blend(stops, to: end, id: id))</defs>" + full("fill=\"url(#\(id))\"")
	}
	static func blend(_ stops: [(CGFloat, String)], to end: (x: CGFloat, y: CGFloat), id: String) -> String {
		linearGradient(id, stops.map { stop($0.0, $0.1) }, from: .zero, to: CGPoint(x: end.x * 1024, y: end.y * 1024))
	}

	static func rosette(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, swing: CGFloat, petals: Int, turns: Int, _ color: String, _ width: CGFloat) -> String {
		each(turns) { turn in
			let points = (0..<petals * 16).map { step -> CGPoint in
				let angle = CGFloat(step) / CGFloat(petals * 16) * 2 * .pi
				let reach = radius + swing * cos(CGFloat(petals) * angle + turn / CGFloat(turns) * 2 * .pi)
				return CGPoint(x: x + reach * cos(angle), y: y + reach * sin(angle))
			}
			return line(polygon(points), color, width)
		}
	}

	static func lace(_ length: CGFloat, swing: CGFloat, period: CGFloat, strands: Int, _ color: String, _ width: CGFloat) -> String {
		each(strands) { strand in
			let points = (0...Int(length / 8)).map { step -> String in
				let x = CGFloat(step) * 8
				let y = swing * sin((x / period + strand / CGFloat(strands)) * 2 * .pi)
				return "\(x) \(y)"
			}
			return line("M" + points.joined(separator: "L"), color, width)
		}
	}

	static let leaf = "M0 0C16 -22 20 -52 0 -84C-20 -52 -16 -22 0 0Z"
	static let star = "M0 -30L7 -10L28.5 -9.3L11.4 3.7L17.6 24.3L0 12L-17.6 24.3L-11.4 3.7L-28.5 -9.3L-7 -10Z"
	static let petal = "M0 0C-34 -20 -36 -66 -12 -84L0 -70L12 -84C36 -66 34 -20 0 0Z"

	// MARK: Under the lamp

	/// A glow without a filter: three wide faint copies under the solid one.
	static func glow(_ width: CGFloat, _ draw: (CGFloat) -> String) -> String {
		faded(0.1, draw(width * 4.6)) + faded(0.16, draw(width * 3)) + faded(0.3, draw(width * 1.9)) + draw(width)
	}
	static func glowLine(_ d: String, _ color: String, _ width: CGFloat, _ extra: String = rounded) -> String { glow(width) { line(d, color, $0, extra) } }

	static func halo(_ d: String, _ color: String, reach: CGFloat) -> String {
		func spread(_ share: CGFloat, _ opacity: CGFloat) -> String { fill(d, color, "stroke=\"\(color)\" stroke-width=\"\(reach * share)\" stroke-linejoin=\"round\" opacity=\"\(opacity)\"") }
		return spread(1, 0.12) + spread(0.6, 0.18) + spread(0.3, 0.3) + fill(d, color)
	}

	static func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> String { "M\(x - r) \(y)A\(r) \(r) 0 1 0 \(x + r) \(y)A\(r) \(r) 0 1 0 \(x - r) \(y)Z" }

	static func thread(_ x: CGFloat, _ color: String) -> String {
		glowLine("M\(x) -20V1044", color, 22, "") + each(8) { rect(x - 11, 40 + $0 * 132, 22, 18, "#1a1338") }
	}

	/// The violet light from the top of the tile.
	static func lamp(_ x: CGFloat = 0.5) -> String {
		"<defs>" + radialGradient("lamp", [stop(0, "#7a5cff", 0.5), stop(0.55, "#4a2fc4", 0.16), stop(1, "#1a0f4a", 0)], center: CGPoint(x: x * 1024, y: -102.4), radius: 1177.6) + "</defs>" + full("fill=\"url(#lamp)\"")
	}

	private static let strands: [(x: CGFloat, y: CGFloat, turn: CGFloat)] = [
		(118, 330, 20), (250, 905, -50), (470, 70, 70), (742, 960, 10), (905, 250, -30), (955, 640, 60),
		(70, 640, -15), (360, 180, 35), (800, 110, -70), (600, 880, 40), (180, 800, 80), (880, 820, -20)
	]

	/// Loose fibers in the paper, one color each.
	static func fibres(_ colors: [String], skipping skipped: Set<Int>) -> String {
		strands.indices.filter { !skipped.contains($0) }.map { i in
			turned(strands[i].x, strands[i].y, strands[i].turn, glowLine("M-34 6Q-14 -16 4 0T36 -4", colors[i % colors.count], 9))
		}.joined()
	}

	/// The euro's fibers change color along their length.
	static func banded(_ colors: [String], skipping skipped: Set<Int>) -> String {
		let parts = ["M-42 6Q-30 -8 -15 -6", "M-13 -6Q0 -4 13 4", "M15 5Q30 12 42 -2"]
		return strands.indices.filter { !skipped.contains($0) }.map { i in
			turned(strands[i].x, strands[i].y, strands[i].turn, zip(parts, colors).map { glowLine($0, $1, 9) }.joined())
		}.joined()
	}

	static func globe(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: String) -> String {
		let meridian = r * 0.52, reach = r * 0.84, lift = r * 0.54
		var d = dot(x, y, r) + "M\(x - r) \(y)H\(x + r)M\(x) \(y - r)V\(y + r)"
		d += "M\(x) \(y - r)A\(meridian) \(r) 0 0 0 \(x) \(y + r)A\(meridian) \(r) 0 0 0 \(x) \(y - r)"
		d += "M\(x - reach) \(y - lift)H\(x + reach)M\(x - reach) \(y + lift)H\(x + reach)"
		return glowLine(d, color, 11)
	}

	// MARK: Dollars

	/// Gray-green paper in an engraved frame. It is the one note here with no UV feature, so the lamp only lights its engraving.
	static func dollar1(dark: Bool) -> Art {
		let c = dark
			? (paper: "#2a4668", shade: "#1f3654", ink: "#0a1020", engraving: "#86a6ff", light: "#dbe6ff")
			: (paper: "#dfe2d2", shade: "#c3c9b5", ink: "#26302a", engraving: "#8d9a88", light: "#eef0e2")
		var art = dark ? Art(ink: "#86f5bd", face: "#0f1b2e") : Art(ink: "#1f6b4a", face: "#e9ecdd")
		art.paper = rect(0, 0, 1024, 1024, c.paper) + rosette(512, 512, radius: 430, swing: 70, petals: 24, turns: 4, c.shade, 6)
		if dark { art.paper += lamp() }
		for near in [CGFloat(0), 930] {
			let band = lace(1024, swing: 28, period: 128, strands: 4, c.engraving, 5)
			art.paper += rect(0, near, 1024, 94, c.ink) + turned(0, near == 0 ? 46 : 978, 0, band)
			art.paper += rect(near, 0, 94, 1024, c.ink) + turned(near == 0 ? 46 : 978, 0, 90, band)
		}
		for x in [CGFloat(166), 858] {
			for y in [CGFloat(166), 858] {
				art.paper += each(10) { turned(x, y, $0 * 36, oval(0, -80, 30, 34, c.ink)) }
				art.paper += oval(x, y, 92, 92, c.ink) + oval(x, y, 80, 80, "none", "stroke=\"\(c.engraving)\" stroke-width=\"5\"")
				art.numerals += numeral("1", .engraved, x - 32, y - 56, height: 112, c.light)
			}
		}
		for side in [CGFloat(-1), 1] {
			art.paper += each(6) { i in
				let angle = (28 + i * 12) * .pi / 180
				let second = turned(0, 0, side * 62, fill(leaf, c.engraving, "transform=\"scale(0.8)\""))
				return turned(512 + side * 326 * sin(angle), 500 + 384 * cos(angle), side * (62 - i * 13), fill(leaf, c.ink) + second)
			}
		}
		art.paper += oval(512, 500, 300, 356, c.paper) + oval(512, 500, 284, 340, c.ink) + oval(512, 500, 264, 320, "none", "stroke=\"\(c.engraving)\" stroke-width=\"6\"")
		return art
	}

	private static func engravedBar(_ y: CGFloat, _ height: CGFloat, swing: CGFloat, _ ink: String, _ engraving: String) -> String {
		rect(0, y, 1024, height, ink) + turned(0, y + height / 2, 0, lace(1024, swing: swing, period: 150, strands: 5, engraving, 5))
	}

	/// Peach rays around a red torch. The thread glows orange.
	static func dollar10(dark: Bool) -> Art {
		let c = dark
			? (edge: "#2b2450", center: "#3a2352", ray: "#4a2a5e", ink: "#0f0c26", engraving: "#5f58a8", torch: "#7a3a6a", torchLight: "#a35a8a", flame: "#c4508a", flameLight: "#ff9f5c", copper: "#ffb06b", light: "#cfd0ff")
			: (edge: "#ead9a2", center: "#f6c9a2", ray: "#f0b184", ink: "#2d3a2f", engraving: "#8a9a70", torch: "#b8452f", torchLight: "#e08a5e", flame: "#e2622f", flameLight: "#f7b23e", copper: "#a85f2b", light: "#f4efd6")
		var art = dark ? Art(ink: "#ffe0c2", face: "#1c1433") : Art(ink: "#2d3a2f", face: "#fbeccb")
		art.paper = ground([(0, c.center), (0.6, c.edge), (1, c.center)], to: (1, 0.5))
		art.paper += each(18) { turned(214, 300, $0 * 20, fill("M0 0L-90 -1100H90Z", c.ray)) }
		art.paper += engravedBar(0, 112, swing: 32, c.ink, c.engraving) + engravedBar(912, 112, swing: 32, c.ink, c.engraving)
		if dark { art.paper += lamp(0.2) }
		art.paper += fill("M170 560H258L240 1030H188Z", c.torch)
		art.paper += each([CGFloat(196), 214, 232]) { line("M\($0) 580L\(214 + ($0 - 214) * 0.7) 1024", c.torchLight, 6) }
		art.paper += fill("M112 436H316C312 500 280 548 250 566H178C148 548 116 500 112 436Z", c.torch)
		art.paper += rect(96, 416, 236, 34, c.torchLight, "rx=\"10\"") + rect(160, 560, 108, 26, c.torchLight, "rx=\"10\"") + rect(172, 640, 84, 20, c.torchLight, "rx=\"8\"")
		art.paper += fill("M214 128C250 196 330 226 312 330C304 384 262 414 214 414C166 414 124 384 118 330C112 276 150 262 158 208C180 222 190 240 192 262C214 226 222 180 214 128Z", c.flame)
		art.paper += fill("M222 232C240 282 278 300 266 352C260 384 238 402 212 402C182 402 164 380 164 348C164 316 184 308 190 282C202 290 208 300 210 314C222 290 226 262 222 232Z", c.flameLight)
		if dark { art.paper += thread(930, "#ff8a1f") }
		art.paper += oval(596, 530, 296, 296, c.center)
		art.numerals = numeral("10", .engraved, 886, 40, height: 156, c.light, edge: c.ink, endsAtX: true)
			+ numeral("10", .engraved, 886, 814, height: 150, c.copper, edge: art.face, endsAtX: true)
		return art
	}

	/// Green edges around a peach center, with one blue wing. The thread glows green.
	static func dollar20(dark: Bool) -> Art {
		let c = dark
			? (edge: "#14404a", center: "#33304f", ink: "#0b1424", engraving: "#4a7a9c", eagle: "#4a7be0", covert: "#2f4fa0", copper: "#ffa66b", light: "#c8ecff")
			: (edge: "#b4c9a4", center: "#f2d5ad", ink: "#2d3a2f", engraving: "#7f9379", eagle: "#6f93bd", covert: "#9db8d3", copper: "#a85f2b", light: "#eef0dd")
		var art = dark ? Art(ink: "#d4f0e6", face: "#161a30") : Art(ink: "#2d3a2f", face: "#f6e6cb")
		func feathers(_ length: CGFloat, _ width: CGFloat, _ color: String) -> String {
			each(9) { i in
				let share = 1 - i / 8, reach = length * (0.62 + 0.38 * share), bulge = width * 1.25
				let d = "M\(-width) 0C\(-bulge) \(reach * 0.5) \(-width) \(reach * 0.85) 0 \(reach)C\(width) \(reach * 0.85) \(bulge) \(reach * 0.5) \(width) 0Z"
				return turned(400 - 330 * share, 420 - 210 * sin(share * .pi * 0.62), 8 + 34 * share, fill(d, color, "stroke=\"\(c.center)\" stroke-width=\"6\""))
			}
		}
		art.paper = ground([(0, c.edge), (0.34, c.center), (0.72, c.center), (1, c.edge)], to: (1, 0))
		art.paper += each(12) { turned(0, 190 + $0 * 58, 0, lace(1024, swing: 16, period: 340, strands: 2, c.engraving, 2.5)) }
		art.paper += feathers(560, 32, c.eagle) + feathers(300, 30, c.covert) + feathers(140, 28, c.eagle)
		art.paper += engravedBar(0, 150, swing: 42, c.ink, c.engraving) + engravedBar(874, 150, swing: 42, c.ink, c.engraving)
		art.paper += rect(0, 158, 1024, 8, c.ink) + rect(0, 858, 1024, 8, c.ink)
		if dark { art.paper += lamp(0.2) + thread(72, "#4dff88") }
		art.paper += oval(590, 546, 316, 316, c.center)
		art.numerals = numeral("20", .engraved, 94, 50, height: 184, c.light, edge: c.ink)
			+ numeral("20", .engraved, 950, 786, height: 170, c.copper, edge: art.face, endsAtX: true)
		return art
	}

	/// A woven blue ribbon and a quill in a copper inkwell. The thread glows pink and the ribbon stays dull.
	static func dollar100(dark: Bool) -> Art {
		let c = dark
			? (paper: "#1d3050", shade: "#34508a", ribbon: "#2447c4", weave: "#7fa0ff", quill: "#a06a78", well: "#7d4860", gold: "#ffcf6a", blank: "#2b3658")
			: (paper: "#ccd7dd", shade: "#adbcc6", ribbon: "#2f62b5", weave: "#8fb4ea", quill: "#b8793f", well: "#a4552a", gold: "#8a5c0e", blank: "#f1ead2")
		var art = dark ? Art(ink: "#cfe2ff", face: "#101c36") : Art(ink: "#33424d", face: "#e6edf0")
		art.paper = rect(0, 0, 1024, 1024, c.paper) + rosette(320, 512, radius: 350, swing: 100, petals: 18, turns: 5, c.shade, 5)
		art.paper += oval(860, 400, 170, 300, c.blank) + rect(566, 0, 108, 1024, c.ribbon)
		art.paper += each(15) { i in
			let y = i * 74
			return fill("M580 \(y - 10)L620 \(y + 20)L660 \(y - 10)V\(y + 18)L620 \(y + 48)L580 \(y + 18)Z", c.weave)
		}
		let barbs: [(left: CGFloat, right: CGFloat)] = [(66, 56), (78, 68), (86, 78), (88, 82), (86, 84), (82, 84), (72, 80), (56, 72), (40, 62)]
		let vane = fill("M0 40C-70 -40 -112 -190 -96 -330C-84 -430 -40 -540 34 -640C84 -520 104 -400 92 -290C80 -170 48 -50 0 40Z", c.quill)
		let cuts = each(9) { i in
			let y = -40 - i * 50, barb = barbs[Int(i)]
			return line("M0 \(y)q-46 -30 \(-barb.left) -76M0 \(y)q46 -36 \(barb.right) -84", c.blank, 7)
		}
		art.paper += turned(790, 676, 16, vane + cuts + line("M0 90V-560", c.well, 12))
		art.paper += fill("M738 726H852V758C894 772 912 800 912 836V850H678V836C678 800 696 772 738 758Z", c.well) + rect(722, 704, 146, 30, c.well, "rx=\"10\"")
		if dark { art.paper += lamp(0.2) + thread(56, "#ff5fb0") }
		art.numerals = numeral("100", .engraved, 930, 868, height: 96, c.gold, endsAtX: true) + numeral("100", .engraved, 88, 64, height: 128, art.ink)
		return art
	}

	// MARK: Euros

	/// An arch over a river town, with the coin as its sun. Stars glow yellow, a quarter of the arch green, and the fibers in three colors.
	static func euro50(dark: Bool) -> Art {
		let c = dark
			? (wall: "#6a2c3c", wallDeep: "#3a1838", tile: "#7d3a42", stone: "#8a5068", stoneDeep: "#6a3a58", star: "#ffe63d", sky: "#2a1c50", dusk: "#8a3a52", far: "#5a2850", near: "#351a3c", city: "#1a0c26", tree: "#0e0a20", river: "#5a4a9c", numeral: "#ffb07a")
			: (wall: "#ee9540", wallDeep: "#d8702c", tile: "#f2a859", stone: "#fbe3bd", stoneDeep: "#f0b878", star: "#c8541f", sky: "#fff0d2", dusk: "#fbc070", far: "#eba25a", near: "#b9531f", city: "#9c3f16", tree: "#5f3417", river: "#fff3da", numeral: "#a8321a")
		var art = dark ? Art(ink: "#ffb35c", face: "#1d1236") : Art(ink: "#963a12", face: "#fff4df")
		let x: CGFloat = 566, y: CGFloat = 560, left = x - 292, right = x + 292
		func at(_ angle: CGFloat, _ radius: CGFloat) -> String { "\(x + radius * cos(angle)) \(y + radius * sin(angle))" }
		func cypress(_ x: CGFloat, _ base: CGFloat, _ height: CGFloat) -> String {
			let top = base - height, low = base - height * 0.2, high = base - height * 0.7
			return fill("M\(x) \(base)C\(x - height * 0.17) \(low) \(x - height * 0.12) \(high) \(x) \(top)C\(x + height * 0.12) \(high) \(x + height * 0.17) \(low) \(x) \(base)Z", c.tree)
		}
		art.paper = ground([(0, c.wall), (1, c.wallDeep)], to: (0.6, 1))
		art.paper += each(6) { row in
			each(6) { i in
				let shift: CGFloat = Int(row) % 2 == 0 ? 0 : 105
				return turned(i * 210 + shift - 10, row * 200 + 20, 45, rect(-46, -46, 92, 92, c.tile) + rect(-20, -20, 40, 40, c.wallDeep))
			}
		}
		if dark { art.paper += lamp() }
		art.paper += "<defs>" + linearGradient("sky", [stop(0, c.sky), stop(1, c.dusk)], from: CGPoint(x: 0, y: y - 292), to: CGPoint(x: 0, y: 1040)) + "</defs>"
		art.paper += fill("M\(left) 1040V\(y)A292 292 0 0 1 \(right) \(y)V1040Z", "url(#sky)")
		art.paper += fill("M\(left) 850C360 780 440 770 520 806C620 850 720 770 \(right) 800V1040H\(left)Z", c.far)
		let church = rect(590, 800, 210, 80, c.city) + fill("M612 802C612 746 640 716 676 706V684H692V706C728 716 756 746 756 802Z", c.city)
			+ rect(782, 716, 40, 160, c.city) + fill("M776 720L802 676L828 720Z", c.city) + rect(556, 830, 44, 50, c.city)
		art.paper += "<g transform=\"translate(52 74) scale(0.98 0.94)\">\(church)</g>"
		art.paper += fill("M\(left) 884C380 850 470 866 560 880C660 896 760 850 \(right) 858V1040H\(left)Z", c.near)
		art.paper += fill("M610 868C560 892 520 900 540 930C566 966 470 970 410 1040H640C640 990 680 960 640 930C616 912 620 890 654 870Z", c.river)
		art.paper += cypress(326, 924, 190) + cypress(384, 940, 140)
		let step = CGFloat.pi / 9
		art.paper += each(9) { i in
			let from = .pi + i * step, to = from + step - 0.018
			return fill("M\(at(from, 292))L\(at(from, 398))A398 398 0 0 1 \(at(to, 398))L\(at(to, 292))A292 292 0 0 0 \(at(from, 292))Z", Int(i) % 2 == 0 ? c.stone : c.stoneDeep)
		}
		art.paper += each([x - 398, right]) { edge in
			rect(edge, y + 44, 106, 480, c.stone) + rect(edge, y + 44, 106, 22, c.stoneDeep) + rect(edge - 14, y + 6, 134, 38, c.stone, "rx=\"6\"")
				+ rect(edge + 32, y + 90, 10, 400, c.stoneDeep) + rect(edge + 68, y + 90, 10, 400, c.stoneDeep)
		}
		art.paper += each(5) { i in
			let angle = .pi + (i * 2 + 0.5) * step
			return scaled(x + 345 * cos(angle), y + 345 * sin(angle), 1.2, dark ? halo(star, c.star, reach: 34) : fill(star, c.star))
		}
		if dark {
			art.paper += glowLine("M\(at(-1.5, 292))A292 292 0 0 1 \(right) \(y + 10)", "#5dff8f", 13)
			art.paper += banded(["#ff5f6e", "#ffe14d", "#5cb8ff"], skipping: [1, 2, 3, 7, 9])
		}
		art.numerals = numeral("50", .plain(weight: 32), 100, 72, height: 150, c.numeral)
		return art
	}

	/// The next series' public theme, rivers and birds, drawn our own way: a kingfisher diving at the ring its splash makes.
	/// Nothing is published about its UV, so what glows here is made up.
	static func euroRivers(dark: Bool) -> Art {
		let c = dark
			? (land: "#6e1c40", landDeep: "#3e1234", hill: "#85284c", river: "#2b2c6e", bank: "#5a4494", ripple: "#ffe63d", back: "#2470c0", wing: "#1b4a94", spark: "#4dffe0", belly: "#ff8f3d", bill: "#c9c2ff", white: "#e6e2ff", numeral: "#ffc2b0")
			: (land: "#e2574a", landDeep: "#c23a3c", hill: "#ee7d68", river: "#fde3d6", bank: "#f7b8a4", ripple: "#d8584e", back: "#12808f", wing: "#0c5f74", spark: "#6fd3d0", belly: "#f08a2c", bill: "#2b2230", white: "#fff6ec", numeral: "#fff1e6")
		var art = dark ? Art(ink: "#ffb0a4", face: "#1c1238") : Art(ink: "#8f2430", face: "#fff3ea")
		func ripple(_ r: CGFloat, _ from: CGFloat, _ to: CGFloat) -> String {
			let d = "M\(610 + r * cos(from)) \(620 + r * sin(from))A\(r) \(r) 0 0 1 \(610 + r * cos(to)) \(620 + r * sin(to))"
			return dark ? glowLine(d, c.ripple, 9.1) : line(d, c.ripple, 13, rounded)
		}
		art.paper = ground([(0, c.land), (1, c.landDeep)], to: (0.4, 1))
		art.paper += each(7) { i in
			let y = i * 150
			return line("M-20 \(y + 120)C200 \(y + 40) 420 \(y + 190) 640 \(y + 100)S900 \(y + 60) 1044 \(y + 130)", c.hill, 15)
		}
		if dark { art.paper += lamp(0.3) }
		for (color, spread) in [(c.bank, CGFloat(44)), (c.river, 0)] {
			art.paper += line("M1080 380C960 380 880 430 820 500C760 570 700 600 620 620C420 700 250 700 170 800C120 870 90 950 40 1060", color, 150 + spread)
			art.paper += oval(610, 620, 330 + spread / 2, 330 + spread / 2, color)
		}
		art.paper += ripple(304, -1, 0.9) + ripple(304, 1.7, 3.3) + ripple(266, 0.2, 2.6) + ripple(266, 3.5, 5.6)
		if dark { art.paper += fibres(["#ffe14d", "#ff6a8a", "#5cb8ff"], skipping: [0, 2, 6, 7, 8, 9, 10]) }

		var bird = fill("M20 -46C40 -120 34 -190 -20 -262C-34 -236 -48 -222 -62 -214C-70 -190 -82 -176 -98 -168C-98 -120 -84 -70 -46 -30Z", c.wing)
		bird += fill("M-146 -20L-238 -44L-222 -6L-236 26L-138 16Z", c.wing)
		bird += fill("M128 6C112 62 44 90 -36 76C-98 64 -140 34 -164 2L-60 -26L110 -26Z", c.belly)
		bird += fill("M136 -4C132 -58 96 -86 50 -82C-6 -78 -70 -52 -172 -14C-110 4 -60 12 -10 10C30 8 60 0 84 -2C106 -4 124 -2 136 -4Z", c.back)
		bird += fill("M16 -30C-60 -96 -140 -124 -246 -116C-232 -96 -214 -84 -196 -80C-190 -58 -170 -44 -150 -42C-120 -14 -60 6 0 6Z", c.wing)
		bird += fill("M8 -26C-50 -70 -104 -92 -170 -92C-150 -58 -110 -40 -84 -30C-50 -14 -24 -6 0 -4Z", c.back)
		let stripe = "M54 -50C14 -58 -30 -48 -78 -40"
		bird += dark ? glowLine(stripe, c.spark, 14) : line(stripe, c.spark, 20, rounded)
		bird += fill("M118 -14C104 14 76 22 48 12C58 -10 86 -24 118 -14Z", c.belly) + fill("M50 8C30 6 14 14 6 30C28 40 50 34 62 16Z", c.white)
		bird += fill("M128 8C112 36 84 44 64 38C78 20 104 8 128 8Z", c.white) + fill("M122 -32L292 6L124 14C132 0 132 -18 122 -32Z", c.bill)
		bird += oval(98, -28, 12, 12, c.bill) + oval(102, -32, 4, 4, c.white)
		bird += each([CGPoint(x: 70, y: -66), CGPoint(x: 46, y: -70), CGPoint(x: 84, y: -52), CGPoint(x: 60, y: -52), CGPoint(x: 36, y: -58)]) { oval($0.x, $0.y, 6, 6, c.spark) }
		art.front = "<g transform=\"translate(236 268) rotate(43) scale(0.96)\">\(bird)</g>"
		art.numerals = numeral("10", .plain(weight: 26), 940, 66, height: 164, c.numeral, endsAtX: true)
		return art
	}

	// MARK: Pound

	/// A tall ship at dusk with the coin as the sun going down. A second 20, checked in red and yellow-green, shows only under the lamp.
	static func pound20(dark: Bool) -> Art {
		let c = dark
			? (top: "#1c1040", middle: "#2f1c5c", low: "#4a2464", sun: "#4a2f6e", cloud: "#3d2870", cloudWarm: "#5a2f6c", sea: "#241650", seaDeep: "#150b34", shine: "#6a4aa8", hull: "#0d0724", sail: "#a48fe0", sailShade: "#6f58b4", numeral: "#cdb8ff")
			: (top: "#6d3f9e", middle: "#b48ad0", low: "#f4b9a6", sun: "#ffdf9a", cloud: "#d3b0e2", cloudWarm: "#f7cdb4", sea: "#7c4fa6", seaDeep: "#4a2776", shine: "#ffd98c", hull: "#321756", sail: "#fbf1f4", sailShade: "#dcc3e4", numeral: "#fff3f6")
		var art = dark ? Art(ink: "#dcc2ff", face: "#1c1038") : Art(ink: "#4b2272", face: "#fffaf3")
		func streak(_ x: CGFloat, _ y: CGFloat, _ length: CGFloat, _ height: CGFloat, _ color: String) -> String {
			let near = x + length * 0.2, far = x + length * 0.7, under = y + height * 0.5
			return fill("M\(x) \(y)C\(near) \(y - height) \(far) \(y - height) \(x + length) \(y)C\(far) \(under) \(x + length * 0.3) \(under) \(x) \(y)Z", color)
		}
		func sail(_ x: CGFloat, _ y: CGFloat, _ top: CGFloat, _ bottom: CGFloat, _ height: CGFloat) -> String {
			let foot = y + height
			let leech = "H\(x + top)C\(x + top + 18) \(y + height * 0.4) \(x + bottom + 16) \(y + height * 0.8) \(x + bottom) \(foot)"
			let luff = "C\(x - bottom + 14) \(y + height * 0.7) \(x - top + 14) \(y + height * 0.3) \(x - top) \(y)Z"
			return fill("M\(x - top) \(y)\(leech)Q\(x) \(foot - 16) \(x - bottom) \(foot)\(luff)", c.sail)
				+ fill("M\(x + top * 0.3) \(y)\(leech)Q\(x + bottom * 0.7) \(foot - 10) \(x + bottom * 0.3) \(foot - 10)Z", c.sailShade)
		}
		art.paper = ground([(0, c.top), (0.45, c.middle), (0.72, c.low)], to: (0, 1))
		art.paper += oval(640, 420, 420, 420, c.cloud, "opacity=\"0.5\"") + oval(640, 420, 330, 330, c.sun, "opacity=\"0.75\"")
		art.paper += streak(480, 120, 620, 46, c.cloud) + streak(-60, 330, 520, 40, c.cloud) + streak(700, 220, 420, 34, c.cloudWarm)
		art.paper += streak(-120, 480, 480, 40, c.cloudWarm) + streak(720, 610, 420, 40, c.cloudWarm)
		if dark { art.paper += lamp(0.6) }

		art.front = rect(0, 716, 1024, 320, c.sea) + each(4) { i in
			let y = i * 62
			return fill("M-10 \(y + 800)C160 \(y + 770) 320 \(y + 830) 512 \(y + 800)S860 \(y + 770) 1034 \(y + 800)V1040H-10Z", c.seaDeep, "opacity=\"0.38\"")
		}
		let glints: [(x: CGFloat, y: CGFloat, half: CGFloat)] = [(640, 748, 210), (610, 790, 150), (668, 830, 176), (630, 874, 110), (652, 916, 130), (636, 958, 70)]
		art.front += each(glints) { line("M\($0.x - $0.half) \($0.y)H\($0.x + $0.half)", c.shine, 15, rounded) }
		art.front += line("M130 262V740M252 196V740M366 268V740M400 690L520 604", c.hull, 11)
		art.front += fill("M378 330L500 612L392 664Z", c.sail) + fill("M378 330L500 612L450 636Z", c.sailShade)
		art.front += sail(130, 300, 40, 54, 104) + sail(130, 418, 58, 72, 124) + sail(130, 556, 74, 78, 92)
		art.front += sail(252, 236, 44, 60, 116) + sail(252, 366, 64, 78, 136) + sail(252, 516, 80, 86, 116)
		art.front += sail(366, 306, 38, 50, 98) + sail(366, 418, 54, 64, 112) + sail(366, 544, 66, 70, 92)
		art.front += fill("M34 664C70 676 110 684 150 684H400C424 684 440 678 456 668C450 722 424 762 384 782H110C66 766 40 722 34 664Z", c.hull)
		art.front += line("M64 714C160 736 330 738 430 714", c.shine, 9)
		if dark {
			let red = "#ff3f6e", twenty = numeralPath("20", .engraved, 940, 756, height: 214, endsAtX: true)
			let checks = CGMutablePath()
			for row in 0..<6 {
				for i in 0..<9 {
					let x = CGFloat(590 + i * 48), y = CGFloat(742 + row * 56)
					checks.addLines(between: [CGPoint(x: x, y: y), CGPoint(x: x + 24, y: y + 28), CGPoint(x: x, y: y + 56), CGPoint(x: x - 24, y: y + 28)])
					checks.closeSubpath()
				}
			}
			let outline = svgPath(twenty)
			art.front += faded(0.3, fill(outline, red, "stroke=\"\(red)\" stroke-width=\"52\" stroke-linejoin=\"round\"")) + fill(outline, red)
			art.front += fill(svgPath(twenty.intersection(checks)), "#d6ff4a")
		}
		art.numerals = sign(.pound, 74, 70, height: 96, c.numeral, weight: 3.4) + numeral("20", .fine, 154, 58, height: 120, c.numeral)
		return art
	}

	// MARK: Swiss francs

	private static let flecks = ["#ff6a5c", "#5cc8ff", "#ffe14d", "#4dff9a"]

	/// Time: watch wheels and a hand with a baton. A green globe and colored flecks glow.
	static func franc10(dark: Bool) -> Art {
		let c = dark
			? (yellow: "#7a4a2a", orange: "#8a3f3a", pale: "#4a2f4f", mint: "#24386a", blue: "#1c46a0", blueLight: "#3f7fe0", white: "#2a2040", clock: "#a8743f", numeral: "#ffb45c", scan: "#4a8fe0", skin: "#c07a66", cross: "#e6dcff")
			: (yellow: "#fbc733", orange: "#ee8a27", pale: "#fbe7a0", mint: "#bfe3dc", blue: "#1c7f9c", blueLight: "#58b3c4", white: "#f7f5ef", clock: "#e79f23", numeral: "#b84d10", scan: "#2c93a3", skin: "#d9822f", cross: "#f7f5ef")
		var art = dark ? Art(ink: "#ffd98a", face: "#261832") : Art(ink: "#6b3a12", face: "#f6d58a")
		func wheel(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, teeth: Int) -> String {
			let rims = oval(x, y, r, r, "none", "stroke-width=\"\(r * 0.13)\"") + oval(x, y, r * 0.2, r * 0.2, "none", "stroke-width=\"\(r * 0.1)\"")
			let cogs = each(teeth) { turned(x, y, $0 * 360 / CGFloat(teeth), "<path d=\"M0 \(-r * 1.04)V\(-r * 1.2)\" stroke-width=\"\(r * 3.1 / CGFloat(teeth))\"/>") }
			let spokes = each(5) { turned(x, y, $0 * 72 + 12, "<path d=\"M0 \(-r * 0.22)V\(-r * 0.95)\" stroke-width=\"\(r * 0.09)\"/>") }
			return "<g fill=\"none\" stroke=\"\(c.clock)\">\(rims)\(cogs)\(spokes)</g>"
		}
		func finger(_ d: String, _ width: CGFloat) -> String { line(d, c.pale, width + 14, rounded) + line(d, c.skin, width, rounded) }
		art.paper = ground([(0, c.yellow), (0.45, c.pale), (0.62, c.mint), (0.8, c.pale)], to: (0, 1))
		art.paper += wheel(520, 60, 128, teeth: 18) + wheel(850, 170, 176, teeth: 24) + wheel(985, 470, 118, teeth: 16)
		art.paper += rect(64, 0, 270, 420, c.orange, "opacity=\"0.75\"") + rect(64, 420, 270, 420, c.blue)
		art.paper += each(9) { line("M64 \(450 + $0 * 44)q68 -34 135 0t135 0", c.blueLight, 7) }
		art.paper += rect(0, 690, 1024, 104, c.orange) + rect(64, 690, 270, 104, c.blueLight)
		art.paper += fill("M174 86H234V146H294V206H234V266H174V206H114V146H174Z", c.cross)
		art.paper += each(6) { line("M-4 \(120 + $0 * 30)h40M988 \(120 + $0 * 30)h40", art.ink, 8) }
		if dark { art.paper += lamp(0.6) + globe(850, 170, 128, "#4dff9a") + fibres(flecks, skipping: [3, 4, 7, 8, 11]) }
		art.paper += line("M396 396L930 96", art.ink, 16, rounded) + line("M-120 860L260 420", c.skin, 190)
		art.paper += finger("M300 300C390 230 470 200 600 180", 66) + finger("M330 350C430 270 520 250 640 236", 64) + finger("M340 400C430 330 500 320 590 304", 60)
		art.paper += line("M230 430L350 350", c.skin, 170, rounded) + finger("M300 470C370 470 420 440 470 392", 62)
		art.paper += oval(680, 560, 284, 284, c.scan)
		art.paper += each(13) { i in
			let rise = i * 44 - 264, half = (284 * 284 - rise * rise).squareRoot()
			return line("M\(680 - half) \(560 + rise)H\(680 + half)", art.face, 14)
		}
		art.paper += rect(0, 794, 1024, 240, c.white)
		art.numerals = numeral("10", .plain(weight: 26), 150, 818, height: 176, c.numeral)
		return art
	}

	/// Wind: a dandelion clock around the coin. The seeds that have come loose are the flecks that glow.
	static func franc50(dark: Bool) -> Art {
		let c = dark
			? (top: "#17504f", low: "#262a5e", column: "#12405a", columnLight: "#2f8088", alp: "#3a5a94", alpDeep: "#1c3462", snow: "#8a94d6", stem: "#3f6a8a", seed: "#e0ffe8", white: "#231f4a", cross: "#d8d8ff", numeral: "#8affb4")
			: (top: "#5fae6b", low: "#d9edb8", column: "#2f7d55", columnLight: "#8fce9a", alp: "#8fc4a4", alpDeep: "#3f8a66", snow: "#f6faf0", stem: "#2c6b3f", seed: "#fbfdf4", white: "#f7f6ef", cross: "#fbfaf4", numeral: "#1f6b45")
		var art = dark ? Art(ink: "#b4ffd0", face: "#141a38") : Art(ink: "#1d5a3c", face: "#f3f8e2")
		let green = "#4dff9a"
		art.paper = ground([(0, c.top), (1, c.low)], to: (0.3, 1)) + rect(64, 0, 190, 1040, c.column)
		art.paper += each(7) { line("M64 \(360 + $0 * 62)q48 -36 95 0t95 0", c.columnLight, 7) }
		art.paper += each(6) { i in
			let y = i * 46
			return line("M300 \(y + 70)C520 \(y + 20) 720 \(y + 130) 1040 \(y + 40)", c.columnLight, 5, "opacity=\"0.6\"")
		}
		art.paper += fill("M254 830L420 640L520 730L700 560L860 720L930 660L1040 770V830Z", c.alp) + fill("M700 560L770 630L730 650L700 626L664 656L640 616Z", c.snow)
		art.paper += fill("M254 830L380 730L520 790L680 700L860 800L1040 730V830Z", c.alpDeep)
		if dark { art.paper += lamp(0.6) }
		art.paper += fill("M127 86H191V150H255V214H191V278H127V214H63V150H127Z", c.cross, "transform=\"translate(159 176) scale(0.78) translate(-159 -182)\"")
		art.paper += line("M560 470C520 660 470 760 400 860", c.stem, 26, rounded)
		if dark { art.paper += oval(560, 446, 350, 350, green, "opacity=\"0.1\"") }
		let tuft = each(7) { turned(0, -302, -60 + $0 * 20, line("M0 0V-46", c.seed, 6, rounded)) }
		let seed = line("M0 -236V-306", c.seed, 6) + tuft + oval(0, -240, 6, 14, c.stem)
		art.paper += each(26) { $0 == 3 || $0 == 5 ? "" : turned(560, 446, $0 * 360 / 26, seed) }
		let loose = "M0 60V0M0 0L-34 -34M0 0L-14 -46M0 0L14 -46M0 0L34 -34"
		let adrift: [(x: CGFloat, y: CGFloat, angle: CGFloat, glow: String)] = [(760, 118, 40, "#ff6a5c"), (890, 210, 62, "#5cc8ff"), (930, 60, 30, "#ffe14d"), (956, 380, 80, "#ff6ad0")]
		art.paper += each(adrift) { turned($0.x, $0.y, $0.angle, dark ? glowLine(loose, $0.glow, 9) : line(loose, c.seed, 7, rounded)) }
		art.paper += rect(0, 822, 1024, 210, c.white)
		if dark { art.paper += globe(840, 900, 74, green) }
		art.numerals = numeral("50", .plain(weight: 26), 150, 846, height: 150, c.numeral)
		return art
	}

	// MARK: Yen

	/// Our own great wave, breaking over the coin. Its lines glow yellow-green, and a sun stands in for the seal's orange.
	static func yen1000(dark: Bool) -> Art {
		let c = dark
			? (sky: "#1b1c48", haze: "#1c2c66", deep: "#0f1540", mid: "#2f4fb0", foam: "#c9d6ff", numeral: "#9cc4ff", fuji: "#3d4a94")
			: (sky: "#ece6d2", haze: "#b9cfd9", deep: "#24557f", mid: "#5b8fb4", foam: "#f6f3e6", numeral: "#2f6f9f", fuji: "#7fa5bd")
		var art = dark ? Art(ink: "#bcd8ff", face: "#13143a") : Art(ink: "#1f4a70", face: "#f8f4e6")
		let green = "#c8ff4d"
		func claw(_ x: CGFloat, _ y: CGFloat, _ angle: CGFloat, _ scale: CGFloat) -> String {
			"<g transform=\"translate(\(x) \(y)) rotate(\(angle)) scale(\(scale))\">"
				+ fill("M-44 -18C-30 -56 20 -58 40 -24C62 -14 64 18 44 38C44 20 34 12 22 14C24 34 10 48 -8 50C2 34 -2 22 -14 18C-22 32 -40 36 -54 28C-40 18 -44 0 -44 -18Z", c.foam) + "</g>"
		}
		func swell(_ x: CGFloat, _ y: CGFloat) -> String {
			var d = "M\(x * 0.4 - 20) \(470 + y * 1.6)C\(30 + x) \(300 + y) \(120 + x * 0.6) \(190 + y) \(236 + x * 0.3) \(190 + y * 0.92)"
			d += "C\(190 + x * 0.4) \(330 + y) \(230 + x * 0.6) \(520 + y) \(350 + x) \(680 + y * 0.8)"
			d += "C\(450 + x) \(800 + y * 0.5) \(600 + x) \(880 + y * 0.4) \(790 + x) \(916 + y * 0.3)"
			return d
		}
		art.paper = ground([(0, c.sky), (1, c.haze)], to: (0.3, 1)) + each(16) { line("M0 \(60 + $0 * 44)H1024", c.haze, 4) }
		art.paper += fill("M560 866L742 716C756 706 772 706 786 716L1000 866Z", c.fuji) + fill("M690 758L742 716C756 706 772 706 786 716L846 758L812 750L790 776L764 752L738 776L716 750Z", c.foam)
		if dark { art.paper += lamp(0.7) }
		art.paper += oval(632, 470, 292, 292, c.sky)

		art.front = fill("M-20 1040V330C40 180 170 88 320 96C420 102 486 160 500 236C440 204 372 214 334 262C276 336 300 470 372 590C440 704 560 800 760 846C880 872 960 850 1044 800V1040Z", c.deep)
		art.front += line(swell(0, 0), c.foam, 14) + line(swell(46, 60), c.mid, 24) + line(swell(94, 124), c.foam, 14) + line(swell(146, 190), c.mid, 24)
		if dark {
			art.front += glowLine("M14 470C44 310 116 232 214 214C196 360 246 560 372 712C472 826 620 884 812 906", green, 11)
			art.front += glowLine("M146 420C158 540 214 700 330 830C420 926 560 976 720 990", green, 9)
			art.front += halo(dot(948, 640, 42), "#ff7a2e", reach: 80)
		}
		art.front += claw(94, 208, -50, 1.1) + claw(168, 138, -28, 1.2) + claw(262, 98, -8, 1.3) + claw(360, 106, 14, 1.3)
		art.front += claw(440, 158, 38, 1.25) + claw(486, 232, 62, 1.05) + claw(386, 228, 110, 0.9) + claw(330, 286, 128, 0.8)
		art.front += claw(800, 868, 0, 1) + claw(896, 850, -10, 1.15) + claw(988, 812, -20, 1.2)
		art.numerals = numeral("1000", .engraved, 920, 58, height: 132, c.numeral, squeeze: 0.84, endsAtX: true)
		return art
	}

	/// Brown engraving, a blue strip and cherry blossom. The engraving glows yellow-green and the blossoms orange.
	static func yen10000(dark: Bool) -> Art {
		let c = dark
			? (paper: "#2a1c44", field: "#38264f", ink: "#160e2c", engraving: "#6a4f94", blank: "#33254f", foil: "#2a3fa8", foilMid: "#3a56cc", foilLight: "#8fb4ff", blossom: "#ff8a3d", heart: "#ffe0b8", numeral: "#ffb98a")
			: (paper: "#efe4cb", field: "#d3b58c", ink: "#6d4526", engraving: "#b08a5e", blank: "#f8f1de", foil: "#3f8fc9", foilMid: "#66acd9", foilLight: "#a9dcf0", blossom: "#e6a596", heart: "#a8523f", numeral: "#a0522d")
		var art = dark ? Art(ink: "#f0d2b4", face: "#1a1233") : Art(ink: "#6d4526", face: "#fbf5e6")
		func dome(_ x: CGFloat) -> String {
			fill("M\(x - 92) 846C\(x - 92) 770 \(x - 50) 726 \(x) 716C\(x + 50) 726 \(x + 92) 770 \(x + 92) 846Z", c.ink) + rect(x - 14, 664, 28, 60, c.ink)
				+ rect(x - 104, 840, 208, 190, c.ink) + each(3) { rect(x - 74 + $0 * 56, 876, 34, 62, c.field, "rx=\"17\"") }
		}
		func blossom(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ angle: CGFloat) -> String {
			let petals = each(5) { turned(0, 0, $0 * 72, fill(petal, c.blossom)) } + each(5) { turned(0, 0, $0 * 72, line("M0 0V-36", c.heart, 6)) }
			return "<g transform=\"translate(\(x) \(y)) rotate(\(angle)) scale(\(size))\">\(petals)</g>"
		}
		art.paper = ground([(0, c.paper), (1, c.field)], to: (0, 1)) + rosette(560, 450, radius: 400, swing: 60, petals: 20, turns: 4, c.engraving, 4)
		if dark {
			func lit(_ width: CGFloat) -> String { rosette(600, 484, radius: 372, swing: 34, petals: 24, turns: 2, "#c8ff4d", width) }
			art.paper += lamp() + faded(0.35, lit(16)) + lit(5)
		}
		art.paper += dome(344) + dome(880) + rect(430, 870, 360, 160, c.ink) + fill("M520 880L612 806L704 880Z", c.ink)
		art.paper += each(5) { rect(462 + $0 * 66, 904, 34, 60, c.field, "rx=\"17\"") }
		art.paper += rect(60, 0, 148, 1024, c.foil) + each(4) { i in
			let y = i * 270
			return fill("M60 \(y + 40)L208 \(y - 60)V\(y + 110)L60 \(y + 210)Z", c.foilMid)
				+ turned(134, y + 100, 0, each(5) { turned(0, 0, $0 * 72, fill(petal, c.foilLight, "transform=\"scale(0.72)\"")) })
		}
		art.paper += rect(52, 0, 8, 1024, c.engraving) + rect(208, 0, 8, 1024, c.engraving)
		art.paper += oval(600, 484, 316, 316, c.blank, "stroke=\"\(c.engraving)\" stroke-width=\"10\"")
		art.paper += each(11) { line("M968 \(220 + $0 * 30)l70 -34", c.ink, 8) }
		if dark {
			let light: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [(306, 672, 118), (384, 752, 90), (912, 706, 104)]
			art.front = each(light) { faded(0.32, halo(dot($0.x, $0.y, $0.r * 0.6), c.blossom, reach: 80)) }
		}
		art.front += blossom(306, 672, 1.25, -12) + blossom(384, 752, 0.95, 20) + blossom(912, 706, 1.1, 8)
		art.numerals = numeral("10000", .engraved, 914, 52, height: 118, c.numeral, edge: c.paper, squeeze: 0.86, endsAtX: true)
		return art
	}

	// MARK: Rupee

	/// Stone gray with the Red Fort's skyline. The thread, the numeral and the fibers glow.
	static func rupee500(dark: Bool) -> Art {
		let c = dark
			? (paper: "#29304a", stone: "#374052", sweep: "#566274", engraving: "#5f6c80", thread: "#ffe23d", threadLight: "#262b46", green: "#7dff9a", fort: "#161b2c")
			: (paper: "#f1efe0", stone: "#b9bd9c", sweep: "#8f9a78", engraving: "#a3aa86", thread: "#17614a", threadLight: "#9fc6b2", green: "#1f7445", fort: "#6d755a")
		var art = dark ? Art(ink: "#e2e6c6", face: "#161b2c") : Art(ink: "#444c39", face: "#f3f1e2")
		func kiosk(_ x: CGFloat, _ scale: CGFloat) -> String {
			scaled(x, 764, scale, fill("M-46 0C-52 -34 -22 -58 0 -78C22 -58 52 -34 46 0Z", c.fort) + rect(-5, -104, 10, 34, c.fort) + rect(-56, 0, 112, 14, c.fort)
				+ each([CGFloat(-42), -6, 30]) { rect($0, 14, 12, 62, c.fort) })
		}
		func lathe(_ x: CGFloat, _ y: CGFloat) -> String {
			[CGFloat(150), 116, 82, 48].enumerated().map { i, size in
				let points = (0..<8).map { k -> CGPoint in
					let angle = (CGFloat(k) + 0.5) * .pi / 4
					return CGPoint(x: x + size * 1.5 * cos(angle), y: y + size * 1.5 * sin(angle))
				}
				return fill(polygon(points), i % 2 == 0 ? c.engraving : c.paper)
			}.joined()
		}
		art.paper = rect(0, 0, 1024, 1024, c.stone) + fill("M560 0H1024V1024H700C840 740 820 300 560 0Z", c.paper)
		art.paper += each(5) { i in
			let x = i * -54
			return line("M\(x + 540) -10C\(x + 800) 290 \(x + 820) 740 \(x + 680) 1034", Int(i) % 2 == 0 ? c.sweep : c.engraving, 26)
		}
		art.paper += oval(370, 464, 330, 330, c.paper) + lathe(0, 0) + lathe(1024, 0) + lathe(0, 1024) + lathe(1024, 1024)
		art.paper += rect(-10, 846, 650, 190, c.fort) + each(13) { rect(-6 + $0 * 48, 822, 28, 30, c.fort, "rx=\"10\"") }
		art.paper += kiosk(96, 0.95) + kiosk(290, 0.8) + kiosk(420, 0.8) + kiosk(580, 0.95)
		art.paper += rect(40, 836, 112, 200, c.fort) + rect(524, 836, 116, 200, c.fort) + fill("M297 1030V930C297 900 325 884 355 872C385 884 413 900 413 930V1030Z", c.stone)
		art.paper += rect(664, 0, 42, 1024, c.threadLight) + each(8) { rect(664, 20 + $0 * 132, 44, 78, c.thread) }
		if dark {
			art.paper += lamp(0.35) + each(8) { halo("M668 \(24 + $0 * 132)h34v70h-34Z", c.thread, reach: 56) }
			art.paper += fibres(["#ff5f7e", "#7dff9a"], skipping: [2, 4, 5, 7, 11])
		}
		art.paper += each(5) { i in
			let y = 370 + i * 34 + (i > 1 ? 24 : 0)
			return line("M-10 \(y)l72 -26M962 \(y)l72 -26", art.ink, 12)
		}
		art.numerals = "<g stroke-linejoin=\"round\">\(sign(.rupee, 726, 726, height: 98, c.green, weight: 5.6))\(numeral("500", .plain(weight: 32), 990, 724, height: 100, c.green, squeeze: 0.8, endsAtX: true))</g>"
		return art
	}

	// MARK: Australian dollar

	/// A black swan on a lake under wattle. The swan glows green and the branch red-pink.
	static func australian50(dark: Bool) -> Art {
		let c = dark
			? (sky: "#5a3a2e", glow: "#4a2c50", hill: "#5a3440", hillDeep: "#3a2038", lake: "#1a1c50", lakeDeep: "#10123a", ripple: "#3f48a0", swan: "#6dff5a", feather: "#c4ff9a", bill: "#ff4a6e", band: "#eafff0", leaf: "#ff3f6e", wattle: "#ff3f6e", wattleLight: "#ff9ab0")
			: (sky: "#f8d98a", glow: "#fdf0c4", hill: "#e2a53f", hillDeep: "#c98527", lake: "#4f8f94", lakeDeep: "#27666f", ripple: "#a9d3cd", swan: "#26201c", feather: "#4d433b", bill: "#d23a2a", band: "#fff7e6", leaf: "#4f7a3a", wattle: "#f5b81c", wattleLight: "#ffe07a")
		var art = dark ? Art(ink: "#ffdf9e", face: "#1c1236") : Art(ink: "#6b4513", face: "#fff6dc")
		func bloom(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> String {
			(dark ? faded(0.3, oval(x, y, r * 1.5, r * 1.5, c.wattle)) : "") + each(12) { turned(x, y, $0 * 30, line("M0 \(-r * 0.4)V\(-r)", c.wattle, 8, rounded)) }
				+ oval(x, y, r * 0.66, r * 0.66, c.wattle) + oval(x - r * 0.18, y - r * 0.2, r * 0.26, r * 0.26, c.wattleLight)
		}
		func blade(_ x: CGFloat, _ y: CGFloat, _ angle: CGFloat, _ scale: CGFloat) -> String {
			"<g transform=\"translate(\(x) \(y)) rotate(\(angle)) scale(\(scale))\">\(dark ? halo(leaf, c.leaf, reach: 26) : fill(leaf, c.leaf))</g>"
		}
		art.paper = ground([(0, c.sky), (0.75, c.glow)], to: (0, 1))
		art.paper += each(9) { oval(640, 440, 330 + $0 * 62, 330 + $0 * 62, "none", "stroke=\"\(c.hill)\" stroke-width=\"5\" opacity=\"0.5\"") }
		art.paper += fill("M-10 690C140 630 260 640 400 676C560 716 700 610 1034 660V800H-10Z", c.hill) + fill("M-10 726C200 690 420 716 600 724C760 730 900 690 1034 706V800H-10Z", c.hillDeep)
		if dark { art.paper += lamp(0.4) }

		art.front = rect(0, 752, 1024, 280, c.lake) + fill("M-10 850C200 820 420 880 620 850S900 820 1034 850V1040H-10Z", c.lakeDeep)
		let ripples: [(x: CGFloat, y: CGFloat, half: CGFloat)] = [(270, 806, 220), (250, 846, 160), (286, 886, 110), (700, 800, 120), (790, 838, 90)]
		art.front += each(ripples) { line("M\($0.x - $0.half) \($0.y)H\($0.x + $0.half)", c.ripple, 12, rounded) }
		art.front += line("M1040 60C900 40 760 60 640 40C520 24 420 60 330 110", c.leaf, 12, rounded)
		art.front += blade(940, 48, 150, 1.1) + blade(860, 52, 200, 1) + blade(780, 54, 160, 1.15) + blade(690, 46, 205, 1)
		art.front += blade(600, 38, 165, 1.1) + blade(500, 44, 215, 0.95) + blade(420, 72, 175, 1)
		art.front += bloom(900, 104, 46) + bloom(816, 140, 40) + bloom(730, 104, 44) + bloom(556, 96, 42) + bloom(468, 124, 36) + bloom(372, 92, 40)
		let body = "M92 742C70 690 110 634 196 616C262 602 318 624 352 654C396 640 440 610 468 566C478 628 440 706 372 748C330 772 180 780 128 768C108 764 98 756 92 742Z"
		let neck = "M150 690C96 640 72 560 116 486C150 430 226 414 226 352C226 310 192 296 164 312"
		art.front += dark ? halo(body, c.swan, reach: 70) + glowLine(neck, c.swan, 40) : fill(body, c.swan) + line(neck, c.swan, 44, rounded)
		art.front += fill("M196 296C160 278 120 296 112 328C126 346 170 350 200 338Z", c.swan) + fill("M124 306C92 314 64 334 46 362C80 366 112 356 134 338Z", c.bill)
		art.front += line("M100 318L112 346", c.band, 9) + oval(162, 314, 7, 7, c.band)
		let plumes: [(x: CGFloat, y: CGFloat, length: CGFloat)] = [(210, 668, 150), (236, 700, 170), (250, 732, 140)]
		art.front += each(plumes) { line("M\($0.x) \($0.y)C\($0.x + $0.length * 0.4) \($0.y + 22) \($0.x + $0.length * 0.8) \($0.y + 10) \($0.x + $0.length) \($0.y - 24)", c.feather, 9, rounded) }
		art.numerals = numeral("50", .plain(weight: 28), 930, 824, height: 130, c.band, endsAtX: true)
		return art
	}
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
		("Bank notes: by day, and under a UV lamp in the dark form", BankNotes.all.map(\.id)),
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
