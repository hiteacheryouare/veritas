import SwiftUI
import VeritasDesign
import VeritasKit

/// A press of Save, and the lines that were on screen for it. A line can be known before it's drawn, and a press can
/// land in between.
@MainActor
struct SavePress {
	/// How long a save takes before its button shows it.
	private static let noticeable = Duration.seconds(Motion.Duration.readyGate)
	/// How long the button shows it once it does, so it never blinks.
	private static let shortest = Duration.seconds(Motion.Duration.busyMinimum)

	private let clock: any Clock<Duration>
	private var drawn = LinesToRead()
	private var opening = OpeningPress()
	private var stoppedAt: LinesToRead?
	fileprivate let run = SaveRun()
	/// Why the last press saved nothing, until what it was about changes or it's pressed again.
	private(set) var stopLine: String?
	private var waitingButton: String?

	init(clock: any Clock<Duration> = ContinuousClock()) { self.clock = clock }

	/// Checking or writing, or saved and closing.
	var isBusy: Bool { run.isBusy }
	var isWaiting: Bool { waitingButton != nil }
	func isWaiting(on button: String) -> Bool { waitingButton == button }

	/// Ask before closing: it takes back a press that's still being checked. `false` while it writes.
	func mayLeave() -> Bool { run.mayLeave() }
	/// They tried to close the dialog while it wrote, so nothing opens after it.
	var triedToLeave: Bool { run.triedToLeave }

	/// What had been read when it was pressed, or `nil` for a press from before there was time to.
	func lines() -> LinesToRead? { opening.isStillArriving() ? nil : drawn }

	mutating func drew(_ lines: LinesToRead) {
		if !lines.newWarnings(since: drawn).isEmpty { opening.shownAgain() }
		drawn = lines
		if let stoppedAt, !lines.saysTheSame(as: stoppedAt) { forgetStop() }
	}

	mutating func shown() { opening.shown() }
	mutating func shownAgain() { opening.shownAgain() }

	/// Save didn't go ahead. The lines it stopped for are said with why, because the press did nothing else.
	/// `why` is what the dialog already says about it, and empty when nothing stopped, such as a list that opened to read first.
	@discardableResult
	mutating func held(by now: LinesToRead, since read: LinesToRead, on button: String?, why: String? = nil) -> String? {
		held(by: now, since: read, for: now.stop(since: read), on: button, why: why)
	}

	private mutating func held(by now: LinesToRead, since read: LinesToRead, for stop: SaveBeingChecked.Stop?, on button: String?, why: String?) -> String? {
		opening.shownAgain()
		let why = why ?? stop?.shown
		guard why != "" else { return nil }
		if why == nil { stopLine = stop.map { SaveWords.stopped($0, on: button) } }
		stoppedAt = now
		let news = now.newLines(since: read)
		SelectionSpeech.say((news + [why, stopLine].compactMap(\.self).filter { !news.contains($0) }).joined(separator: " "))
		return stopLine
	}

	private mutating func forgetStop() { (stopLine, stoppedAt) = (nil, nil) }

	private mutating func began(_ now: LinesToRead) -> LinesToRead? {
		guard !run.isBusy, let lines = lines() else { return nil }
		let read = lines.pressed(now)
		(run.current, run.triedToLeave) = (read.press, false)
		forgetStop()
		return read
	}

