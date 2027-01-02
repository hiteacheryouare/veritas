import Foundation
import VeritasCore

/// What a person writes and arranges in a budget that isn't a figure: the
/// statement packet of each statement year, and the sidebar's pins in order.
public struct PacketsAndPins: Equatable, Sendable {
	public var packets: [Int: StatementPacket]
	public var pins: [Pin]
	/// The years whose packet a newer Veritas wrote in a way this one can't read. Nothing here writes over them.
	public private(set) var unreadPackets: Set<Int> = []
	/// Pins this version can't read, which go back into the budget as they came.
	public internal(set) var otherPins: [String] = []

	/// As the core keeps them.
	var allPins: [String] { pins.map(\.rawValue) + otherPins }

	public init(packets: [Int: StatementPacket] = [:], pins: [Pin] = []) {
		self.packets = packets
		self.pins = pins
	}

	/// As the core keeps them.
	public init(packets: StatementPackets, pins: [String]) {
		self.init()
		for row in packets.packets { self.packets[Int(row.year)] = StatementPacket(row.packet) }
		unreadPackets = Set(packets.unread.map(Int.init))
		self.pins = pins.compactMap(Pin.init(rawValue:))
		otherPins = pins.filter { Pin(rawValue: $0) == nil }
	}

	public var isEmpty: Bool { packets.isEmpty && pins.isEmpty }

	/// Adds what another Mac kept for the same budget. Nothing here is replaced.
	public mutating func add(_ other: PacketsAndPins) {
		packets.merge(other.packets.filter { !unreadPackets.contains($0.key) }) { $0.adding($1) }
		pins += other.pins.filter { !pins.contains($0) }
	}
}

extension StatementPacket {
	init(_ stored: StoredPacket) {
		self.init(
			pages: stored.pages.map { PacketPage(id: $0.id, content: PacketPage.Content($0.content)) },
			notes: Dictionary(stored.notes.map { (StatementKind($0.statement).rawValue, $0.text) }) { $1 }
		)
	}

	/// As the core keeps it. Notes go in the statements' own order, so the same packet is always the same.
	var stored: StoredPacket {
		StoredPacket(
			pages: pages.map { StoredPage(id: $0.id, content: $0.content.stored) },
			notes: Self.standard().statements.compactMap { kind in
				notes[kind.rawValue].map { StoredNote(statement: kind.stored, text: $0) }
			}
		)
	}

	/// This packet with the pages and notes only `other` has. The four statements
	/// hold no text and are one click to add, so this packet's choice of them stays.
	/// A page or note `other` only wrote more on takes the place of the shorter one.
	func adding(_ other: StatementPacket) -> StatementPacket {
		var packet = self
		for page in other.pages where !pages.contains(where: { $0.content == page.content }) {
			if let index = packet.pages.firstIndex(where: { $0.id == page.id && $0.isPreface == page.isPreface }), let text = page.text, let own = packet.pages[index].text, text.contains(own) {
				packet.pages[index].content = page.content
				continue
			}
			switch page.content {
			case .statement: continue
			case .preface where packet.hasPreface:
				guard let text = page.text, !text.isEmpty else { continue }
				let kept = PacketPage.Content.custom(title: page.title, text: text)
				if !packet.pages.contains(where: { $0.content == kept }) { packet.pages.append(PacketPage(id: packet.freeID(page.id), content: kept)) }
			case .preface: packet.pages.insert(PacketPage(id: packet.freeID(page.id), content: page.content), at: 0)
			default: packet.pages.append(PacketPage(id: packet.freeID(page.id), content: page.content))
			}
		}
		for (statement, note) in other.notes {
			let own = notes[statement] ?? ""
			if note.contains(own) || own.isEmpty {
				packet.notes[statement] = note
			} else if !own.contains(note) {
				packet.notes[statement] = "\(own)\n\n\(note)"
			}
		}
		return packet
	}
}

private extension StatementKind {
	init(_ stored: PacketStatement) {
		switch stored {
		case .incomeStatement: self = .incomeStatement
		case .ownersEquity: self = .ownersEquity
		case .balanceSheet: self = .balanceSheet
		case .cashFlow: self = .cashFlow
		}
	}

