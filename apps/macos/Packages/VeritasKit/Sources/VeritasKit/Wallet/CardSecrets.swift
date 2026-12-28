import Foundation
import Observation
import VeritasCore

extension CardDetailsError {
	/// What to say beside the field, or `nil` when there's only something to ask for or read again.
	var words: String? {
		switch self {
		case .Locked, .NoPassword, .NothingSaved: nil
		case .WrongPassword, .EmptyPassword: WalletFormWords.wrongPassword
		case .PasswordChanged: WalletFormWords.passwordChanged
		case .Damaged: WalletFormWords.detailDamaged
		case .PasswordDamaged: WalletFormWords.passwordDamaged
		case .PasswordTooShort: WalletFormWords.tooShort
		case .TooLong: WalletFormWords.tooLong
		case .Unsupported: WalletFormWords.newerVeritas
		case .System: WalletFormWords.noMemory
		case .Budget: nil
		}
	}

	/// No password can open these, so erasing them is the only way out here (WAL-6.5c).
	var needsErasing: Bool { self == .PasswordDamaged || self == .Unsupported }
}

/// The numbers and PINs on gift and transit cards, and the one password that opens them
/// (docs/finance/wallet.md, WAL-6.2 to WAL-6.5c). The core keeps them locked. This holds only what
/// is on screen, and lets go of it when they lock.
@MainActor
@Observable
public final class CardSecrets {
	public enum Dialog: String, Identifiable, Sendable {
		case set, enter, change
		public var id: Self { self }
	}

	public struct Problem: Equatable, Sendable {
		public let text: String
		public let offersErase: Bool
		/// It's about the password that opens them, not the new one being chosen.
		public let isAboutCurrent: Bool
	}

	public private(set) var hasPassword = false
	public private(set) var isUnlocked = false
	/// What a saved number or PIN couldn't be read for.
	public internal(set) var damaged: Set<Key> = []
	/// The password dialog over the page, or over the form that needs it.
	public private(set) var dialog: Dialog?
	public internal(set) var problem: Problem?
	/// The key is being worked out.
	public private(set) var isWorking = false
	private var saved: Set<Key> = []
	private var shown: [Key: String] = [:]

	public struct Key: Hashable, Sendable {
		let cardID: String
		let field: CardDetailField
	}

	@ObservationIgnored private weak var workspace: WorkspaceModel?
	@ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
	/// Something will be saved once there's a password, so a forgotten one is replaced right away.
	@ObservationIgnored private var isSaving = false
	@ObservationIgnored private var lockTimer: Task<Void, Never>?
	@ObservationIgnored private var generation = 0
	/// How often everything was hidden, so a read begun before that shows nothing after it.
	@ObservationIgnored private var locks = 0

	init() {}

	func attach(to workspace: WorkspaceModel) { self.workspace = workspace }

	private var session: (any BudgetSession)? { workspace?.session }

	// MARK: What is saved

	public func has(_ field: CardDetailField, on cardID: String) -> Bool { saved.contains(Key(cardID: cardID, field: field)) }
	public func isDamaged(_ field: CardDetailField, on cardID: String) -> Bool { damaged.contains(Key(cardID: cardID, field: field)) }
	/// How many cards have a number or a PIN, for what forgetting the password loses.
	public var cardCount: Int { Set(saved.map(\.cardID)).count }

	/// The digits while they're on screen.
	public func shown(_ field: CardDetailField, on cardID: String) -> String? { shown[Key(cardID: cardID, field: field)] }

	/// A card number in groups of four, as it's printed.
	public nonisolated static func grouped(_ text: String) -> String {
		let bare = text.filter { !$0.isWhitespace && $0 != "-" }
		guard bare.count > 4, bare.allSatisfy(\.isNumber) else { return text }
		return stride(from: 0, to: bare.count, by: 4).map { String(bare.dropFirst($0).prefix(4)) }.joined(separator: " ")
	}

	/// One character at a time, for VoiceOver.
	public nonisolated static func spelled(_ text: String) -> String {
		text.filter { !$0.isWhitespace }.map(String.init).joined(separator: " ")
	}

	func refresh() async {
		generation += 1
		let generation = generation
		guard let session, let details = try? await session.cardDetails(), generation == self.generation else { return }
		hasPassword = details.hasPassword
		saved = Set(details.saved.map { Key(cardID: $0.cardId, field: $0.field) })
		damaged.formIntersection(saved)
		isUnlocked = details.unlocked
		shown = details.unlocked ? shown.filter { saved.contains($0.key) } : [:]
		lockTimer?.cancel()
		guard details.unlocked, let locksAt = details.locksAt else { return }
		lockTimer = Task { [weak self] in
			let wait = Double(locksAt) / 1_000 - Date.now.timeIntervalSince1970
			try? await Task.sleep(for: .seconds(max(wait, 0) + 0.05))
			guard !Task.isCancelled, let self else { return }
			hideAll()
			await refresh()
		}
	}

	/// First, so nothing is on screen however long the core takes or if it can't answer.
	private func hideAll() {
		generation += 1
		locks += 1
		shown = [:]
		isUnlocked = false
	}

