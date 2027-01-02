import SwiftUI

/// The undo toast (design/system.md §5, Toasts): after a delete, an archive or
/// approving Suggestions, a toast at the bottom of the content says what
/// happened and offers Undo. One at a time; a new one replaces the old. It is
/// the only toast Veritas has. Work that takes a while has the `WorkingStrip` under it.
@MainActor @Observable
public final class ToastCenter {
	public struct Toast: Identifiable {
		public let id = UUID()
		public let message: String
		public let icon: ToastIcon
		public let tag: Int?
		let holdsPlace: Bool
		let undo: (() async -> Void)?
	}

	public private(set) var current: Toast?
	var isHovered = false {
		didSet { if !isHovered { schedule() } }
	}
	public var isCovered = false {
		didSet { if oldValue, !isCovered { schedule() } }
	}
	public internal(set) var height: CGFloat = 0
	private(set) var expiry: Task<Void, Never>?
	private let clock: any Clock<Duration>

	public init() {
		clock = ContinuousClock()
	}

	init(clock: any Clock<Duration>) {
		self.clock = clock
	}

	/// Shows "Deleted 3 transactions · Undo". `undo` runs from the button or ⌘Z while it shows.
	/// `tag` names the change the toast can take back, so `clear(unlessTagged:)` can retire it once another change lands.
	/// Without `undo` it only says what happened.
	/// VoiceOver says `spoken` in place of the message.
	public func show(_ message: String, icon: ToastIcon, tag: Int? = nil, spoken: String? = nil, holdsPlace: Bool = false, undo: (() async -> Void)? = nil) {
		height = 0
		current = Toast(message: message, icon: icon, tag: tag, holdsPlace: holdsPlace, undo: undo)
		AccessibilityNotification.Announcement(spoken ?? message).post()
		schedule()
	}

	public func isHeld(for tag: Int) -> Bool {
		current?.holdsPlace == true && current?.tag == tag
	}

	public func undoCurrent() async {
		guard let undo = current?.undo else { return }
		current = nil
		await undo()
	}

	public func clear(unlessTagged tag: Int) {
		if current?.tag != tag { clear() }
	}

	public func clear() {
		current = nil
		expiry?.cancel()
	}

	private func schedule() {
		expiry?.cancel()
		guard let id = current?.id else { return }
		let clock = clock
		expiry = Task { [weak self] in
			try? await clock.sleep(for: .seconds(Motion.Duration.toast))
			guard let self, !Task.isCancelled, !self.isHovered, !self.isCovered, self.current?.id == id else { return }
			self.current = nil
		}
	}
}

struct ToastMessage: View {
	let text: String

	var body: some View {
		HugLayout(limit: Size.dialogSmall) {
			Text(text)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}

struct ToastRow: View {
	let toast: ToastCenter.Toast
	let undo: () -> Void
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		HStack(spacing: Spacing.s3) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Image(systemName: toast.icon.symbol)
					.font(.text(.body))
					.foregroundStyle(toast.icon.tone.map { Color.tone($0, contrast == .increased ? .inkStrong : .ink) } ?? .textSecondary)
					.frame(width: Size.symbol)
					.accessibilityHidden(true)
				ToastMessage(text: toast.message)
			}
			.padding(.vertical, Spacing.s2)
			if toast.undo != nil {
				Button("Undo", action: undo)
					.buttonStyle(.ghost)
					.controlSize(.small)
					.fixedSize()
					.accessibilityIdentifier("toast.undo")
			}
		}
		.padding(.leading, Spacing.s3)
		.padding(.trailing, toast.undo == nil ? Spacing.s4 : Spacing.s2)
	}
}

/// Mounted once over the content area: the toast sits in the bottom safe area and pushes nothing.
/// `lift` is the room the working strip takes under it.
public struct ToastOverlay: View {
	let center: ToastCenter
	let lift: CGFloat

	public init(center: ToastCenter, lift: CGFloat = 0) {
		self.center = center
		self.lift = lift
	}

	public var body: some View {
		ZStack {
			if let toast = center.current {
				ToastRow(toast: toast) { Task { await center.undoCurrent() } }
					.floatingBar()
					.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { center.height = $0 }
					.onHover { center.isHovered = $0 }
					.accessibilityElement(children: .contain)
					.accessibilityIdentifier("toast")
					.id(toast.id)
					.motionTransition(.rise)
			}
		}
		.padding(.horizontal, Spacing.s5)
		.padding(.bottom, Spacing.s5 + lift)
		.motion(.settle, value: lift)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
		.motion(.sheet, value: center.current?.id)
	}
}
