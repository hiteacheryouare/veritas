import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// GOAL-12.4's confirm, as TurnIntoEnvelopeSheet joins its lines.
@MainActor
struct TurnIntoEnvelopeConfirmTests {
	let target = MoneyFormat().currency(300_000)

	func offer(group: String?, reached: Int32? = nil, noteRemoved: Bool = false, noteStays: Bool = false) -> EnvelopeOffer {
		EnvelopeOffer(name: "Hawaii trip", refusal: nil, target: 300_000, groupName: group, reachedYear: reached, noteRemoved: noteRemoved, noteStays: noteStays)
	}

	func lines(_ offer: EnvelopeOffer) -> [String] {
		TurnIntoEnvelopeSheet.lines(offer, target: target)
	}

	@Test func aGoalWithARecordNamesTheGroupItMovesBackTo() {
		#expect(lines(offer(group: "Travel")) == ["Hawaii trip moves back to Travel as an envelope, without its $3,000.00 target or its monthly suggestion."])
	}

	@Test func aGoalMadeWithNewGoalSaysItStopsBeingAGoalAndNamesNoGroup() {
		let words = lines(offer(group: nil))
		#expect(words == ["Hawaii trip stops being a goal and loses its $3,000.00 target and its monthly suggestion."])
		#expect(!words[0].contains("moves back"))
	}

	@Test func aReachedGoalWhoseNoteLosesItsLineJoinsBothIntoOneSentence() {
		#expect(lines(offer(group: "Travel", reached: 2026, noteRemoved: true)) == [
			"Hawaii trip moves back to Travel as an envelope, without its $3,000.00 target or its monthly suggestion.",
			"Wrapped no longer counts it as reached in 2026, and its note loses the #goal line.",
		])
	}

	@Test func aNoteLineAloneStartsItsOwnSentence() {
		#expect(lines(offer(group: nil, noteStays: true))[1] == "Its note keeps the #goal line.")
		#expect(lines(offer(group: nil, noteRemoved: true))[1] == "Its note loses the #goal line.")
		#expect(lines(offer(group: nil, reached: 2027))[1] == "Wrapped no longer counts it as reached in 2027.")
	}

	@Test func everyCombinationReadsAsAtMostTwoWholeSentences() {
		for group in [nil, "Travel"] as [String?] {
			for reached in [nil, 2026] as [Int32?] {
				for (removed, stays) in [(false, false), (true, false), (false, true)] {
					let words = lines(offer(group: group, reached: reached, noteRemoved: removed, noteStays: stays))
					let label = "group \(group ?? "none"), reached \(reached.map(String.init) ?? "none"), removed \(removed), stays \(stays)"
					#expect((1...2).contains(words.count), "\(label)")
					for line in words {
						#expect(line.first?.isUppercase == true, "\(label): \(line)")
						#expect(line.hasSuffix("."), "\(label): \(line)")
						#expect(!line.contains(".."), "\(label): \(line)")
						#expect(!line.contains("2,026"), "\(label): \(line)")
					}
					#expect(words.count == 2 || (reached == nil && !removed && !stays), "\(label)")
				}
			}
		}
	}
}
