import Testing
@testable import VeritasDesign

struct ConfettiBurstTests {
	@Test func aBurstHas150Pieces() {
		#expect(ConfettiBurst(seed: 1).pieces.count == 150)
	}

	@Test func theSameSeedMakesTheSameBurst() {
		#expect(ConfettiBurst(seed: 7).frames(at: 0.5) == ConfettiBurst(seed: 7).frames(at: 0.5))
		#expect(ConfettiBurst(seed: 7).frames(at: 0.5) != ConfettiBurst(seed: 8).frames(at: 0.5))
	}

	@Test func piecesRiseFirstThenFall() {
		let burst = ConfettiBurst(seed: 3)
		let early = burst.frames(at: 0.1)
		let late = burst.frames(at: 1.0)
		#expect(early.count == 150)
		#expect(early.filter { $0.y < 0 }.count > 90, "most pieces are above the origin soon after the burst")
		let earlyMean = early.map(\.y).reduce(0, +) / Double(early.count)
		let lateMean = late.map(\.y).reduce(0, +) / Double(late.count)
		#expect(lateMean > earlyMean, "gravity pulls them down")
	}

	@Test func theBurstFadesAndEndsWithinItsDuration() {
		let burst = ConfettiBurst(seed: 5)
		#expect(burst.frames(at: 0.5).allSatisfy { $0.opacity == 1 })
		let fading = burst.frames(at: 1.2)
		#expect(!fading.isEmpty && fading.allSatisfy { $0.opacity > 0 && $0.opacity < 1 })
		#expect(burst.frames(at: Motion.Duration.confetti).isEmpty)
		#expect(burst.frames(at: -1).isEmpty)
		#expect(burst.duration == 1.5)
	}

	@Test func everyPieceUsesATokenColor() {
		for piece in ConfettiBurst(seed: 9).pieces {
			#expect(ConfettiBurst.colors.indices.contains(piece.color))
		}
	}
}
