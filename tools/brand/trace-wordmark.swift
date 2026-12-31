// Traces wordmarks out of Ryan's logo PNGs into smooth cubic outlines.
//
//     swift tools/brand/trace-wordmark.swift [--overlay out.png]
//     swift tools/brand/trace-wordmark.swift --lattice [--overlay out.png]
//
// Reads brand/Veritas@4x.png when it exists, else brand/Veritas.png, and writes
// design/brand/source/wordmark-traced.svg. With --lattice it reads
// brand/latticeco-black.png and writes Lattice & Company's lockups, the horizontal
// one with the name on one line and the stacked one with it on two: the black and
// white SVGs in design/brand/lattice/ and VeritasDesign's LatticeArtwork.swift.
// The pipeline: crop the wordmark, upscale
// it with Lanczos, threshold, find contours with Vision, then fit each contour with
// cubic Béziers anchored at corners and at x/y extrema (the way type is drawn).

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

struct Point {
	var x: Double
	var y: Double
	static func + (a: Point, b: Point) -> Point { Point(x: a.x + b.x, y: a.y + b.y) }
	static func - (a: Point, b: Point) -> Point { Point(x: a.x - b.x, y: a.y - b.y) }
	static func * (a: Point, s: Double) -> Point { Point(x: a.x * s, y: a.y * s) }
	var length: Double { (x * x + y * y).squareRoot() }
	var normalized: Point { let l = length; return l == 0 ? self : Point(x: x / l, y: y / l) }
	func dot(_ o: Point) -> Double { x * o.x + y * o.y }
}

struct Cubic {
	var p0: Point, p1: Point, p2: Point, p3: Point
	func at(_ t: Double) -> Point {
		let mt = 1 - t
		return p0 * (mt * mt * mt) + p1 * (3 * mt * mt * t) + p2 * (3 * mt * t * t) + p3 * (t * t * t)
	}
	func d1(_ t: Double) -> Point {
		let mt = 1 - t
		return (p1 - p0) * (3 * mt * mt) + (p2 - p1) * (6 * mt * t) + (p3 - p2) * (3 * t * t)
	}
	func d2(_ t: Double) -> Point {
		(p2 - p1 * 2 + p0) * (6 * (1 - t)) + (p3 - p2 * 2 + p1) * (6 * t)
	}
	var isStraight: Bool {
		let chord = p3 - p0
		let length = chord.length
		guard length > 0 else { return true }
		func offset(_ p: Point) -> Double { abs((p - p0).x * chord.y - (p - p0).y * chord.x) / length }
		return offset(p1) < 0.6 && offset(p2) < 0.6
	}
}

// MARK: - Image

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let context = CIContext(options: [.workingColorSpace: NSNull()])
let isLattice = CommandLine.arguments.contains("--lattice")
let tolerance = isLattice ? 2.0 : 3.0
/// The Lattice letters are small in their PNG, so their shallow curves pass for lines sooner.
let straightness = isLattice ? 0.7 : 1.6

/// How much ink covers each pixel of a logo, 0 to 1.
struct Ink {
	let width: Int, height: Int
	var coverage: [Double]

	init(contentsOf url: URL, coverage read: (NSColor) -> Double) throws {
		guard let rep = NSBitmapImageRep(data: try Data(contentsOf: url)) else { fatalError("can't read \(url.path)") }
		width = rep.pixelsWide
		height = rep.pixelsHigh
		coverage = [Double](repeating: 0, count: width * height)
		for y in 0..<height {
			for x in 0..<width {
				guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
				coverage[y * width + x] = min(1, max(0, read(color)))
			}
		}
	}

	func at(_ x: Int, _ y: Int) -> Double { coverage[y * width + x] }

	/// The columns that hold ink, as runs with clear columns between them.
	var columns: [ClosedRange<Int>] {
		var runs: [ClosedRange<Int>] = []
		var start: Int?
		for x in 0..<width {
			let hasInk = (0..<height).contains { at(x, $0) > 0.15 }
			if hasInk, start == nil { start = x }
			if !hasInk, let s = start { runs.append(s...(x - 1)); start = nil }
		}
		if let s = start { runs.append(s...(width - 1)) }
		return runs
	}

	func rows(in columns: ClosedRange<Int>) -> [Int] {
		(0..<height).filter { y in columns.contains { at($0, y) > 0.15 } }
	}
}

