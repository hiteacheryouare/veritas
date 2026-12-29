import SwiftUI
import VeritasDesign
import VeritasKit

/// Facts a click away (design/system.md §15). It starts open only for people who said they're
/// experienced, until someone opens or closes one: that kind then keeps their choice everywhere.
struct Details<Content: View>: View {
	let kind: DetailsKind
	let identifier: String
	let content: Content
	@AppStorage private var choice: Bool?
	@Environment(\.experienceLevel) private var level

	init(_ kind: DetailsKind, identifier: String, store: UserDefaults = AppPreferences.store, @ViewBuilder content: () -> Content) {
		self.kind = kind
		self.identifier = identifier
		self.content = content()
		_choice = AppStorage(kind.storageKey, store: store)
	}

	private var isExpanded: Bool { choice ?? level.opensDetails }

	var body: some View {
		MoreOptions("Details", identifier: identifier, isExpanded: Binding(get: { isExpanded }, set: { choice = $0 })) {
			content
		}
	}
}

/// Finished business at the bottom of a page: the section's title is the button and carries
/// the count. It starts closed for everyone and remembers nothing.
struct CollapsedLane<Content: View>: View {
	let title: String
	let count: Int
	let identifier: String
	/// For a page that opens the lane from somewhere else too.
	var isShown: Binding<Bool>?
	@ViewBuilder let content: Content
	@State private var isOpen = false

	private var isExpanded: Bool { isShown?.wrappedValue ?? isOpen }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Button {
				Motion.perform(isExpanded ? .leave : .settle) {
					if let isShown { isShown.wrappedValue.toggle() } else { isOpen.toggle() }
				}
			} label: {
				HStack(spacing: Spacing.s1) {
					Image(systemName: "chevron.right")
						.imageScale(.small)
						.font(.text(.caption, weight: .semibold))
						.foregroundStyle(.textTertiary)
						.rotationEffect(.degrees(isExpanded ? 90 : 0))
						.frame(width: 12)
					Text(title)
						.font(.text(.heading, weight: .semibold))
						.foregroundStyle(.textPrimary)
						.accessibilityAddTraits(.isHeader)
						.fixedSize()
					Text(count.formatted())
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
				}
				.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.accessibilityLabel("\(title), \(count)")
			.accessibilityValue(isExpanded ? "expanded" : "collapsed")
			.accessibilityIdentifier(identifier)
			if isExpanded {
				content.motionTransition(.reveal)
			}
		}
	}
}
