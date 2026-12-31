import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// A window flipping between writable and read-only at random while writes and
/// inbox passes are held, released, and queued, then left in one state: sharing
/// has to end up matching that state, whatever order the work finished in.
@MainActor
@Suite(.timeLimit(.minutes(3)))
struct BridgeFlipStormTests {
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-storm-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let suite = TestDefaults.suite("veritas-bridge-storm")

	func presenceIsFree(_ folder: URL) -> Bool {
		(try? holdBridgePresence(folder: folder.path(percentEncoded: false))) != nil
	}

	func exists(_ url: URL) -> Bool {
		FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
	}

	@Test(arguments: 0..<24)
	func aFlipStormEndsInAStateThatMatchesTheWindow(seed: Int) async throws {
		let session = CoreLikeHeldSession()
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer {
			session.writeGate.open()
			session.ingestGate.open()
			try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
			defaults.removePersistentDomain(forName: suite)
		}
		let window = StormWindow(session: session, root: root, defaults: defaults)
		let model = window.model
		defer { model.stop() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		var dice = SplitMix(state: UInt64(seed) &* 7919 &+ 1)
		var log: [String] = []
		var dropped = 0
		for _ in 0..<40 {
			switch dice.next(7) {
			case 0, 1:
				window.flip(to: !window.writable)
				log.append(window.writable ? "W" : "RO")
			case 2:
				session.holdWrite.toggle()
				log.append("hw\(session.holdWrite ? 1 : 0)")
			case 3:
				session.holdIngest.toggle()
				log.append("hi\(session.holdIngest ? 1 : 0)")
			case 4:
				model.noteChange()
				log.append("n")
			case 5:
				dropped += 1
				try? Data("{}".utf8).write(to: folder.appending(path: "inbox/p\(dropped).json"))
				Task { await model.takeInInbox() }
				log.append("i")
			default:
				break
			}
			try? await Task.sleep(for: .milliseconds(dice.next(12)))
		}
		session.holdWrite = false
		session.holdIngest = false
		let finalWritable = dice.next(2) == 0
		window.flip(to: finalWritable)
		log.append("final:\(finalWritable ? "W" : "RO")")
		let trace = log.joined(separator: " ")
		defer { #expect(!session.ingestsOverlapped, "seed \(seed): two inbox passes at once: \(trace)") }

		if finalWritable {
			await eventually { model.isEngaged && model.problem == nil && exists(folder.appending(path: "ai-view.sqlite")) }
			try? await Task.sleep(for: .milliseconds(150))
			#expect(model.isEngaged, "seed \(seed): \(trace) problem=\(String(describing: model.problem))")
			#expect(model.problem == nil, "seed \(seed): \(trace) problem=\(String(describing: model.problem))")
			#expect(!presenceIsFree(folder), "seed \(seed): sharing without the lock: \(trace)")
			#expect(exists(folder.appending(path: "ai-view.sqlite")), "seed \(seed): \(trace)")
			try? Data("{}".utf8).write(to: folder.appending(path: "inbox/last.json"))
			await eventually { !exists(folder.appending(path: "inbox/last.json")) }
			#expect(!exists(folder.appending(path: "inbox/last.json")), "seed \(seed): the inbox is watched: \(trace)")
		} else {
			await eventually { !model.isEngaged && presenceIsFree(folder) && !session.writing && !session.ingesting }
			try? await Task.sleep(for: .milliseconds(200))
			let written = session.written
			let ingested = session.ingested
			model.noteChange()
			try? Data("{}".utf8).write(to: folder.appending(path: "inbox/last.json"))
			try? await Task.sleep(for: .milliseconds(250))
			#expect(model.isOn, "seed \(seed): \(trace)")
			#expect(!model.isEngaged, "seed \(seed): \(trace)")
			#expect(model.problem == "AI apps can't use this budget while it's read-only.", "seed \(seed): \(trace) problem=\(String(describing: model.problem))")
			#expect(presenceIsFree(folder), "seed \(seed): \(trace)")
			#expect(!exists(folder.appending(path: "ai-view.sqlite")), "seed \(seed): a read-only window left a view: \(trace)")
			#expect(session.written == written && session.ingested == ingested, "seed \(seed): worked while read-only: \(trace)")
		}
	}
}

private struct SplitMix {
	var state: UInt64

	mutating func next(_ bound: Int) -> Int {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		return Int((z ^ (z >> 31)) % UInt64(bound))
	}
}

/// A window whose read-only state flips the way `WorkspaceModel.readOnly`'s
/// `didSet` tells the bridge.
@MainActor
private final class StormWindow {
	var writable = true
	let model: BridgeModel

	init(session: any BudgetSession, root: URL, defaults: UserDefaults) {
		var box: StormWindow?
		model = BridgeModel(session: session, root: root, defaults: defaults, debounce: .milliseconds(15), inboxPoll: .milliseconds(40), isWritable: { box?.writable ?? false })
		box = self
	}

	func flip(to writable: Bool) {
		guard writable != self.writable else { return }
		self.writable = writable
		let model = model
		Task { writable ? await model.becameWritable() : await model.becameReadOnly() }
	}
}