func grayImage(_ values: (Int, Int) -> Double, _ w: Int, _ h: Int) -> CGImage {
	var bytes = [UInt8](repeating: 0, count: w * h)
	for y in 0..<h { for x in 0..<w { bytes[y * w + x] = UInt8(max(0, min(255, (1 - values(x, y)) * 255)).rounded()) } }
	let provider = CGDataProvider(data: Data(bytes) as CFData)!
	return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

// MARK: - Contours

/// One crop's outlines, in the upscaled crop's pixels.
struct Outlines {
	let contours: [[Cubic]]
	let image: CGImage
	let width: Int, height: Int
}

func outlines(_ ink: Ink, x: Int, y: Int, width: Int, height: Int, upscale: Double) throws -> Outlines {
	let cropped = grayImage({ ink.at($0 + x, $1 + y) }, width, height)
	let lanczos = CIFilter.lanczosScaleTransform()
	lanczos.inputImage = CIImage(cgImage: cropped)
	lanczos.scale = Float(upscale)
	lanczos.aspectRatio = 1
	let threshold = CIFilter.colorThreshold()
	threshold.inputImage = lanczos.outputImage!
	threshold.threshold = 0.5
	let upW = Int((Double(width) * upscale).rounded()), upH = Int((Double(height) * upscale).rounded())
	let bounds = CGRect(x: 0, y: 0, width: upW, height: upH)
	let binary = context.createCGImage(threshold.outputImage!, from: bounds)!

	let request = VNDetectContoursRequest()
	request.detectsDarkOnLight = true
	request.contrastAdjustment = 1
	request.maximumImageDimension = max(upW, upH)
	try VNImageRequestHandler(cgImage: binary).perform([request])
	guard let observation = request.results?.first else { fatalError("no contours") }

	var polygons: [(points: [Point], isHole: Bool)] = []
	func collect(_ contour: VNContour, isHole: Bool) {
		let points = contour.normalizedPoints.map { Point(x: Double($0.x) * Double(upW), y: (1 - Double($0.y)) * Double(upH)) }
		if points.count > 24 { polygons.append((points, isHole)) }
		for child in contour.childContours { collect(child, isHole: !isHole) }
	}
	observation.topLevelContours.forEach { collect($0, isHole: false) }
	return Outlines(
		contours: polygons.map { trace($0.points, isHole: $0.isHole, tolerance: tolerance) },
		image: context.createCGImage(lanczos.outputImage!, from: bounds)!,
		width: upW, height: upH
	)
}

// MARK: - Fitting

func signedArea(_ p: [Point]) -> Double {
	var sum = 0.0
	for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; sum += a.x * b.y - b.x * a.y }
	return sum / 2
}

func resample(_ p: [Point], spacing: Double) -> [Point] {
	var result = [p[0]]
	var carry = 0.0
	for i in 0..<p.count {
		let a = p[i], b = p[(i + 1) % p.count]
		let segment = (b - a).length
		var t = spacing - carry
		while t <= segment {
			result.append(a + (b - a) * (t / segment))
			t += spacing
		}
		carry = segment - (t - spacing)
	}
	if let last = result.last, (last - result[0]).length < spacing * 0.5 { result.removeLast() }
	return result
}

func smooth(_ p: [Point], sigma: Double, pinned: Set<Int>) -> [Point] {
	let radius = Int(sigma * 3)
	let weights = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
	let n = p.count
	return p.indices.map { i in
		if pinned.contains(i) { return p[i] }
		// Never blur across a corner: shrink the window to the nearest pinned point.
		var reach = radius
		for d in 1...radius where pinned.contains((i + d) % n) || pinned.contains((i - d + n) % n) { reach = d - 1; break }
		guard reach > 0 else { return p[i] }
		var sum = Point(x: 0, y: 0), total = 0.0
		for d in -reach...reach { let w = weights[d + radius]; sum = sum + p[(i + d + n) % n] * w; total += w }
		return sum * (1 / total)
	}
}

func turning(_ p: [Point], _ i: Int, _ k: Int) -> Double {
	let n = p.count
	let a = (p[i] - p[(i - k + n) % n]).normalized, b = (p[(i + k) % n] - p[i]).normalized
	return acos(max(-1, min(1, a.dot(b))))
}