	var stored: PacketStatement {
		switch self {
		case .incomeStatement: .incomeStatement
		case .ownersEquity: .ownersEquity
		case .balanceSheet: .balanceSheet
		case .cashFlow: .cashFlow
		}
	}
}

private extension PacketPage.Content {
	init(_ stored: StoredPageContent) {
		switch stored {
		case .preface(let text): self = .preface(text: text)
		case .statement(let statement): self = .statement(StatementKind(statement))
		case .custom(let title, let text): self = .custom(title: title, text: text)
		case .dashboardCard(let card, let title): self = .chart(.dashboardCard(id: card, title: title))
		case .sankey: self = .chart(.sankey)
		}
	}

	var stored: StoredPageContent {
		switch self {
		case .preface(let text): .preface(text: text)
		case .statement(let kind): .statement(statement: kind.stored)
		case .custom(let title, let text): .custom(title: title, text: text)
		case .chart(.dashboardCard(let id, let title)): .dashboardCard(card: id, title: title)
		case .chart(.sankey): .sankey
		}
	}
}

private extension PacketPage {
	var isPreface: Bool { if case .preface = content { true } else { false } }
}

private extension StatementPacket {
	/// `id`, or one made from it when a page here has it, so adding the same packet always gives the same pages.
	func freeID(_ id: String) -> String {
		pages.contains { $0.id == id } ? freeID("\(id)+") : id
	}
}

extension LocalBudgetSettings {
	func packetsAndPins(for budget: URL) -> PacketsAndPins {
		PacketsAndPins(packets: statementPackets(for: budget), pins: pins(for: budget))
	}

	func keep(_ kept: PacketsAndPins, for budget: URL) {
		for (year, packet) in kept.packets { setStatementPacket(packet, for: budget, year: year) }
		if !kept.pins.isEmpty { setPins(kept.pins, for: budget) }
	}

	func forget(_ kept: PacketsAndPins, for budget: URL) {
		for year in kept.packets.keys { setStatementPacket(nil, for: budget, year: year) }
		if !kept.pins.isEmpty { setPins([], for: budget) }
	}
}

/// A packet or the pins as this window shows them, until the budget has them too.
struct UnwrittenChange {
	enum Part: Hashable {
		case packet(year: Int)
		case pins
	}

	enum Value {
		case packet(StatementPacket, year: Int, visit: UUID)
		case pins([Pin])
	}

	var value: Value
	let revision: Int
	/// What it changed: anything else in the budget by now came from elsewhere.
	var base: PacketsAndPins
	var isQueued = false

	var part: Part { value.part }
}

extension UnwrittenChange.Value {
	var part: UnwrittenChange.Part {
		switch self {
		case .packet(_, let year, _): .packet(year: year)
		case .pins: .pins
		}
	}

	/// This change made to `kept` instead of `base`, which keeps what came from elsewhere since.
	func moved(from base: PacketsAndPins, to kept: PacketsAndPins) -> Self {
		switch self {
		case .packet(let packet, let year, let visit):
			guard let now = kept.packets[year], now != base.packets[year] else { return self }
			return .packet(now.adding(packet), year: year, visit: visit)
		case .pins(let pins):
			let before = Set(base.pins)
			let gone = before.subtracting(kept.pins)
			let added = kept.pins.filter { !before.contains($0) && !pins.contains($0) }
			return .pins(pins.filter { !gone.contains($0) } + added)
		}
	}
}

extension PacketsAndPins {
	func has(_ value: UnwrittenChange.Value) -> Bool {
		switch value {
		case .packet(let packet, let year, _): packets[year] == packet
		case .pins(let pins): self.pins == pins
		}
	}

	mutating func set(_ value: UnwrittenChange.Value) {
		switch value {
		case .packet(let packet, let year, _): packets[year] = packet
		case .pins(let pins): self.pins = pins
		}
	}
}

/// What this Mac kept that opening the budget moved into it, and the name of that step.
struct MovedFromThisMac {
	let kept: PacketsAndPins
	let undoName: String
	var isUndone = false
}

