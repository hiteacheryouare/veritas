import Foundation
import Testing
import VeritasDesign

/// The chart palette (design/tokens.md, Chart palette): six slots in a fixed
/// order, checked with the dataviz validator, clear of the money states, and
/// apart from each neighbour under normal vision and full protanopia,
/// deuteranopia and tritanopia (Machado, Oliveira and Fernandes 2009).
struct ChartPaletteTests {
	static let light = [0xb83f6a, 0x15bdfc, 0xab5803, 0x1cc6c2, 0x3a6cce, 0x9dbd37]
	static let dark = [0xc24973, 0x12ace6, 0xb75f0b, 0x02b5b2, 0x4376d8, 0x8ead20]

	@Test func theSixSlotsAreTheApprovedColorsInOrder() {
		#expect(ChartPalette.series.count == 6)
		#expect(ChartPalette.series.map(\.light) == Self.light.map { RGBA(UInt32($0)) })
		#expect(ChartPalette.series.map(\.dark) == Self.dark.map { RGBA(UInt32($0)) })
	}

	@Test func aSeriesKeepsItsSlotAndPastTheSixthIsOther() {
		for index in 0..<6 {
			#expect(ChartPalette.series(index) == ChartPalette.series[index])
		}
		for index in [6, 7, 8, 40] {
			#expect(ChartPalette.series(index) == ChartPalette.other)
		}
		#expect(ChartPalette.series(-1) == ChartPalette.other)
	}

	@Test func aWhatIfLineStartsFromTheBaselineThenTakesTheSeries() {
		#expect(ChartPalette.scenario(0) == .chartBaseline)
		#expect(ChartPalette.scenario(1) == ChartPalette.series(0))
		#expect(ChartPalette.scenario(3) == ChartPalette.series(2))
	}

	@Test func noSeriesReadsAsAMoneyState() {
		let money: [(hue: Double, clear: Double)] = [(25, 20), (85, 20), (160, 20)]
		for token in ChartPalette.series {
			for value in [token.light, token.dark] {
				let (_, chroma, hue) = OKLab.lch(value)
				guard chroma >= 0.05 else { continue }
				for state in money {
					let apart = min(abs(hue - state.hue), 360 - abs(hue - state.hue))
					#expect(apart > state.clear, "\(token) sits \(apart)° from a money state")
				}
			}
		}
	}

	/// The validator's floors: 8 under colorblind vision, 15 under normal vision, for neighbours in the order.
	@Test func everyNeighbourStaysApartUnderEveryKindOfVision() {
		for dark in [false, true] {
			let colors = ChartPalette.series.map { dark ? $0.dark : $0.light }
			for (a, b) in zip(colors, colors.dropFirst()) {
				for vision in OKLab.Vision.allCases {
					let distance = OKLab.distance(a, b, vision)
					#expect(distance >= (vision == .normal ? 15 : 8), "\(a) and \(b), \(vision), dark \(dark): \(distance)")
				}
			}
		}
	}
}

enum OKLab {
	enum Vision: CaseIterable {
		case normal, protan, deutan, tritan

		var matrix: [[Double]]? {
			switch self {
			case .normal: nil
			case .protan: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
			case .deutan: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
			case .tritan: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]
			}
		}
	}

	static func lab(_ color: RGBA, _ vision: Vision = .normal) -> (Double, Double, Double) {
		func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
		var rgb = [linear(color.red), linear(color.green), linear(color.blue)]
		if let m = vision.matrix {
			rgb = m.map { row in min(max(row[0] * rgb[0] + row[1] * rgb[1] + row[2] * rgb[2], 0), 1) }
		}
		let l = cbrt(0.4122214708 * rgb[0] + 0.5363325363 * rgb[1] + 0.0514459929 * rgb[2])
		let m = cbrt(0.2119034982 * rgb[0] + 0.6806995451 * rgb[1] + 0.1073969566 * rgb[2])
		let s = cbrt(0.0883024619 * rgb[0] + 0.2817188376 * rgb[1] + 0.6299787005 * rgb[2])
		return (
			0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
			1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
			0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
		)
	}

	static func lch(_ color: RGBA) -> (Double, Double, Double) {
		let (l, a, b) = lab(color)
		let hue = atan2(b, a) * 180 / .pi
		return (l, (a * a + b * b).squareRoot(), hue < 0 ? hue + 360 : hue)
	}

	/// OKLab distance, times 100.
	static func distance(_ a: RGBA, _ b: RGBA, _ vision: Vision) -> Double {
		let (l1, a1, b1) = lab(a, vision)
		let (l2, a2, b2) = lab(b, vision)
		return 100 * ((l1 - l2) * (l1 - l2) + (a1 - a2) * (a1 - a2) + (b1 - b2) * (b1 - b2)).squareRoot()
	}
}