func corners(_ p: [Point], k: Int, minAngle: Double) -> [Int] {
	let n = p.count
	let angles = p.indices.map { turning(p, $0, k) }
	var result: [Int] = []
	// A true corner turns as sharply up close as from afar; a tight curve does not.
	for i in p.indices where angles[i] > minAngle && turning(p, i, 3) > angles[i] * 0.7 {
		let window = (1...k).flatMap { [angles[(i + $0) % n], angles[(i - $0 + n) % n]] }
		if window.allSatisfy({ angles[i] >= $0 }), !result.contains(where: { abs($0 - i) <= k }) { result.append(i) }
	}
	return result.sorted()
}

func chordParameters(_ p: ArraySlice<Point>) -> [Double] {
	var u = [0.0]
	var previous = p.first!
	for q in p.dropFirst() { u.append(u.last! + (q - previous).length); previous = q }
	let total = u.last!
	return total == 0 ? u : u.map { $0 / total }
}

func generate(_ p: ArraySlice<Point>, _ u: [Double], _ t1: Point, _ t2: Point) -> Cubic {
	let first = p.first!, last = p.last!
	var c00 = 0.0, c01 = 0.0, c11 = 0.0, x0 = 0.0, x1 = 0.0
	for (i, q) in p.enumerated() {
		let t = u[i], mt = 1 - t
		let b0 = mt * mt * mt, b1 = 3 * t * mt * mt, b2 = 3 * t * t * mt, b3 = t * t * t
		let a1 = t1 * b1, a2 = t2 * b2
		c00 += a1.dot(a1); c01 += a1.dot(a2); c11 += a2.dot(a2)
		let rest = q - (first * (b0 + b1) + last * (b2 + b3))
		x0 += a1.dot(rest); x1 += a2.dot(rest)
	}
	let det = c00 * c11 - c01 * c01
	var alpha1 = det == 0 ? 0 : (x0 * c11 - x1 * c01) / det
	var alpha2 = det == 0 ? 0 : (c00 * x1 - c01 * x0) / det
	let span = (last - first).length
	if alpha1 < span * 1e-3 || alpha2 < span * 1e-3 { alpha1 = span / 3; alpha2 = span / 3 }
	return Cubic(p0: first, p1: first + t1 * alpha1, p2: last + t2 * alpha2, p3: last)
}

func maxError(_ c: Cubic, _ p: ArraySlice<Point>, _ u: [Double]) -> (Double, Int) {
	var worst = 0.0, index = p.startIndex + p.count / 2
	for (i, q) in p.enumerated() {
		let d = (c.at(u[i]) - q).length
		if d > worst { worst = d; index = p.startIndex + i }
	}
	return (worst, index)
}

func reparameterize(_ c: Cubic, _ p: ArraySlice<Point>, _ u: [Double]) -> [Double] {
	zip(p, u).map { q, t in
		let d = c.at(t) - q, d1 = c.d1(t), d2 = c.d2(t)
		let denominator = d1.dot(d1) + d.dot(d2)
		return denominator == 0 ? t : min(1, max(0, t - d.dot(d1) / denominator))
	}
}

func fit(_ p: ArraySlice<Point>, _ t1: Point, _ t2: Point, tolerance: Double) -> [Cubic] {
	if p.count <= 3 {
		let span = (p.last! - p.first!).length / 3
		return [Cubic(p0: p.first!, p1: p.first! + t1 * span, p2: p.last! + t2 * span, p3: p.last!)]
	}
	var u = chordParameters(p)
	var curve = generate(p, u, t1, t2)
	var (error, split) = maxError(curve, p, u)
	if error < tolerance { return [curve] }
	if error < tolerance * 4 {
		for _ in 0..<20 {
			u = reparameterize(curve, p, u)
			curve = generate(p, u, t1, t2)
			(error, split) = maxError(curve, p, u)
			if error < tolerance { return [curve] }
		}
	}
	split = min(max(split, p.startIndex + 1), p.endIndex - 2)
	let center = (p[split - 1] - p[split + 1]).normalized
	return fit(p[p.startIndex...split], t1, center, tolerance: tolerance) + fit(p[split...], center * -1, t2, tolerance: tolerance)
}