/// Which packets and pins moved from this Mac into the budget's file, and the last save made before they did.
/// A version of the file with no later save from here never had them.
public struct MovedIntoFile: Codable, Hashable, Sendable {
	public var years: Set<Int>
	public var pins: Set<Pin>
	/// The last save when they moved, and the one being written then, if any.
	public var generations: Set<String>

	public init(years: Set<Int> = [], pins: Set<Pin> = [], generations: Set<String> = []) {
		self.years = years
		self.pins = pins
		self.generations = generations
	}

	public var isEmpty: Bool { years.isEmpty && pins.isEmpty }
}

private extension LocalBudgetSettings {
	func noteMoved(_ kept: PacketsAndPins, after generations: Set<String>, for budget: URL) {
		let earlier = movedIntoFile(for: budget)
		setMovedIntoFile(
			MovedIntoFile(
				years: (earlier?.years ?? []).union(kept.packets.keys), pins: (earlier?.pins ?? []).union(kept.pins),
				generations: generations.isEmpty ? earlier?.generations ?? [] : generations
			), for: budget
		)
	}

	func noteMovedBack(_ kept: PacketsAndPins, for budget: URL) {
		guard var moved = movedIntoFile(for: budget) else { return }
		moved.years.subtract(kept.packets.keys)
		moved.pins.subtract(kept.pins)
		setMovedIntoFile(moved, for: budget)
	}
}

extension WorkspaceModel {
	/// The packet laid out for a statement year in this budget.
	public func statementPacket(year: Int) -> StatementPacket? {
		packets[year]
	}

	/// Shows a change to a packet or the pins. It counts as unwritten until `write` has it in the budget.
	func show(_ value: UnwrittenChange.Value) {
		keptRevision += 1
		var change = UnwrittenChange(value: value, revision: keptRevision, base: lastRead)
		if let earlier = unwritten[change.part] { change.base = earlier.base }
		unwritten[change.part] = change
		lastShown[change.part] = keptRevision
		switch value {
		case .packet(let packet, let year, _): packets[year] = packet
		case .pins(let shown): pins = shown
		}
	}

	/// Writes what's shown, after every write asked for before it.
	@discardableResult
	func write(_ part: UnwrittenChange.Part) -> Task<Void, Never>? {
		guard let change = unwritten[part], !change.isQueued else { return keptWrite }
		unwritten[part]?.isQueued = true
		return afterKeptWrites { await $0.write(change) }
	}

	func afterKeptWrites(_ work: @escaping @MainActor (WorkspaceModel) async -> Void) -> Task<Void, Never> {
		let (earlier, budget) = (keptWrite, openBudget)
		let task = Task { [weak self] in
			await earlier?.value
			guard let self, openBudget == budget else { return }
			await work(self)
		}
		keptWrite = task
		return task
	}

	private func write(_ change: UnwrittenChange) async {
		let result = await writeOnSettledSession(change)
		keptRevision += 1
		let isLatest = unwritten[change.part]?.revision == change.revision
		switch result {
		case .done:
			lastRead.set(change.value)
			if isLatest { unwritten[change.part] = nil } else { unwritten[change.part]?.base.set(change.value) }
			if case .packet(_, _, let visit) = change.value { lastSavedVisit = visit }
		case .noBudget:
			if isLatest { unwritten[change.part]?.isQueued = false }
		case .failed(let error, let saved):
			guard isLatest else { break }
			let base = unwritten[change.part]?.base ?? change.base
			unwritten[change.part]?.isQueued = false
			if isFinishingKeptWrites { break }
			// A pin is one click, so the sidebar goes back to what the budget has. Text stays.
			if change.part == .pins { unwritten[.pins] = nil }
			present(error, saved: saved, retry: ifStillOpen { model in
				if change.part == .pins, model.lastShown[.pins] == change.revision { model.show(change.value.moved(from: base, to: model.lastRead)) }
				await model.write(change.part)?.value
			})
		}
		await readPacketsAndPinsAgain()
	}

	/// A reload closes one session and opens the next, so a write that met it goes to the new one.
	private func writeOnSettledSession(_ change: UnwrittenChange) async -> CommandResult {
		await reloadSettled()
		let first = session
		let answer = await writeNow(change)
		await reloadSettled()
		guard case .failed = answer, session !== first else { return answer }
		return await writeNow(change)
	}

