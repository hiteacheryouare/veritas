import AppKit
import Combine
import SwiftUI
import VeritasDesign
import VeritasKit

/// The card password: setting the first one, entering it, or changing it (design/layouts.md §22, The card password).
struct CardPasswordSheet: View {
	let secrets: CardSecrets
	let dialog: CardSecrets.Dialog
	@State private var current: String
	@State private var new: String
	@State private var again: String
	@State private var mismatch: String?
	@State private var isForgetting = false
	@FocusState private var focus: Field?

	private enum Field { case current, new, again }

	private static let fieldWidth: CGFloat = 220

	init(secrets: CardSecrets, dialog: CardSecrets.Dialog, current: String = "", new: String = "", again: String = "", mismatch: String? = nil) {
		self.secrets = secrets
		self.dialog = dialog
		_current = State(initialValue: current)
		_new = State(initialValue: new)
		_again = State(initialValue: again)
		_mismatch = State(initialValue: mismatch)
	}

	var body: some View {
		TakeoverDialog(title) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if dialog == .set { line(WalletFormWords.setMessage) }
				fields
				if dialog == .set { warning }
				if dialog == .change { line(WalletFormWords.changeMessage) }
				if dialog != .set { forgot }
			}
		} footer: {
			Button("Cancel", role: .cancel) { secrets.close() }
				.buttonStyle(.secondary)
				.disabled(secrets.isWorking)
				.accessibilityIdentifier("cardPassword.cancel")
			Button(action: submit) {
				Text(action)
					.opacity(secrets.isWorking ? 0 : 1)
					.overlay { if secrets.isWorking { ProgressView().controlSize(.small) } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!canSubmit)
			.accessibilityLabel(action)
			.accessibilityIdentifier("cardPassword.submit")
		}
		.onAppear { focusSoon(dialog == .set ? .new : .current) }
		.onChange(of: focus) { left, _ in
			if left == .again, !again.isEmpty { mismatch = CardSecrets.mismatch(new, again) }
		}
		.onChange(of: [new, again]) {
			mismatch = nil
			secrets.isRetyping(current: false)
		}
		.onChange(of: current) { secrets.isRetyping(current: true) }
		.takeoverConfirm(WalletFormWords.forgotTitle(secrets.cardCount), isPresented: $isForgetting, message: WalletFormWords.forgotMessage, cancelTakesReturn: true) {
			ConfirmButton(WalletFormWords.forgotButton, role: .destructive) { Task { await secrets.eraseAll() } }
				.accessibilityIdentifier("cardPassword.erase")
		}
		.takeoverHasUnsavedEdits(!(current + new + again).isEmpty)
		.containerIdentifier("sheet.cardPassword")
	}

	private var title: String {
		switch dialog {
		case .set: WalletFormWords.setTitle
		case .enter: WalletFormWords.enterTitle
		case .change: WalletFormWords.changeTitle
		}
	}

	private var action: String {
		switch dialog {
		case .set: WalletFormWords.setButton
		case .enter: WalletFormWords.unlock
		case .change: WalletFormWords.changeButton
		}
	}

	private var canSubmit: Bool {
		guard !secrets.isWorking else { return false }
		return (dialog == .set || !current.isEmpty) && (dialog == .enter || (!new.isEmpty && !again.isEmpty))
	}

	private var problem: CardSecrets.Problem? { secrets.problem }

	private var fields: some View {
		GroupedRows {
			if dialog != .set {
				row(dialog == .enter ? WalletFormWords.password : WalletFormWords.currentPassword, $current, .current, problem: dialog == .enter || problem?.isAboutCurrent == true ? problem?.text : nil)
			}
			if dialog == .change { Divider() }
			if dialog != .enter {
				row(dialog == .set ? WalletFormWords.password : WalletFormWords.newPassword, $new, .new, problem: problem?.isAboutCurrent == false ? problem?.text : nil)
				Divider()
				row(WalletFormWords.passwordAgain, $again, .again, problem: mismatch)
			}
		}
	}

	private func row(_ title: String, _ text: Binding<String>, _ field: Field, problem: String?) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			LabeledRow(title) {
				SecureField(title, text: text, prompt: Text(verbatim: ""))
					.labelsHidden()
					.textContentType(field == .current ? .password : .newPassword)
					.focused($focus, equals: field)
					.veritasField(hasProblem: problem != nil)
					.frame(width: Self.fieldWidth)
					.disabled(secrets.isWorking)
					.accessibilityIdentifier("cardPassword.\(field)")
			}
			if let problem {
				ProblemNote(text: problem)
					.padding(.horizontal, Spacing.s4)
					.padding(.bottom, Spacing.s3)
					.accessibilityIdentifier("cardPassword.problem")
			}
		}
	}

	private func line(_ text: String) -> some View {
		Text(text)
			.font(.text(.body))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	private var warning: some View {
		Label {
			Text(WalletFormWords.setWarning)
				.foregroundStyle(.textPrimary)
		} icon: {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(Color.tone(.warning, .ink))
		}
		.font(.text(.body))
		.fixedSize(horizontal: false, vertical: true)
	}

	/// Damage no password gets past asks for the same confirm, so the two never show together.
	@ViewBuilder private var forgot: some View {
		if problem?.offersErase == true {
			Button(WalletFormWords.eraseButton) { isForgetting = true }
				.buttonStyle(.destructive)
				.disabled(secrets.isWorking)
				.accessibilityIdentifier("cardPassword.eraseDamaged")
		} else {
			Button(WalletFormWords.forgot) { isForgetting = true }
				.buttonStyle(.accentLink)
				.disabled(secrets.isWorking)
				.accessibilityIdentifier("cardPassword.forgot")
		}
	}

	private func submit() {
		if dialog != .enter, let wrong = CardSecrets.mismatch(new, again) {
			mismatch = wrong
			focusSoon(.again)
			return
		}
		Task {
			switch dialog {
			case .set: await secrets.set(new)
			case .enter: await secrets.enter(current)
			case .change: _ = await secrets.change(from: current, to: new)
			}
			guard let problem else { return }
			AccessibilityNotification.Announcement(problem.text).post()
			focusSoon(dialog == .enter || problem.isAboutCurrent ? .current : .new)
		}
	}

	/// A field that's been disabled takes focus a turn after it's back, with its text selected.
	private func focusSoon(_ field: Field) {
		Task { @MainActor in
			focus = nil
			await Task.yield()
			focus = field
		}
	}
}