/// x/y extrema between two corners, where type designers put their nodes.
func extrema(_ p: [Point], from a: Int, to b: Int, keepClear: Int) -> [(Int, Point)] {
	let n = p.count
	let length = (b - a + n) % n == 0 ? n : (b - a + n) % n
	guard length > keepClear * 2 + 2 else { return [] }
	var result: [(Int, Point)] = []
	let lookahead = 4
	for step in keepClear..<(length - keepClear) {
		let i = (a + step) % n
		let previous = p[(i - lookahead + n) % n], next = p[(i + lookahead) % n], here = p[i]
		let isXExtreme = (here.x - previous.x) * (next.x - here.x) < 0 && abs(here.x - previous.x) + abs(next.x - here.x) > 0.05
		let isYExtreme = (here.y - previous.y) * (next.y - here.y) < 0 && abs(here.y - previous.y) + abs(next.y - here.y) > 0.05
		let direction = (next - previous)
		if isXExtreme, abs(direction.y) > abs(direction.x) * 2 {
			result.append((i, Point(x: 0, y: direction.y > 0 ? 1 : -1)))
		} else if isYExtreme, abs(direction.x) > abs(direction.y) * 2 {
			result.append((i, Point(x: direction.x > 0 ? 1 : -1, y: 0)))
		}
	}
	var thinned: [(Int, Point)] = []
	for item in result where !thinned.contains(where: { abs($0.0 - item.0) < 40 }) { thinned.append(item) }
	return thinned
}

func deviation(_ run: [Point]) -> Double {
	let a = run[0], chord = run[run.count - 1] - a
	let length = chord.length
	guard length > 0 else { return .infinity }
	return run.map { abs(($0 - a).x * chord.y - ($0 - a).y * chord.x) / length }.max()!
}

struct Anchor {
	let index: Int
	/// Direction of travel through a smooth node; nil at a corner.
	var tangent: Point?
	var lineToNext = false
}

func run(_ points: [Point], from a: Int, to b: Int) -> [Point] {
	let n = points.count
	var result: [Point] = []
	var i = a
	repeat { result.append(points[i]); i = (i + 1) % n } while i != b
	result.append(points[b])
	return result
}

/// Long stretches that are straight within `straightness`: stems, crossbars, serif
/// faces. Their ends become nodes whose handles continue the line, so a line
/// flows into the curve after it without a kink.
func straightStretches(_ points: [Point], corners: [Int], minLength: Int) -> [(Int, Int)] {
	let n = points.count
	let cornerSet = Set(corners)
	var stretches: [(Int, Int)] = []
	var covered = Set<Int>()
	var start = corners.first ?? 0
	var walked = 0
	while walked < n {
		var end = start
		var length = 0
		while length < n - 1 {
			let next = (end + 1) % n
			if length > 0, cornerSet.contains(end) { break }
			if covered.contains(next) { break }
			let candidate = run(points, from: start, to: next)
			if candidate.count > 3, deviation(candidate) > straightness { break }
			end = next
			length += 1
		}
		if length >= minLength {
			stretches.append((start, end))
			for k in 0...length { covered.insert((start + k) % n) }
			walked += length
			start = end
		} else {
			start = (start + 1) % n
			walked += 1
		}
	}
	return stretches
}

