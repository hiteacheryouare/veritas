import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// Where a chart's axis labels are drawn, read from a picture of it. Charts lays each label out on
/// its own, so a label can't report its place on the chart, but its ink shows it.
@MainActor
struct AxisInk {
	/// One label the plan picks: its category and, for each line under the plot, the same text
	/// drawn alone, which says where its ink starts and ends inside its frame.
	struct Label {
		let index: Int
		let width: CGFloat
		let lines: [AnyView]
	}

	let bitmap: NSBitmapImageRep
	let scale: CGFloat

	init(_ bitmap: NSBitmapImageRep, width: CGFloat) {
		self.bitmap = bitmap
		scale = CGFloat(bitmap.pixelsWide) / width
	}

	/// `scale` draws as a screen with that many pixels to a point would; without it, as this Mac's does.
	static func picture(_ host: NSView, scale: CGFloat? = nil) throws -> NSBitmapImageRep {
		let bitmap = try #require(scale.map { scale in
			NSBitmapImageRep(
				bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale), pixelsHigh: Int(host.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
				hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
			)
		} ?? host.bitmapImageRepForCachingDisplay(in: host.bounds))
		bitmap.size = host.bounds.size
		host.cacheDisplay(in: host.bounds, to: bitmap)
		return bitmap
	}

	private func pixel(_ x: Int, _ y: Int) -> [Int] {
		var sample = [Int](repeating: 0, count: max(bitmap.samplesPerPixel, 4))
		bitmap.getPixel(&sample, atX: x, y: y)
		return Array(sample.prefix(3))
	}

	private static func isInk(_ pixel: [Int], on background: [Int]) -> Bool {
		zip(pixel, background).contains { abs($0 - $1) > 40 }
	}

	/// The commonest colour in a row: what the labels are drawn on.
	private func background(row: Int, columns: Range<Int>) -> [Int] {
		var counts: [[Int]: Int] = [:]
		for x in columns { counts[pixel(x, row), default: 0] += 1 }
		return counts.max { $0.value < $1.value }?.key ?? [0, 0, 0]
	}

	private func inkColumns(rows: Range<Int>, columns: Range<Int>, on background: [Int]) -> [Int] {
		columns.filter { x in rows.contains { Self.isInk(pixel(x, $0), on: background) } }
	}

	/// The first and last points with ink in `view` drawn alone on `background`, and its width. The
	/// picture's outermost pixels aren't painted, so only the inside of the padding is read.
	static func alone(_ view: AnyView, on background: [Int], scale: CGFloat? = nil) throws -> (width: CGFloat, ink: ClosedRange<CGFloat>) {
		let color = Color(red: Double(background[0]) / 255, green: Double(background[1]) / 255, blue: Double(background[2]) / 255)
		let host = NSHostingView(rootView: view.padding(4).background(color))
		host.frame.size = host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		let drawn = AxisInk(try picture(host, scale: scale), width: host.bounds.width)
		let edge = Int(2 * drawn.scale)
		let columns = drawn.inkColumns(
			rows: edge..<(drawn.bitmap.pixelsHigh - edge), columns: edge..<(drawn.bitmap.pixelsWide - edge), on: background
		)
		let first = try #require(columns.first, "the text draws ink alone")
		let last = try #require(columns.last)
		return (host.bounds.width - 8, (CGFloat(first) / drawn.scale - 4)...(CGFloat(last + 1) / drawn.scale - 4))
	}

	/// What differs between the labels the plan picks and the ink under the plot, line by line, read
	/// `reach` points past each side of the plot. A label's place may fall anywhere inside a pixel and
	/// the ink's edge may round either way, so its ink may sit up to a pixel and a half from where the
	/// same text drawn alone puts it.
	func faults(plot: CGRect, count: Int, labels: [Label], reach: CGFloat = 0) throws -> [String] {
		guard let lineCount = labels.first?.lines.count else { return ["the plan picks no label"] }
		let tolerance = 1.5 / scale
		let band = plot.width / CGFloat(count)
		let columns = Int(ceil(plot.minX * scale))..<Int(floor(plot.maxX * scale))
		let lineHeight = Int(ceil(1.05 * TextSize.caption.rawValue * scale))
		var below = Int(ceil((plot.maxY + 1.5) * scale))
		guard below < bitmap.pixelsHigh else { return ["line 1: no ink under the plot"] }
		let background = background(row: below, columns: columns)
		var faults: [String] = []
		for line in 0..<lineCount {
			let search = below..<max(below, min(below + Int(40 * scale), bitmap.pixelsHigh))
			guard let top = search.first(where: { row in columns.contains { Self.isInk(pixel($0, row), on: background) } }) else {
				faults.append("line \(line + 1): no ink under the plot")
				break
			}
			let rows = top..<min(top + lineHeight, bitmap.pixelsHigh)
			let read = max(0, Int(floor((plot.minX - reach) * scale)))..<min(bitmap.pixelsWide, Int(ceil((plot.maxX + reach) * scale)))
			let ink = inkColumns(rows: rows, columns: read, on: background).map { CGFloat($0) / scale }
			var explained: [ClosedRange<CGFloat>] = []
			for label in labels {
				let alone = try Self.alone(label.lines[line], on: background, scale: scale)
				if alone.width > label.width + 0.5 { faults.append("label \(label.index) line \(line + 1) is \(alone.width) pt, planned \(label.width)") }
				let center = plot.minX + (CGFloat(label.index) + 0.5) * band
				let expected = (center - alone.width / 2 + alone.ink.lowerBound)...(center - alone.width / 2 + alone.ink.upperBound)
				let window = (expected.lowerBound - tolerance)...(expected.upperBound + tolerance)
				explained.append(window)
				let mine = ink.filter { window.contains($0) }
				guard let first = mine.first, let last = mine.last.map({ $0 + 1 / scale }) else {
					faults.append("label \(label.index) line \(line + 1): nothing drawn at \(expected)")
					continue
				}
				if abs(first - expected.lowerBound) > tolerance || abs(last - expected.upperBound) > tolerance {
					faults.append("label \(label.index) line \(line + 1): ink \(first)...\(last), expected \(expected), plot \(plot.minX)...\(plot.maxX)")
				}
			}
			let stray = ink.filter { x in !explained.contains { $0.contains(x) } }
			if let first = stray.first, let last = stray.last { faults.append("line \(line + 1): ink no label explains from \(first) to \(last)") }
			below = rows.upperBound
		}
		return faults
	}
}
