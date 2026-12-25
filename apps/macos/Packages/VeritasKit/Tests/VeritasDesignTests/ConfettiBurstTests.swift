import Testing
@testable import VeritasDesign

struct ConfettiBurstTests {
	@Test func aBurstIsSeventyPiecesOfPaper() {
		let burst = ConfettiBurst(seed: 1)
		#expect(burst.pieces.count == 70)
		#expect(burst.pieces.allSatisfy { $0.height > $0.width }, "every piece is a slip of paper, taller than it is wide")
	}

	@Test func theSameSeedMakesTheSameBurst() {
		#expect(ConfettiBurst(seed: 7).frames(at: 0.5) == ConfettiBurst(seed: 7).frames(at: 0.5))
		#expect(ConfettiBurst(seed: 7).frames(at: 0.5) != ConfettiBurst(seed: 8).frames(at: 0.5))
	}

	@Test func piecesRiseFirstThenFlutterDownNoFasterThanTheirTerminalSpeed() {
		let burst = ConfettiBurst(seed: 3)
		let early = burst.frames(at: 0.1)
		#expect(early.count == 70)
		#expect(early.filter { $0.y < 0 }.count > 60, "nearly every piece is above the origin soon after the burst")
		let late = burst.frames(at: 0.7)
		let later = burst.frames(at: 0.7 + 1.0 / 60)
		let mean = { (time: Double) in
			let frames = burst.frames(at: time)
			return frames.map(\.y).reduce(0, +) / Double(frames.count)
		}
		#expect(!burst.frames(at: 1.4).isEmpty)
		#expect(mean(1.4) > mean(1.0) && mean(1.0) > mean(0.6), "gravity pulls them down once the burst has spent itself")
		for (now, next) in zip(late, later) where now.piece == next.piece && next.y > now.y {
			#expect(next.y - now.y <= now.piece.terminalVelocity + 1e-9, "a falling piece flutters rather than drops")
		}
	}

	@Test func everyPieceFlipsAsItTurns() {
		let burst = ConfettiBurst(seed: 4)
		let flips = stride(from: 0.0, to: 1.0, by: 0.05).map { time in burst.frames(at: time).map(\.flip) }
		for piece in burst.pieces.indices {
			let seen = flips.compactMap { $0.indices.contains(piece) ? $0[piece] : nil }
			#expect(seen.contains { $0 > 0.5 } && seen.contains { $0 < -0.5 }, "piece \(piece) shows both faces")
		}
	}

	@Test func piecesFadeOneByOneAndAllAreGoneByTheEnd() {
		let burst = ConfettiBurst(seed: 5)
		#expect(burst.frames(at: 0.5).allSatisfy { $0.opacity == 1 })
		let fading = burst.frames(at: 1.0).map(\.opacity)
		#expect(Set(fading).count > 10, "pieces fade at their own pace, not on one frame")
		#expect(fading.contains(1) && fading.contains { $0 < 1 })
		#expect(burst.frames(at: Motion.Duration.confetti - 0.001).count < 70)
		#expect(burst.frames(at: Motion.Duration.confetti).isEmpty)
		#expect(burst.frames(at: -1).isEmpty)
		#expect(burst.duration == 1.5)
		#expect(burst.pieces.allSatisfy { $0.fadeStart + ConfettiBurst.fadeLength <= burst.duration + 1e-9 })
	}

	@Test func everyPieceUsesABrandColorAndNoChartColor() {
		#expect(ConfettiBurst.colors.count == ConfettiBurst.colorCount)
		let chart: [ColorToken] = [.chartSeries1, .chartSeries2, .chartSeries3, .chartSeries4, .chartSeries5, .chartSeries6]
		#expect(ConfettiBurst.colors.allSatisfy { !chart.contains($0) })
		for piece in ConfettiBurst(seed: 9).pieces {
			#expect(ConfettiBurst.colors.indices.contains(piece.color))
		}
	}
}