func trace(_ raw: [Point], isHole: Bool, tolerance: Double) -> [Cubic] {
	var points = resample(raw, spacing: 1)
	if (signedArea(points) < 0) != isHole { points.reverse() }
	let n = points.count
	let corner = corners(smooth(points, sigma: 1.5, pinned: []), k: 10, minAngle: 0.7)
	points = smooth(points, sigma: 6, pinned: Set(corner))

	var anchors: [Int: Anchor] = [:]
	for c in corner { anchors[c] = Anchor(index: c, tangent: nil) }
	/// A stem or serif ends at a corner or close to one. A long flat run with none is the side of a bowl.
	func meetsCorner(_ i: Int) -> Bool { corner.contains { min(abs($0 - i), n - abs($0 - i)) < 60 } }
	let stretches = straightStretches(points, corners: corner, minLength: 90)
		.filter { !isLattice || meetsCorner($0.0) || meetsCorner($0.1) }
	var onLine = Set<Int>()
	for (s, e) in stretches {
		let direction = (points[e] - points[s]).normalized
		anchors[s, default: Anchor(index: s, tangent: direction)].lineToNext = true
		if anchors[e] == nil { anchors[e] = Anchor(index: e, tangent: direction) }
		var i = s
		while i != e { onLine.insert(i); i = (i + 1) % n }
		onLine.insert(e)
	}
	func isClear(_ i: Int) -> Bool {
		(-14...14).allSatisfy { !onLine.contains((i + $0 + n) % n) && anchors[(i + $0 + n) % n] == nil }
	}
	let ordered = anchors.keys.sorted()
	if ordered.isEmpty {
		for (i, t) in extrema(points, from: 0, to: 0, keepClear: 6) { anchors[i] = Anchor(index: i, tangent: t) }
	} else {
		for (j, a) in ordered.enumerated() where anchors[a]?.lineToNext != true {
			let b = ordered[(j + 1) % ordered.count]
			for (i, t) in extrema(points, from: a, to: b, keepClear: 10) where isClear(i) { anchors[i] = Anchor(index: i, tangent: t) }
		}
	}
	if anchors.isEmpty { anchors[0] = Anchor(index: 0, tangent: nil) }

	let sorted = anchors.keys.sorted().map { anchors[$0]! }
	var cubics: [Cubic] = []
	for (j, a) in sorted.enumerated() {
		let b = sorted[(j + 1) % sorted.count]
		let stretch = run(points, from: a.index, to: b.index)
		if a.lineToNext {
			let chord = stretch[stretch.count - 1] - stretch[0]
			cubics.append(Cubic(p0: stretch[0], p1: stretch[0] + chord * (1.0 / 3), p2: stretch[0] + chord * (2.0 / 3), p3: stretch[stretch.count - 1]))
			continue
		}
		let lead = min(4, stretch.count - 1)
		let t1 = a.tangent ?? (stretch[lead] - stretch[0]).normalized
		let t2 = b.tangent.map { $0 * -1 } ?? (stretch[stretch.count - 1 - lead] - stretch[stretch.count - 1]).normalized
		cubics += fit(stretch[...], t1, t2, tolerance: tolerance)
	}
	return withoutSlivers(cubics)
}

/// Twin nodes a hair apart read as a nick at large sizes; fold each sliver into the segment before it.
func withoutSlivers(_ cubics: [Cubic]) -> [Cubic] {
	var result: [Cubic] = []
	for c in cubics {
		if (c.p3 - c.p0).length < 4, var previous = result.popLast() {
			let shift = c.p3 - previous.p3
			previous.p2 = previous.p2 + shift
			previous.p3 = c.p3
			result.append(previous)
		} else {
			result.append(c)
		}
	}
	return result
}

// MARK: - Output

/// Flat feet and flat tops sit exactly on the baseline and cap height; round
/// strokes keep their overshoot.
func dominantFlat(_ contours: [[Cubic]], near target: Double, window: Double) -> Double {
	var histogram: [Int: Double] = [:]
	for c in contours.flatMap({ $0 }) where c.isStraight && abs(c.p3.y - c.p0.y) < 0.8 && abs(c.p0.y - target) < window {
		histogram[Int(((c.p0.y + c.p3.y) / 2).rounded()), default: 0] += abs(c.p3.x - c.p0.x)
	}
	return Double(histogram.max { $0.value < $1.value }?.key ?? Int(target))
}

func format(_ v: Double) -> String {
	let r = (v * 10).rounded() / 10
	return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
}

func pathData(_ contours: [[Cubic]], _ point: (Point) -> String) -> String {
	contours.map { cubics in
		"M\(point(cubics[0].p0))" + cubics.map { c in
			c.isStraight ? "L\(point(c.p3))" : "C\(point(c.p1)) \(point(c.p2)) \(point(c.p3))"
		}.joined() + "Z"
	}.joined()
}

/// Serifs and crossbars traced a hair off level sit level, and stems a hair off plumb sit plumb.
func squared(_ contours: [[Cubic]]) -> [[Cubic]] {
	contours.map { cubics in
		var result = cubics
		let n = result.count
		func move(_ i: Int, to p: Point) {
			let shift = p - result[i].p0, before = (i - 1 + n) % n
			result[i].p0 = p
			result[i].p1 = result[i].p1 + shift
			result[before].p2 = result[before].p2 + shift
			result[before].p3 = p
		}
		for i in 0..<n where result[i].isStraight {
			let a = result[i].p0, b = result[i].p3
			let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
			if dx > 24, dy < dx * 0.06 {
				move(i, to: Point(x: a.x, y: (a.y + b.y) / 2))
				move((i + 1) % n, to: Point(x: b.x, y: (a.y + b.y) / 2))
			} else if dy > 60, dx < dy * 0.03 {
				move(i, to: Point(x: (a.x + b.x) / 2, y: a.y))
				move((i + 1) % n, to: Point(x: (a.x + b.x) / 2, y: b.y))
			}
		}
		return result
	}
}