extension View {
	/// The password dialog over the page, or in place of the form that needs one.
	func asksForCardPassword(_ secrets: CardSecrets, leaving: AnyPublisher<Notification, Never> = CardDetailsLock.leaving) -> some View {
		takeover(item: Binding(get: { secrets.dialog }, set: { if $0 == nil { secrets.close() } }), size: .small) {
			CardPasswordSheet(secrets: secrets, dialog: $0)
		}
		.onReceive(leaving) { _ in Task { await secrets.lock() } }
	}
}

/// Card details lock when the Mac or its display sleeps, its screen locks, or someone else takes over.
enum CardDetailsLock {
	static let screenLocked = Notification.Name("com.apple.screenIsLocked")
	static let workspace = [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification]

	@MainActor private static let screen = SystemNotice(screenLocked)
	@MainActor static let leaving = leaving(workspace: NSWorkspace.shared.notificationCenter, screenLocks: screen.arrivals.eraseToAnyPublisher())

	static func leaving(workspace center: NotificationCenter, screenLocks: AnyPublisher<Notification, Never>) -> AnyPublisher<Notification, Never> {
		Publishers.MergeMany(workspace.map { center.publisher(for: $0).eraseToAnyPublisher() } + [screenLocks]).eraseToAnyPublisher()
	}
}

/// A notification from another process, delivered even while the app is in the background, when macOS would otherwise hold it.
@MainActor
final class SystemNotice: NSObject {
	let arrivals = PassthroughSubject<Notification, Never>()

	init(_ name: Notification.Name) {
		super.init()
		DistributedNotificationCenter.default().addObserver(self, selector: #selector(arrived), name: name, object: nil, suspensionBehavior: .deliverImmediately)
	}

	isolated deinit { DistributedNotificationCenter.default().removeObserver(self) }

	@objc private func arrived(_ notification: Notification) { arrivals.send(notification) }
}
