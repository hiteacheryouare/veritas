import Foundation
import VeritasCore

/// What a person writes and arranges in a budget that isn't a figure: the
/// statement packet of each statement year, and the sidebar's pins in order.
public struct PacketsAndPins: Equatable, Sendable {
	public var packets: [Int: StatementPacket]
	public var pins: [Pin]

	public init(packets: [Int: StatementPacket] = [:], pins: [Pin] = []) {
		self.packets = packets
		self.pins = pins
	}

	/// As the core keeps them.
	public init(packets: [StatementPacketText], pins: [String]) {
		self.packets = Dictionary(
			packets.compactMap { row in StatementPacket(text: row.content).map { (Int(row.year), $0) } },
			uniquingKeysWith: { first, _ in first }
		)
		self.pins = pins.compactMap(Pin.init(rawValue:))
	}

	public var isEmpty: Bool { packets.isEmpty && pins.isEmpty }

	/// Adds what another Mac kept for the same budget. Nothing here is replaced.
	public mutating func add(_ other: PacketsAndPins) {
		packets.merge(other.packets) { $0.adding($1) }
		pins += other.pins.filter { !pins.contains($0) }
	}
}

extension StatementPacket {
	init?(text: String) {
		guard let packet = try? JSONDecoder().decode(StatementPacket.self, from: Data(text.utf8)) else { return nil }
		self = packet
	}

	/// Keys are sorted so the same packet is always the same text.
	var text: String {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
	}

	/// This packet with the pages and notes only `other` has. The four statements
	/// hold no text and are one click to add, so this packet's choice of them stays.
	func adding(_ other: StatementPacket) -> StatementPacket {
		var packet = self
		for page in other.pages where !pages.contains(where: { $0.content == page.content }) {
			switch page.content {
			case .statement: continue
			case .preface where packet.hasPreface:
				guard let text = page.text, !text.isEmpty else { continue }
				let kept = PacketPage.Content.custom(title: page.title, text: text)
				if !packet.pages.contains(where: { $0.content == kept }) { packet.pages.append(PacketPage(content: kept)) }
			case .preface: packet.pages.insert(PacketPage(content: page.content), at: 0)
			default: packet.pages.append(PacketPage(content: page.content))
			}
		}
		for (statement, note) in other.notes {
			let own = notes[statement] ?? ""
			if own.isEmpty {
				packet.notes[statement] = note
			} else if !own.contains(note) {
				packet.notes[statement] = "\(own)\n\n\(note)"
			}
		}
		return packet
	}
}

extension LocalBudgetSettings {
	func packetsAndPins(for budget: URL) -> PacketsAndPins {
		PacketsAndPins(packets: statementPackets(for: budget), pins: pins(for: budget))
	}

	func forgetPacketsAndPins(for budget: URL) {
		for year in statementPackets(for: budget).keys { setStatementPacket(nil, for: budget, year: year) }
		setPins([], for: budget)
	}
}

extension WorkspaceModel {
	/// The packet laid out for a statement year in this budget.
	public func statementPacket(year: Int) -> StatementPacket? {
		packets[year]
	}

	/// Pins and packets show as soon as they change, and are written one after
	/// another. Until the last is written, a refresh leaves what's shown alone.
	@discardableResult
	func write(_ command: Command) -> Task<Bool, Never> {
		let (earlier, session, document) = (keptWrite, session, overview?.document)
		keptWritesWaiting += 1
		let write = Task { [weak self] in
			_ = await earlier?.value
			guard let self else { return false }
			let isSameBudget = self.session === session || document.map(isOpen) == true
			let isWritten = isSameBudget ? await perform(command) : false
			keptWritesWaiting -= 1
			if !isWritten, keptWritesWaiting == 0 { await refresh() }
			return isWritten
		}
		keptWrite = write
		return write
	}

	/// Everything typed in the packet sheet or pinned is in the budget once this returns.
	func finishKeptWrites() async {
		await openPacket?.finish()
		_ = await keptWrite?.value
	}

	func readPacketsAndPins(of session: any BudgetSession) async throws {
		var kept = try await session.packetsAndPins()
		if readOnly != nil || conflict != nil, let settingsDocument { kept.add(localSettings.packetsAndPins(for: settingsDocument)) }
		guard keptWritesWaiting == 0, self.session === session else { return }
		if kept.pins != pins { pins = kept.pins }
		if kept.packets != packets { packets = kept.packets }
	}

	/// Packets and pins used to be kept on each Mac. Moves this Mac's into the
	/// budget as one undo step, and leaves them where they are if that fails.
	/// A conflict is settled first: the version they moved into could be the one set aside.
	func movePacketsAndPinsIntoFile() async {
		guard readOnly == nil, conflict == nil, let session, let settingsDocument else { return }
		let here = localSettings.packetsAndPins(for: settingsDocument)
		guard !here.isEmpty else { return }
		do {
			let inFile = try await session.packetsAndPins()
			var kept = inFile
			kept.add(here)
			let moving = kept.packets.filter { inFile.packets[$0.key] != $0.value }
			if kept != inFile {
				let command = Command.moveIntoFile(
					packets: moving.sorted { $0.key < $1.key }.map { StatementPacketText(year: Int32($0.key), content: $0.value.text) },
					pins: kept.pins.map(\.rawValue)
				)
				guard await perform(command) else { return }
			}
			localSettings.forgetPacketsAndPins(for: settingsDocument)
		} catch {
			present(error)
		}
	}
}