	private func writeNow(_ change: UnwrittenChange) async -> CommandResult {
		// What this Mac keeps shows with it, so it goes in first as its own step. Undoing this change then leaves it there.
		await moveNow(quietly: true)
		guard let session else { return .noBudget }
		var kept: PacketsAndPins
		do {
			kept = try await session.packetsAndPins()
		} catch {
			return .failed(error, saved: false)
		}
		// The write before this one, or a read, may have moved what it's made on since it was queued.
		let current = unwritten[change.part] ?? change
		let asked = current.revision == change.revision ? current.value : change.value
		let value = asked.moved(from: current.base, to: kept)
		writing = (asked, value)
		defer { writing = nil }
		switch value {
		case .packet(let packet, let year, let visit):
			guard !kept.unreadPackets.contains(year) else { return .noBudget }
			return await run(.setStatementPacket(year: Int32(year), packet: packet.stored, isContinuing: lastSavedVisit == visit))
		case .pins(let pins):
			kept.pins = pins
			return await run(.setPins(pins: kept.allPins))
		}
	}

	/// Everything typed in the packet sheet or pinned has been written, or tried, once this returns.
	/// The budget is closing, so a failure is kept by `keepUnwrittenOnThisMac` and not shown over the next one.
	func finishKeptWrites() async {
		isFinishingKeptWrites = true
		defer { isFinishingKeptWrites = false }
		for part in unwritten.keys { write(part) }
		var last: Task<Void, Never>?
		while keptWrite != last {
			last = keptWrite
			await last?.value
		}
	}

	/// What couldn't be written moves into the budget the next time it opens here.
	func keepUnwrittenOnThisMac(for budget: URL?) {
		defer { unwritten = [:] }
		guard let budget else { return }
		for change in unwritten.values {
			switch change.value {
			case .packet(let packet, let year, _): localSettings.setStatementPacket(packet, for: budget, year: year)
			case .pins(let pins): localSettings.setPins(pins, for: budget)
			}
		}
	}

	/// Shows what the budget has, with what this Mac still keeps for it and what isn't written yet.
	func readPacketsAndPins(of session: any BudgetSession) async throws {
		var kept: PacketsAndPins
		var revision: Int
		repeat {
			revision = keptRevision
			kept = try await session.packetsAndPins()
			guard self.session === session else { return }
		} while revision != keptRevision
		if let settingsDocument { kept.add(localSettings.packetsAndPins(for: settingsDocument)) }
		lastRead = kept
		for (part, change) in unwritten {
			// The window's own write may be in the budget before its answer is back.
			let base = writing.flatMap { writing in
				guard writing.asked.part == part, kept.has(writing.written) else { return nil }
				var base = change.base
				base.set(writing.asked)
				return base
			} ?? change.base
			unwritten[part]?.value = change.value.moved(from: base, to: lastRead)
			unwritten[part]?.base = lastRead
		}
		for change in unwritten.values { kept.set(change.value) }
		if kept.pins != pins { pins = kept.pins }
		if kept.packets != packets { packets = kept.packets }
		if kept.unreadPackets != unreadPackets { unreadPackets = kept.unreadPackets }
	}

	private func readPacketsAndPinsAgain() async {
		guard let session else { return }
		try? await readPacketsAndPins(of: session)
	}

	/// Packets and pins used to be kept on each Mac. Moves this Mac's into the
	/// budget as one undo step, and leaves them where they are if that fails.
	/// A conflict is settled first: the version they moved into could be the one set aside.
	func movePacketsAndPinsIntoFile() async {
		await afterKeptWrites { await $0.moveNow() }.value
	}