func traceVeritas() throws -> Outlines {
	let hiRes = root.appending(path: "brand/Veritas@4x.png")
	let source = FileManager.default.fileExists(atPath: hiRes.path) ? hiRes : root.appending(path: "brand/Veritas.png")
	let sourceScale: Double = source == hiRes ? 4 : 1
	let inkGreen = 22.0
	let ink = try Ink(contentsOf: source) { color in
		let green = color.greenComponent * 255 * color.alphaComponent + 255 * (1 - color.alphaComponent)
		return (255 - green) / (255 - inkGreen)
	}

	let runs = ink.columns
	let gaps = zip(runs, runs.dropFirst()).map { $1.lowerBound - $0.upperBound }
	let coinEnd = gaps.firstIndex(of: gaps.max()!)!
	let wordRuns = runs[(coinEnd + 1)...]
	let pad = Int(4 * sourceScale)
	let cropX = wordRuns.first!.lowerBound - pad
	let cropRight = wordRuns.last!.upperBound + pad
	let inkRows = ink.rows(in: cropX...cropRight)
	let cropY = inkRows.first! - pad
	let upscale = 8.0 / sourceScale
	let traced = try outlines(ink, x: cropX, y: cropY, width: cropRight - cropX + 1, height: inkRows.last! + pad - cropY + 1, upscale: upscale)
	let contours = traced.contours

	let allPoints = contours.flatMap { $0 }.map(\.p0)
	let bottom = allPoints.map(\.y).max()!, top = allPoints.map(\.y).min()!
	let baseline = dominantFlat(contours, near: bottom, window: (bottom - top) * 0.06)
	let capTop = dominantFlat(contours, near: top, window: (bottom - top) * 0.06)
	let unitsPerPixel = 700 / (baseline - capTop)
	let left = allPoints.map(\.x).min()!

	func snap(_ y: Double) -> Double {
		for flat in [baseline, capTop] where abs(y - flat) < 0.9 { return flat }
		return y
	}

	func units(_ p: Point) -> String {
		let x = (p.x - left) * unitsPerPixel
		let y = (snap(p.y) - baseline) * unitsPerPixel
		return "\(format(x)) \(format(y))"
	}

	let d = pathData(contours, units)
	let maxX = (allPoints.map(\.x).max()! - left) * unitsPerPixel
	let minY = (top - baseline) * unitsPerPixel
	let maxY = (bottom - baseline) * unitsPerPixel
	let svg = """
	<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 \(format(minY)) \(format(maxX)) \(format(maxY - minY))" data-source="\(source.lastPathComponent)" data-left="\(format(Double(cropX) + left / upscale))" data-baseline="\(format(Double(cropY) + baseline / upscale))" data-cap="\(format((baseline - capTop) / upscale))">
	<path d="\(d)"/>
	</svg>

	"""
	let out = root.appending(path: "design/brand/source/wordmark-traced.svg")
	try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
	try svg.write(to: out, atomically: true, encoding: .utf8)
	print("\(source.lastPathComponent): \(contours.count) contours, \(contours.joined().count) segments, cap height \(format(baseline - capTop)) px at \(Int(upscale))×")
	return traced
}

/// One arrangement of Lattice & Company's rosette and name, in the rosette's own
/// units: its ellipses are 500 by 190.
struct LatticeLayout {
	static let stroke = 15.5
	static let extent = 250 + stroke / 2

	let name: String
	let width: Double
	let letters: String
	let ampersand: String

	var viewBox: (width: String, height: String) { (format(width), format(Self.extent * 2)) }