	func clear() {
		generation += 1
		lockTimer?.cancel()
		(hasPassword, isUnlocked, saved, damaged, shown) = (false, false, [], [], [:])
		finish(false)
	}

	// MARK: Showing one

	public func show(_ field: CardDetailField, on cardID: String) async {
		guard let text = await read(field, on: cardID) else { return }
		shown[Key(cardID: cardID, field: field)] = text
	}

	/// Saving over a number or PIN that couldn't be read makes it one that can.
	func mended(cardID: String) { damaged = damaged.filter { $0.cardID != cardID } }

	public func hide(_ field: CardDetailField, on cardID: String) { shown[Key(cardID: cardID, field: field)] = nil }

	/// Leaving a card takes its digits off the screen.
	public func hide(cardID: String) { shown = shown.filter { $0.key.cardID != cardID } }

	/// A number or PIN to copy, after asking for the password when they're locked.
	public func read(_ field: CardDetailField, on cardID: String) async -> String? {
		let key = Key(cardID: cardID, field: field)
		while await unlock(toSave: false), let session {
			let locks = locks
			do {
				let text = try await session.cardDetail(cardID, field: field)
				await refresh()
				return isUnlocked && locks == self.locks ? text : nil
			} catch CardDetailsError.Locked {
				continue
			} catch CardDetailsError.Damaged {
				damaged.insert(key)
			} catch CardDetailsError.NothingSaved {
				await refresh()
			} catch {
				workspace?.present(error, isRefresh: true)
			}
			return nil
		}
		return nil
	}

	public func lock() async {
		hideAll()
		try? await session?.lockCards()
		await refresh()
	}

	// MARK: The password

	/// Opens the numbers, asking for the password when that takes one. `false` when the person closed the dialog.
	func unlock(toSave: Bool) async -> Bool {
		await refresh()
		if isUnlocked { return true }
		guard session != nil, waiting == nil, dialog == nil, hasPassword || toSave else { return false }
		isSaving = toSave
		open(hasPassword ? .enter : .set)
		return await withCheckedContinuation { waiting = $0 }
	}

	public func changePassword() {
		guard hasPassword, dialog == nil else { return }
		open(.change)
	}

	/// The dialog was closed without a password. It waits for a password that's already being checked.
	public func close() {
		if !isWorking { finish(false) }
	}

	private func open(_ dialog: Dialog) {
		problem = nil
		self.dialog = dialog
	}

	private func finish(_ opened: Bool) {
		dialog = nil
		problem = nil
		let waiting = waiting
		self.waiting = nil
		waiting?.resume(returning: opened)
	}

	/// What's wrong with a new password before it's tried. Only the core judges its length.
	public nonisolated static func mismatch(_ password: String, _ again: String) -> String? {
		CardPassword(typed: password).text == CardPassword(typed: again).text ? nil : WalletFormWords.noMatch
	}

	/// What was wrong with a password goes as soon as that one is typed again. Damage stays, with the button that erases it.
	public func isRetyping(current: Bool) {
		if let problem, !problem.offersErase, dialog == .enter || problem.isAboutCurrent == current { self.problem = nil }
	}

	public func set(_ password: String) async {
		await work { _ = try await $0.setCardPassword(CardPassword(typed: password)) }
	}

	public func enter(_ password: String) async {
		await work { try await $0.unlockCards(CardPassword(typed: password)) }
	}

	public func change(from old: String, to new: String) async -> Bool {
		await work { _ = try await $0.changeCardPassword(from: CardPassword(typed: old), to: CardPassword(typed: new)) }
	}

	/// WAL-6.5: loses every number and PIN, and nothing else.
	public func eraseAll() async {
		guard await write({ _ = try await $0.eraseCardDetails() }) else { return }
		shown = [:]
		await refresh()
		if isSaving, waiting != nil { open(.set) } else { finish(false) }
	}

	@discardableResult
	private func work(_ call: @escaping @Sendable (any BudgetSession) async throws -> Void) async -> Bool {
		guard dialog != nil, !isWorking else { return false }
		isWorking = true
		defer { isWorking = false }
		guard await write(call) else { return false }
		await refresh()
		finish(isUnlocked)
		return true
	}

	/// None of these is an undo step.
	private func write(_ call: @escaping @Sendable (any BudgetSession) async throws -> Void) async -> Bool {
		problem = nil
		let failure = await workspace?.change(inline: { problem = Problem(text: $0, offersErase: false, isAboutCurrent: false) }, wrote: { _ in false }) { session -> CardDetailsError? in
			do {
				try await call(session)
				return nil
			} catch let error as CardDetailsError {
				return error
			}
		}
		guard let failure else { return false }
		guard let failure else { return true }
		await refresh()
		if let words = failure.words {
			problem = Problem(text: words, offersErase: failure.needsErasing, isAboutCurrent: failure == .WrongPassword || failure == .EmptyPassword || failure == .PasswordChanged)
		} else if dialog == .enter, !hasPassword {
			finish(false)
		}
		return false
	}
}
