import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The lesson on the real core: every way through the story, forward and back.
@MainActor
@Suite(.serialized)
struct BudgetLessonTests {
	private func begun() async throws -> BudgetLesson {
		let lesson = BudgetLesson()
		await lesson.begin()
		try #require(!lesson.isUnavailable)
		return lesson
	}

	@Test func theFirstPaycheckArrivesWithRentAlreadyAssigned() async throws {
		let lesson = try await begun()
		let board = try #require(lesson.board)
		#expect(board.checking == BudgetLesson.paycheck)
		#expect(board.available(.rent) == BudgetLesson.rent)
		#expect(board.toBudget == BudgetLesson.paycheck - BudgetLesson.rent)
		#expect(lesson.choice == nil && lesson.changed.isEmpty)
		await lesson.close()
	}

	/// Whatever was chosen: money in envelopes plus To Budget is the money in the
	/// account, every option can really pay for what it says it pays for, and going
	/// back leaves each step's board as it was. What follows depends only on the
	/// step and its board, so paths that meet at the same board are walked on from once.
	/// Everything the lesson can say goes to target/lesson-script.txt, for the writer and the Finance review to read.
	@Test func everyPathThroughTheStoryAddsUp() async throws {
		let lesson = try await begun()
		let money = MoneyFormat(locale: Locale(identifier: "en_US"))
		var said: [BudgetLesson.Step: Set<String>] = [:]
		var walked: [BudgetLesson.Step: [(start: LessonBoard, endings: Int)]] = [:]
		func walk() async throws -> Int {
			let step = lesson.step
			let start = try #require(lesson.start)
			if let met = walked[step]?.first(where: { $0.start == start }) { return met.endings }
			var endings = 0
			said[step, default: []].insert("  SITUATION  \(LessonWords.situation(step, start: start, money: money))")
			let kept = lesson.options.filter { $0 == lesson.choice }
			for choice in kept + lesson.options.filter({ !kept.contains($0) }) {
				await lesson.pick(choice)
				let board = try #require(lesson.board)
				let path = "\(lesson.choices.sorted { $0.key.rawValue < $1.key.rawValue }.map(\.value.rawValue))"
				#expect(lesson.start == start, "\(path) starts where the step did")
				let scene = try #require(lesson.scene)
				#expect(scene.start == start && scene.end == board, "\(path)")
				checkSums(of: scene, on: path)
				said[step, default: []].insert("  \(choice.rawValue)  \(LessonWords.consequence(choice, scene: scene, money: money))")
				#expect(board.rows.reduce(board.toBudget) { $0 + $1.available } == board.checking, "\(path)")
				#expect(board.available(.savings) >= 0 && board.available(.fun) >= 0, "\(path) never takes more than an envelope holds")
				switch choice {
				case .untilPayday, .spread, .savingsFirst: #expect(board.toBudget == 0, "\(path)")
				case .billFromSavings, .billFromGroceries: #expect(board.available(.utilities) == 0, "\(path)")
				case .billLeft: #expect(board.available(.utilities) < 0, "\(path)")
				case .groceriesFromFun, .groceriesFromSavings: #expect(board.available(.groceries) == 0, "\(path)")
				case .groceriesLeft: #expect(board.available(.groceries) == -BudgetLesson.groceriesOver, "\(path)")
				case .nextRent: #expect(board.toBudget == 0 && board.available(.rent) == BudgetLesson.rent, "\(path)")
				case .halfRent: #expect(board.toBudget == 0 && board.rows.allSatisfy { $0.available >= 0 }, "\(path)")
				case .onlyMay: #expect(board.toBudget > 0 && board.rows.allSatisfy { $0.available >= 0 }, "\(path)")
				case .repairFromSavings, .repairFromEveryday: #expect(board.available(.car) == 0, "\(path)")
				case .repairFromToBudget: #expect(board.available(.car) == 0 && board.toBudget > 0 && board.toBudget < start.toBudget, "\(path)")
				case .repairLeft: #expect(board.available(.car) < 0 && start.toBudget == 0, "\(path)")
				case .keepLeftovers: #expect(board == start, "\(path)")
				case .sweepLeftovers: #expect(board.available(.savings) > start.available(.savings), "\(path)")
				}
				if lesson.isLastStep {
					endings += 1
				} else {
					let end = board
					await lesson.next()
					try #require(lesson.step.rawValue == step.rawValue + 1)
					if lesson.step == .monthEnd {
						let short = min(0, end.available(.car))
						#expect(lesson.board?.toBudget == end.toBudget + short, "\(path): what's left short comes out of June")
						#expect(lesson.board?.rows.allSatisfy { $0.available >= 0 } == true, "\(path)")
					}
					endings += try await walk()
					await lesson.back()
					#expect(lesson.board == end && lesson.start == start && lesson.choice == choice, "\(path) comes back as it was")
				}
			}
			walked[step, default: []].append((start, endings))
			return endings
		}
		#expect(try await walk() == 486)
		let script = BudgetLesson.Step.allCases.map { step in
			(["\(LessonWords.headline(step))"] + (said[step] ?? []).sorted() + ["  IDEA  \(LessonWords.idea(step))"]).joined(separator: "\n")
		}
		let target = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../../target", directoryHint: .isDirectory).standardizedFileURL
		try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
		try Data(script.joined(separator: "\n\n").utf8).write(to: target.appending(path: "lesson-script.txt"))
		await lesson.close()
	}