	private func moveNow(quietly: Bool = false) async {
		guard conflict == nil else { return await rememberEarlierMove() }
		guard readOnly == nil, let session, let settingsDocument else { return }
		var here = localSettings.packetsAndPins(for: settingsDocument)
		guard !here.isEmpty else { return }
		let again = ifStillOpen { await $0.movePacketsAndPinsIntoFile() }
		do {
			let inFile = try await session.packetsAndPins()
			here.packets = here.packets.filter { !inFile.unreadPackets.contains($0.key) }
			var kept = inFile
			kept.add(here)
			if kept != inFile {
				let moving = kept.packets.filter { inFile.packets[$0.key] != $0.value }
				let command = Command.moveIntoFile(
					packets: moving.sorted { $0.key < $1.key }.map { YearPacket(year: Int32($0.key), packet: $0.value.stored) },
					pins: kept.allPins
				)
				movedFromThisMac = MovedFromThisMac(kept: here, undoName: try undoName(command: command, transferPayeeIds: []))
				switch await run(command) {
				case .done: localSettings.noteMoved(here, after: await session.savedGenerations(), for: settingsDocument)
				case .noBudget: return movedFromThisMac = nil
				case .failed(let error, let saved):
					movedFromThisMac = nil
					if !quietly { present(error, saved: saved, retry: again) }
					return
				}
			} else {
				localSettings.noteMoved(here, after: await savesOfEarlierMove(in: session), for: settingsDocument)
			}
			localSettings.forget(here, for: settingsDocument)
			await readPacketsAndPinsAgain()
		} catch {
			if !quietly { present(error, retry: again) }
		}
	}

	/// This Mac keeps them while a conflict waits for an answer. When the version open here has them too, they
	/// moved on an earlier visit, and go on as they are changed here.
	private func rememberEarlierMove() async {
		guard let session, let settingsDocument else { return }
		var here = localSettings.packetsAndPins(for: settingsDocument)
		guard !here.isEmpty, let inFile = try? await session.packetsAndPins(), self.session === session else { return }
		here.packets = here.packets.filter { !inFile.unreadPackets.contains($0.key) }
		guard !here.isEmpty else { return }
		var kept = inFile
		kept.add(here)
		guard kept == inFile else { return }
		localSettings.noteMoved(here, after: await savesOfEarlierMove(in: session), for: settingsDocument)
		localSettings.forget(here, for: settingsDocument)
	}

	/// The saves on record when they moved, or for a move nobody recorded, the latest: it has them by now.
	private func savesOfEarlierMove(in session: any BudgetSession) async -> Set<String> {
		let recorded = settingsDocument.flatMap(localSettings.movedIntoFile)?.generations ?? []
		return recorded.isEmpty ? await session.savedGenerations() : recorded
	}

	/// Undoing the move takes them out of the budget, so this Mac keeps them again before they go.
	func undoStep(of session: any BudgetSession) async throws {
		guard let moved = movedFromThisMac, !moved.isUndone, let settingsDocument, try await session.overview().undoName == moved.undoName else {
			_ = try await session.undoStep()
			return
		}
		let before = commits.value
		func undone() {
			movedFromThisMac?.isUndone = true
			localSettings.noteMovedBack(moved.kept, for: settingsDocument)
		}
		localSettings.keep(moved.kept, for: settingsDocument)
		do {
			guard try await session.undoStep() == moved.undoName else { return localSettings.forget(moved.kept, for: settingsDocument) }
			undone()
		} catch {
			if commits.value == before {
				localSettings.forget(moved.kept, for: settingsDocument)
			} else {
				undone()
			}
			throw error
		}
	}

	/// The version they moved into is being set aside. They go on as they are now, without what was taken out since,
	/// unless the other version had them too: what it lacks was deleted there.
	@discardableResult
	func keepMovedOnThisMac() -> Bool {
		guard let settingsDocument, let moved = localSettings.movedIntoFile(for: settingsDocument), conflict?.otherHasSaves(after: moved.generations) != true else { return false }
		localSettings.keep(PacketsAndPins(packets: packets.filter { moved.years.contains($0.key) }, pins: pins.filter(moved.pins.contains)), for: settingsDocument)
		return true
	}

	/// Redoing the move is the move, so this Mac forgets them once the budget has them.
	func redoStep(of session: any BudgetSession) async throws {
		let (moved, budget) = (movedFromThisMac, settingsDocument)
		let redone = try await session.redoStep()
		guard let moved, let budget, let redone, redone == moved.undoName else { return }
		movedFromThisMac?.isUndone = false
		localSettings.noteMoved(moved.kept, after: await session.savedGenerations(), for: budget)
		localSettings.forget(moved.kept, for: budget)
	}
}