	func write(color: String, ampersandOpacity: Double, named variant: String) throws {
		let center = format(Self.extent)
		let ellipses = (0..<8).map { step in
			"<ellipse cx=\"\(center)\" cy=\"\(center)\" rx=\"250\" ry=\"95\"\(step == 0 ? "" : " transform=\"rotate(\(Double(step) * 22.5) \(center) \(center))\"")/>"
		}.joined(separator: "\n")
		let svg = """
		<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(viewBox.width) \(viewBox.height)" role="img" aria-label="Lattice &amp; Company">
		<g fill="none" stroke="\(color)" stroke-width="\(Self.stroke)">
		\(ellipses)
		</g>
		<path fill="\(color)" d="\(letters)"/>
		<path fill="\(color)" fill-opacity="\(ampersandOpacity)" d="\(ampersand)"/>
		</svg>

		"""
		try svg.write(to: root.appending(path: "design/brand/lattice/lattice-and-company-\(name)-\(variant).svg"), atomically: true, encoding: .utf8)
	}

	var swift: String {
		"""
			static let \(name) = LatticeArtwork(
				viewBox: CGRect(x: 0, y: 0, width: \(viewBox.width), height: \(viewBox.height)),
				letters: "\(letters)",
				ampersand: "\(ampersand)"
			)
		"""
	}
}

/// Lattice & Company's lockups. The rosette is redrawn from its geometry, at the
/// weight and place it has in the PNG (fitted to a tenth of a pixel), and only the
/// lettering is traced. The PNG holds the stacked lockup; the horizontal one sets the
/// same traced letters on one line.
func traceLattice() throws -> Outlines {
	let source = root.appending(path: "brand/latticeco-black.png")
	let ink = try Ink(contentsOf: source) { $0.alphaComponent }
	let center = Point(x: 79.675, y: 94.84), radius = 77.3125
	let extent = LatticeLayout.extent
	let lettersLeft = Int(center.x + radius) + 6
	let ampersandLeft = 400
	let secondLine = 96
	let upscale = 12.0

	/// The ampersand is the same ink at 35% to 40%, so it's traced at full strength.
	var letters = ink, ampersand = ink
	let strength = (0..<secondLine).flatMap { y in (ampersandLeft..<ink.width).map { ink.at($0, y) } }.sorted(by: >)[40]
	for y in 0..<ink.height {
		for x in 0..<ink.width {
			let isAmpersand = x >= ampersandLeft && y < secondLine
			letters.coverage[y * ink.width + x] = isAmpersand || x < lettersLeft ? 0 : ink.at(x, y)
			ampersand.coverage[y * ink.width + x] = isAmpersand ? min(1, ink.at(x, y) / strength) : 0
		}
	}

	let word = try outlines(letters, x: 0, y: 0, width: ink.width, height: ink.height, upscale: upscale)
	let and = try outlines(ampersand, x: 0, y: 0, width: ink.width, height: ink.height, upscale: upscale)
	let isFirstLine = { (contour: [Cubic]) in contour[0].p0.y < Double(secondLine) * upscale }
	let lattice = squared(word.contours.filter(isFirstLine)), company = squared(word.contours.filter { !isFirstLine($0) })
	let ampersandContours = squared(and.contours)
	func xs(_ contours: [[Cubic]]) -> [Double] { contours.flatMap { $0 }.map(\.p0.x) }
	func ys(_ contours: [[Cubic]]) -> [Double] { contours.flatMap { $0 }.map(\.p0.y) }

	func stackedUnits(_ p: Point) -> String {
		"\(format((p.x / upscale - center.x) * 250 / radius + extent)) \(format((p.y / upscale - center.y) * 250 / radius + extent))"
	}
	let stacked = LatticeLayout(
		name: "stacked",
		width: (xs(lattice + company).max()! / upscale - center.x) * 250 / radius + extent,
		letters: pathData(squared(word.contours), stackedUnits),
		ampersand: pathData(ampersandContours, stackedUnits)
	)

	/// Ryan's own one-line lettering, a Lattice & Company PNG kept outside this repo, leaves 0.404 of the
	/// width of "Lattice" before "Company", and 0.148 of the rosette's width between it and the name.
	/// The rosette is sized against the capitals as ArenaSwap's footer sets it.
	let wordSpace = 0.404, rosetteInCaps = 2.3, gapInCaps = 0.34
	let nameLeft = xs(lattice).min()!, latticeRight = xs(lattice).max()!
	let baseline = dominantFlat(lattice, near: ys(lattice).max()!, window: 40)
	let secondBaseline = dominantFlat(company, near: baseline + 730, window: 60)
	let capHeight = baseline - dominantFlat(lattice, near: baseline - 570, window: 60)
	let shift = Point(x: latticeRight + (latticeRight - nameLeft) * wordSpace - xs(company).min()!, y: baseline - secondBaseline)
	let scale = extent * 2 / (capHeight * rosetteInCaps)
	func horizontalUnits(_ p: Point) -> String {
		"\(format((p.x - nameLeft + capHeight * gapInCaps) * scale + extent * 2)) \(format((p.y - baseline + capHeight / 2) * scale + extent))"
	}
	let horizontal = LatticeLayout(
		name: "horizontal",
		width: (xs(company).max()! + shift.x - nameLeft + capHeight * gapInCaps) * scale + extent * 2,
		letters: pathData(lattice, horizontalUnits) + pathData(company) { horizontalUnits($0 + shift) },
		ampersand: pathData(ampersandContours, horizontalUnits)
	)

	for layout in [horizontal, stacked] {
		try layout.write(color: "#000", ampersandOpacity: 0.4, named: "black")
		try layout.write(color: "#fff", ampersandOpacity: 0.75, named: "white")
	}
	let artwork = """
	import CoreGraphics

	// Generated by tools/brand/trace-wordmark.swift --lattice. Edit the generator, not this file.

	struct LatticeArtwork {
		static let rosetteCenter = CGPoint(x: \(format(extent)), y: \(format(extent)))
		static let rosetteStroke: CGFloat = \(LatticeLayout.stroke)

		let viewBox: CGRect
		let letters: String
		let ampersand: String

	\(horizontal.swift)

	\(stacked.swift)
	}

	"""
	try artwork.write(to: root.appending(path: "apps/macos/Packages/VeritasKit/Sources/VeritasDesign/LatticeArtwork.swift"), atomically: true, encoding: .utf8)
	print("latticeco-black.png: \(word.contours.count) + \(and.contours.count) contours, ampersand at \(strength), cap height \(format(capHeight / upscale)) px")
	for layout in [horizontal, stacked] { print("\(layout.name): \(layout.viewBox.width) × \(layout.viewBox.height)") }
	return Outlines(contours: squared(word.contours + and.contours), image: word.image, width: word.width, height: word.height)
}