	fileprivate static func save(
		_ press: Binding<SavePress>, _ button: String, isNamed: @escaping @MainActor () -> Bool, lines: @escaping @MainActor () -> LinesToRead, why: @escaping @MainActor () -> String?,
		by write: @escaping @MainActor (LinesToRead) async -> Bool, then saved: @escaping @MainActor (_ awaited: String?) -> Void
	) {
		DateTyping.handOver()
		guard !NSEvent.isRepeatClick(), let read = press.wrappedValue.began(lines()), let being = read.press else { return }
		let run = press.wrappedValue.run, clock = press.wrappedValue.clock
		Task {
			let showing = Task { () -> Task<Void, Never>? in
				guard (try? await clock.sleep(for: noticeable)) != nil, !Task.isCancelled else { return nil }
				press.wrappedValue.waitingButton = button
				return Task { try? await clock.sleep(for: shortest) }
			}
			let isSaved = await write(read)
			showing.cancel()
			if !isSaved { stopped(being) }
			await showing.value?.value
			guard isSaved else {
				if run.current == nil { press.wrappedValue.waitingButton = nil }
				return
			}
			being.finish()
			(run.current, run.isSaved) = (nil, true)
			saved(being.awaited)
		}

		/// Said as soon as it's known. What it stopped for can be on screen already, and a Return for that has to count.
		func stopped(_ being: SaveBeingChecked) {
			let state = being.state
			being.finish()
			run.current = nil
			guard state != .takenBack else { return }
			let now = lines(), read = being.following ?? read
			let stop = if case .stopped(let why) = state { why } else { now.stop(since: read) }
			_ = press.wrappedValue.held(by: now, since: read, for: stop, on: isNamed() ? button : nil, why: why())
		}
	}
}

/// The save a dialog has going. Closing the dialog asks it before the view hears of the press.
@MainActor
private final class SaveRun {
	var current: SaveBeingChecked?
	/// The dialog is closing, so another press has nothing to do.
	var isSaved = false
	var isBusy: Bool { isSaved || current != nil }
	var triedToLeave = false

	func mayLeave() -> Bool {
		let mayLeave = current?.takeBack() ?? true
		if !mayLeave { triedToLeave = true }
		return mayLeave
	}
}

extension Binding where Value == SavePress {
	/// Runs `write` for the lines that were on screen. A press while one is going does nothing, and closing the dialog takes
	/// it back until it writes. `write` returns `false` when nothing was saved. `isNamed` is `false` for a button named after a
	/// figure, or one that isn't there any more. `why` is as for `held`. `saved` gets the line the save waited for.
	@MainActor
	func save(
		_ button: String, isNamed: @escaping @autoclosure @MainActor () -> Bool = true, lines: @escaping @MainActor () -> LinesToRead, why: @escaping @MainActor () -> String? = { nil },
		by write: @escaping @MainActor (LinesToRead) async -> Bool, then saved: @escaping @MainActor (_ awaited: String?) -> Void
	) {
		SavePress.save(self, button, isNamed: isNamed, lines: lines, why: why, by: write, then: saved)
	}
}

/// A button that saves through a `SavePress`. Once that takes long enough to notice, it shows a spinner where its title was.
struct SaveButton: View {
	let title: String
	var role: ButtonRole?
	let press: SavePress
	let action: () -> Void

	init(_ title: String, role: ButtonRole? = nil, press: SavePress, action: @escaping () -> Void) {
		self.title = title
		self.role = role
		self.press = press
		self.action = action
	}

	var body: some View {
		Button(role: role, action: action) { Text(title).opacity(press.isWaiting(on: title) ? 0 : 1) }
			.accessibilityLabel(title)
			.disabled(press.isWaiting)
			.overlay {
				if press.isWaiting(on: title) { WorkingMark() }
			}
	}
}

/// Why the last press saved nothing, above a popover's buttons. A dialog shows it over its footer by itself.
struct SaveStopLine: View {
	let press: SavePress

	var body: some View {
		if let line = press.stopLine {
			WarningLine(line).accessibilityIdentifier("save.stopped")
		}
	}
}

extension View {
	func readsBeforeSaving(_ lines: LinesToRead, _ press: Binding<SavePress>) -> some View {
		modifier(ReadsBeforeSaving(lines: lines, press: press))
	}
}

private struct ReadsBeforeSaving: ViewModifier {
	let lines: LinesToRead
	@Binding var press: SavePress
	@Environment(\.leaving) private var leaving

	func body(content: Content) -> some View {
		let run = press.run
		content
			.environment(\.takeoverNote, press.stopLine == nil ? nil : AnyView(SaveStopLine(press: press)))
			.onChange(of: lines, initial: true) { press.drew($1) }
			.onAppear {
				run.isSaved = false
				leaving?.ask(run) { run.mayLeave() }
			}
			.onDisappear {
				leaving?.forget(run)
				_ = run.mayLeave()
			}
	}
}
