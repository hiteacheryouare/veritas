import SwiftUI

/// The colored strip at the top of a page (design/system.md §5, Notices). Its
/// tone says what kind of news it is; the wash, symbol and edge follow the tone.
public struct Notice: View {
	public enum Kind: Int, Comparable, Sendable, CaseIterable {
		case error
		case warning
		case action
		case info
		case success

		public var tone: Tone {
			switch self {
			case .error: .danger
			case .warning: .warning
			case .action: .accent
			case .info: .info
			case .success: .success
			}
		}

		public var symbol: String {
			switch self {
			case .error: "xmark.octagon.fill"
			case .warning: "exclamationmark.triangle.fill"
			case .action: "arrow.forward.circle.fill"
			case .info: "info.circle.fill"
			case .success: "checkmark.circle.fill"
			}
		}

		/// Higher-stakes notices sort first in a `NoticeStack`.
		public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
	}

	/// A notice's place in a `NoticeStack`: by tone, except that what the person just did follows the warnings.
	enum Rank: Comparable {
		case problem(Kind)
		case justDone
		case news(Kind)

		init(_ kind: Kind, isJustDone: Bool = false) {
			self = kind <= .warning ? .problem(kind) : isJustDone ? .justDone : .news(kind)
		}
	}

	public struct Action {
		let title: String
		let identifier: String?
		let run: () -> Void

		public init(_ title: String, identifier: String? = nil, run: @escaping () -> Void) {
			self.title = title
			self.identifier = identifier
			self.run = run
		}
	}

	let kind: Kind
	let message: String
	let action: Action?
	let link: Link?
	let lineLimit: Int?
	let dismiss: () -> Void
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.openURL) private var openURL

	public struct Link {
		let title: String
		let url: URL

		public init(_ title: String, url: URL) {
			self.title = title
			self.url = url
		}
	}

	/// Every notice can be closed, so `dismiss` is required. `NoticeDismissals` keeps what was closed.
	/// A dialog's own notice passes no limit, since nothing under it has to stay put.
	public init(_ kind: Kind, _ message: String, action: Action? = nil, link: Link? = nil, lineLimit: Int? = 2, dismiss: @escaping () -> Void) {
		self.kind = kind
		self.message = message
		self.action = action
		self.link = link
		self.lineLimit = lineLimit
		self.dismiss = dismiss
	}

	public var body: some View {
		let shape = RoundedRectangle(cornerRadius: Radius.section, style: .continuous)
		HStack(spacing: Spacing.s2) {
			Image(systemName: kind.symbol)
				.foregroundStyle(Color.tone(kind.tone, contrast == .increased ? .inkStrong : .ink))
				.frame(width: Size.symbol)
				.accessibilityHidden(true)
			Text(message)
				.foregroundStyle(.textPrimary)
				.lineLimit(lineLimit)
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
			if let link {
				Button(link.title) { openURL(link.url) }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.accessibilityIdentifier("notice.link")
			}
			if let action {
				Button(action.title, action: action.run)
					.buttonStyle(.secondary)
					.controlSize(.small)
					.accessibilityIdentifier(action.identifier ?? "")
			}
			Button(action: dismiss) {
				Image(systemName: "xmark")
					.imageScale(.small)
			}
			.buttonStyle(.icon)
			.controlSize(.small)
			.help("Dismiss")
			.accessibilityLabel("Dismiss")
			.accessibilityHint(message)
			.accessibilityIdentifier("notice.dismiss")
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s3)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.controlLarge)
		.background(Color.tone(kind.tone, .wash), in: shape)
		.overlay {
			if contrast == .increased {
				shape.strokeBorder(Color.tone(kind.tone, .ink))
			}
		}
		.onExitCommand(perform: dismiss)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(message)
		.onAppear {
			AccessibilityNotification.Announcement(message).post()
		}
	}
}

/// What one notice in a `NoticeStack` says, so the stack can pick the two that matter most.
public struct NoticeItem: Identifiable {
	public let id: String
	let kind: Notice.Kind
	let isJustDone: Bool
	let message: String
	let action: Notice.Action?
	let link: Notice.Link?
	let dismiss: () -> Void

	var rank: Notice.Rank { Notice.Rank(kind, isJustDone: isJustDone) }

	/// `id` is also the notice's accessibility identifier.
	public init(id: String, kind: Notice.Kind, isJustDone: Bool = false, message: String, action: Notice.Action? = nil, link: Notice.Link? = nil, dismiss: @escaping () -> Void) {
		self.id = id
		self.kind = kind
		self.isJustDone = isJustDone
		self.message = message
		self.action = action
		self.link = link
		self.dismiss = dismiss
	}
}

/// At most two notices under the toolbar, highest tone first: danger, warning,
/// what the person just did, action, info, success. A third waits until one goes.
public struct NoticeStack: View {
	let items: [NoticeItem]
	/// What the page under a window's stack is saying.
	var below: [Notice.Rank] = []
	@Environment(\.noticesAbove) private var above
	public static let limit = 2

	public init(_ items: [NoticeItem]) {
		self.items = items
	}

	init(_ items: [NoticeItem], below: [Notice.Rank]) {
		self.items = items
		self.below = below
	}

	/// The items among the two that matter most, counting the ones the stack above and the one below hold.
	static func shown(_ items: [NoticeItem], above: [Notice.Rank] = [], below: [Notice.Rank] = []) -> [NoticeItem] {
		let all = above.map { ($0, NoticeItem?.none) } + items.map { ($0.rank, $0) } + below.map { ($0, nil) }
		return all.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.prefix(limit).compactMap(\.element.1)
	}

	public var body: some View {
		let shown = Self.shown(items, above: above, below: below)
		VStack(spacing: Spacing.s2) {
			ForEach(shown) { item in
				Notice(item.kind, item.message, action: item.action, link: item.link, dismiss: item.dismiss)
					.accessibilityIdentifier(item.id)
					.motionTransition(.reveal)
			}
		}
		.padding(.horizontal, shown.isEmpty ? 0 : Spacing.s5)
		.padding(.top, shown.isEmpty ? 0 : Spacing.s3)
		.padding(.bottom, shown.isEmpty ? 0 : Spacing.s2)
		.motion(.settle, value: shown.map(\.id))
		.preference(key: NoticesBelow.self, value: items.map(\.rank))
	}
}

private struct NoticesBelow: PreferenceKey {
	static let defaultValue: [Notice.Rank] = []

	static func reduce(value: inout [Notice.Rank], nextValue: () -> [Notice.Rank]) {
		value += nextValue()
	}
}

extension EnvironmentValues {
	@Entry var noticesAbove: [Notice.Rank] = []
}

private struct SharesNotices: ViewModifier {
	let items: [NoticeItem]
	@State private var below: [Notice.Rank] = []

	func body(content: Content) -> some View {
		content
			.environment(\.noticesAbove, items.map(\.rank))
			.onPreferenceChange(NoticesBelow.self) { [$below] in $below.wrappedValue = $0 }
			.safeAreaInset(edge: .top, spacing: 0) {
				VStack(spacing: 0) { NoticeStack(items, below: below) }
			}
	}
}

public extension View {
	/// The window's notices above this page, which share one count of two with the page's own `NoticeStack`.
	func sharesNotices(_ items: [NoticeItem]) -> some View {
		modifier(SharesNotices(items: items))
	}
}