let traced = try isLattice ? traceLattice() : traceVeritas()

// MARK: - Overlay

if let flag = CommandLine.arguments.firstIndex(of: "--overlay"), CommandLine.arguments.count > flag + 1 {
	let space = CGColorSpace(name: CGColorSpace.sRGB)!
	let ctx = CGContext(data: nil, width: traced.width, height: traced.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
	ctx.translateBy(x: 0, y: CGFloat(traced.height))
	ctx.scaleBy(x: 1, y: -1)
	ctx.saveGState()
	ctx.translateBy(x: 0, y: CGFloat(traced.height))
	ctx.scaleBy(x: 1, y: -1)
	ctx.draw(traced.image, in: CGRect(x: 0, y: 0, width: traced.width, height: traced.height))
	ctx.restoreGState()
	let path = CGMutablePath()
	for cubics in traced.contours {
		path.move(to: CGPoint(x: cubics[0].p0.x, y: cubics[0].p0.y))
		for c in cubics { path.addCurve(to: CGPoint(x: c.p3.x, y: c.p3.y), control1: CGPoint(x: c.p1.x, y: c.p1.y), control2: CGPoint(x: c.p2.x, y: c.p2.y)) }
		path.closeSubpath()
	}
	ctx.addPath(path)
	ctx.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.1, alpha: 0.35))
	ctx.fillPath()
	ctx.addPath(path)
	ctx.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
	ctx.setLineWidth(1.5)
	ctx.strokePath()
	for cubics in traced.contours { for c in cubics {
		ctx.setFillColor(CGColor(red: 0, green: 0.6, blue: 1, alpha: 1))
		ctx.fill(CGRect(x: c.p0.x - 3, y: c.p0.y - 3, width: 6, height: 6))
	} }
	let image = ctx.makeImage()!
	let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[flag + 1]) as CFURL, "public.png" as CFString, 1, nil)!
	CGImageDestinationAddImage(dest, image, nil)
	CGImageDestinationFinalize(dest)
}