	/// The core's differences against the test's own.
	private func checkSums(of scene: LessonScene, on path: String) {
		let (start, end) = (scene.start, scene.end)
		for envelope in LessonEnvelope.allCases {
			#expect(scene.taken(from: envelope) == start.available(envelope) - end.available(envelope), "\(path)")
			#expect(end.short(envelope) == max(0, -end.available(envelope)), "\(path)")
		}
		#expect(scene.addedToSavings == end.available(.savings) - start.available(.savings), "\(path)")
		#expect(scene.takenFromToBudget == start.toBudget - end.toBudget, "\(path)")
		#expect(scene.leftoversMoved == scene.taken(from: .groceries) + scene.taken(from: .fun), "\(path)")
		#expect(end.toBudgetShort == max(0, -end.toBudget), "\(path)")
		#expect(end.totalShort == end.rows.reduce(0) { $0 + max(0, -$1.available) }, "\(path)")
		#expect(end.neededForBill == BudgetLesson.electricBill - end.available(.utilities), "\(path)")
		#expect(end.neededForRepair == BudgetLesson.carRepair - end.available(.car), "\(path)")
		#expect(end.neededForRent == BudgetLesson.rent - end.available(.rent), "\(path)")
		#expect(end.toBudgetUnderRent == BudgetLesson.rent - end.toBudget, "\(path)")
	}

	@Test func droppingThePaycheckOnEachEnvelopeIsTheSpreadChoice() async throws {
		let lesson = try await begun()
		#expect(!lesson.accepts(.rent), "rent has its money already")
		for envelope in [LessonEnvelope.savings, .groceries, .car, .fun] {
			await lesson.place(into: envelope)
			#expect(lesson.choice == nil && !lesson.accepts(envelope))
		}
		#expect(lesson.board?.toBudget == 4_000)
		await lesson.place(into: .utilities)
		#expect(lesson.choice == .spread)
		let dropped = lesson.board
		await lesson.pick(.savingsFirst)
		await lesson.pick(.spread)
		#expect(lesson.board == dropped)
		await lesson.close()
	}

	@Test func aPickAfterAFewDropsStartsFromThePaycheckAgain() async throws {
		let lesson = try await begun()
		await lesson.place(into: .savings)
		await lesson.pick(.untilPayday)
		#expect(lesson.board?.available(.savings) == 14_000)
		#expect(lesson.board?.toBudget == 0)
		await lesson.close()
	}

	@Test func aChoiceChangedOnTheWayBackCarriesForward() async throws {
		let lesson = try await begun()
		await lesson.pick(.untilPayday)
		await lesson.next()
		await lesson.pick(.billFromSavings)
		await lesson.back()
		await lesson.pick(.savingsFirst)
		await lesson.next()
		#expect(lesson.choice == .billFromSavings, "the later choice is still made")
		#expect(lesson.board?.available(.savings) == 26_000 - BudgetLesson.electricBill)
		await lesson.close()
	}

	/// Leaving the repair short isn't offered once money is waiting in To Budget, so an earlier pick of it is dropped.
	@Test func aChoiceThatIsNoLongerOfferedIsForgotten() async throws {
		let lesson = try await begun()
		for choice in [BudgetLesson.Choice.untilPayday, .billFromSavings, .groceriesFromFun, .halfRent] {
			await lesson.pick(choice)
			await lesson.next()
		}
		await lesson.pick(.repairLeft)
		await lesson.back()
		await lesson.pick(.onlyMay)
		await lesson.next()
		#expect(lesson.choice == nil && lesson.board == lesson.start)
		#expect(lesson.options.contains(.repairFromToBudget) && !lesson.options.contains(.repairLeft))
		await lesson.close()
	}

	/// Two clicks in a row: the second plays from the step's start, not from the first.
	@Test func theLastOfTwoQuickPicksWins() async throws {
		let lesson = try await begun()
		async let first: Void = lesson.pick(.untilPayday)
		async let second: Void = lesson.pick(.savingsFirst)
		_ = await (first, second)
		let board = try #require(lesson.board)
		#expect(board.toBudget == 0 && board.checking == BudgetLesson.paycheck)
		await lesson.close()
	}
}
