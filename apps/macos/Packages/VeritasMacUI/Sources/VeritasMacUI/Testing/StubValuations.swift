#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// Stated values for the stub budget's Brokerage account, monthly and past
/// its update date on the UI tests' pinned day, so Update value and Update
/// all values have something to show. Figures are the stub's own, not the core's.
final class StubValuations: @unchecked Sendable {
	private let lock = NSLock()
	private var values: [AssetValue] = [
		StubValuations.value("v1", "2026-06-30", 3_124_000, change: 18_000),
		StubValuations.value("v2", "2026-08-31", 3_180_000, change: 56_000)
	]
	private var cadences: [String: ValueCadence] = ["brokerage": .monthly]
	private var next = 2
	private let names: @Sendable (String) -> String?

	init(names: @escaping @Sendable (String) -> String?) {
		self.names = names
	}

	static func value(_ id: String, _ date: String, _ amount: Int64, change: Int64, account: String = "brokerage") -> AssetValue {
		AssetValue(id: id, accountId: account, date: date, value: amount, source: .manual, note: nil, change: change, opening: false, needsReview: false, reviewLine: nil)
	}

	private static let eligible: Set<String> = ["brokerage"]

	func history(_ account: String) -> [AssetValue] {
		lock.withLock { values.filter { $0.accountId == account }.sorted { $0.date < $1.date } }
	}

	func status(_ account: String, today: String) -> AssetValueStatus {
		let latest = history(account).last
		let cadence = lock.withLock { cadences[account] ?? .off }
		let due = latest.flatMap { Self.due($0.date, cadence) }
		let overdue = Self.eligible.contains(account) && (due.map { today > $0 } ?? false) && latest?.value != 0
		return AssetValueStatus(
			accountId: account, accountName: names(account) ?? account, eligible: Self.eligible.contains(account), cadence: cadence,
			latestValue: latest?.value, latestDate: latest?.date, dueDate: due, overdue: overdue,
			badge: overdue ? latest.map { "Last updated \(Self.short($0.date, today: today))" } : nil
		)
	}

	/// VAL-8.4 in the stub: money out of a valued account beyond its latest value on that date.
	func belowZero(_ account: String, date: String, amount: Int64) -> ValueBelowZero? {
		guard Self.eligible.contains(account), amount < 0 else { return nil }
		let latest = history(account).last { $0.date <= date }?.value ?? 0
		guard latest + amount < 0 else { return nil }
		let name = names(account) ?? account
		return ValueBelowZero(accountId: account, date: date, message: "This leaves \(name) below 0. What is it worth after this move? Enter 0 if it's gone.")
	}

	func overdue(today: String) -> [AssetValueStatus] {
		Self.eligible.sorted().map { status($0, today: today) }.filter(\.overdue)
	}

	func preview(_ account: String, date: String, value: Int64, editing: String?, today: String) throws -> AssetValuePreview {
		try check(date: date, value: value, today: today)
		let earlier = history(account).filter { $0.date < date && $0.id != editing }.last
		let before = earlier?.value ?? 0
		let replaced = history(account).first { $0.date == date && $0.id != editing }
		return AssetValuePreview(balanceBefore: before, value: value, change: value - before, moved: 0, other: 0, opening: earlier == nil, replaces: replaced?.value, effect: nil)
	}

	func deletion(_ id: String) -> AssetValueDelete {
		AssetValueDelete(startingBalance: nil, effect: nil)
	}

	/// Whether `command` was a value command, applied.
	func perform(_ command: Command) throws -> Bool {
		switch command {
		case .setAssetValue(let account, let date, let value, let note, let today):
			try set(account, date: date, value: value, note: note, today: today)
		case .editAssetValue(let id, let date, let value, let note, let today):
			try check(date: date, value: value, today: today)
			try lock.withLock {
				guard let index = values.firstIndex(where: { $0.id == id }) else { throw FfiError.NotFound(entity: "value", id: id) }
				var edited = values[index]
				edited.date = date
				edited.value = value
				edited.note = note
				values[index] = edited
			}
		case .deleteAssetValue(let id):
			lock.withLock { values.removeAll { $0.id == id } }
		case .setAssetValueCadence(let account, let cadence):
			lock.withLock { cadences[account] = cadence }
		case .updateAssetValues(let entries, let today, _):
			for entry in entries {
				try set(entry.accountId, date: today, value: entry.value, note: nil, today: today)
			}
		default:
			return false
		}
		return true
	}

	private func set(_ account: String, date: String, value: Int64, note: String?, today: String) throws {
		guard Self.eligible.contains(account) else {
			throw FfiError.Invalid(message: "A budget account's balance comes from its transactions, so use Reconcile to match a statement.")
		}
		try check(date: date, value: value, today: today)
		let before = history(account).filter { $0.date < date }.last?.value ?? 0
		lock.withLock {
			values.removeAll { $0.accountId == account && $0.date == date }
			next += 1
			var added = Self.value("v\(next)", date, value, change: value - before, account: account)
			added.note = note
			values.append(added)
		}
	}

	private func check(date: String, value: Int64, today: String) throws {
		if date > today { throw FfiError.Invalid(message: "A value can't be dated in the future.") }
		if value < 0 { throw FfiError.Invalid(message: "A value can't be below 0.") }
	}

	private static func due(_ date: String, _ cadence: ValueCadence) -> String? {
		let months: Int? = switch cadence {
		case .off: nil
		case .monthly: 1
		case .quarterly: 3
		case .yearly: 12
		}
		guard let months, let day = CivilDate.date(date) else { return nil }
		let calendar = Calendar.current.civil
		return calendar.date(byAdding: .month, value: months, to: day).map { CivilDate.text($0) }
	}

	private static func short(_ date: String, today: String) -> String {
		guard let day = CivilDate.date(date) else { return date }
		let sameYear = date.prefix(4) == today.prefix(4)
		return sameYear ? day.formatted(.dateTime.month(.abbreviated).day()) : day.formatted(.dateTime.month(.abbreviated).day().year())
	}
}
#endif
