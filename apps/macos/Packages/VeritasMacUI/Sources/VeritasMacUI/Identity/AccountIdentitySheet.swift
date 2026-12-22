import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// R-ACC: what an account shows beside its name. Emoji, a bundled bank logo
/// found by name, an image from disk, or the initials. The core checks each
/// choice, and its refusal shows under the tab.
struct AccountIdentitySheet: View {
	@State var model: AccountIdentityPickerModel
	let name: String
	@State private var isChoosingImage = false
	@FocusState private var isEmojiFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	private var shown: AccountIdentityShown {
		model.shown(name: name)
	}

	private let columns = [GridItem(.adaptive(minimum: 84, maximum: 110), spacing: Spacing.s2, alignment: .top)]

	var body: some View {
		TakeoverDialog(name) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				AccountTile(shown: shown, size: 40, account: model.accountID, name: name, fullLogo: true)
				tabs
				Group {
					switch model.tab {
					case .emoji: emoji
					case .logo: logos
					case .image: image
					}
				}
				.frame(minHeight: 240, alignment: .top)
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("identity.problem")
				}
			}
		} footer: {
			Button("Use Initials") { Task { if await model.useInitials() { dismiss() } } }
				.buttonStyle(.ghost)
				.disabled(model.isReadOnly || !model.hasChoice)
				.accessibilityIdentifier("identity.initials")
			Spacer()
			Button("Close", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("identity.close")
		}
		.onAppear { isEmojiFocused = true }
		.tracksUnsavedEdits([model.emojiText])
		.containerIdentifier("sheet.accountIdentity")
		.fileImporter(isPresented: $isChoosingImage, allowedContentTypes: [.image]) { result in
			guard case .success(let file) = result else { return }
			Task { if await model.chooseImage(at: file) { dismiss() } }
		}
	}

	private var tabs: some View {
		HStack(spacing: Spacing.s1) {
			ForEach(AccountIdentityPickerModel.Tab.allCases, id: \.self) { tab in
				Button(tab.title) { model.tab = tab }
					.buttonStyle(.plain)
					.padding(.horizontal, Spacing.s3)
					.padding(.vertical, Spacing.s1)
					.background(model.tab == tab ? AnyShapeStyle(.surfaceSelected) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Radius.control))
					.fontWeight(model.tab == tab ? .medium : .regular)
					.accessibilityAddTraits(model.tab == tab ? .isSelected : [])
					.accessibilityIdentifier("identity.tab.\(tab.rawValue)")
			}
		}
	}

	private var emoji: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack {
				TextField("Emoji", text: $model.emojiText)
					.veritasField()
					.frame(width: 120)
					.focused($isEmojiFocused)
					.onSubmit(applyEmoji)
					.accessibilityIdentifier("identity.emoji.field")
				Button("Use Emoji", action: applyEmoji)
					.buttonStyle(.secondary)
					.disabled(model.isReadOnly || model.emojiText.trimmingCharacters(in: .whitespaces).isEmpty)
					.accessibilityIdentifier("identity.emoji.apply")
			}
			LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: Spacing.s1), count: 10), alignment: .leading, spacing: Spacing.s1) {
				ForEach(Self.suggested, id: \.self) { emoji in
					Button {
						Task { if await model.chooseEmoji(emoji) { dismiss() } }
					} label: {
						Text(emoji)
							.font(.text(.title))
							.frame(width: 36, height: 32)
							.contentShape(.rect)
					}
					.buttonStyle(.plain)
					.disabled(model.isReadOnly)
					.accessibilityLabel(emoji)
					.accessibilityIdentifier("identity.emoji.\(emoji)")
				}
			}
		}
	}

	private func applyEmoji() {
		Task { if await model.chooseEmoji(model.emojiText) { dismiss() } }
	}

	private var logos: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			TextField("Search banks", text: $model.query)
				.veritasField()
				.accessibilityIdentifier("identity.logo.search")
			ScrollView {
				if model.logos.isEmpty {
					Text("No bank matches \u{201C}\(model.query)\u{201D}.")
						.foregroundStyle(.textSecondary)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.s2) {
						ForEach(model.logos, id: \.id) { logo in
							LogoChoice(logo: logo, isCurrent: shown == .logo(logoId: logo.id)) {
								Task { if await model.chooseLogo(logo.id) { dismiss() } }
							}
							.disabled(model.isReadOnly)
						}
					}
				}
			}
			.frame(height: 200)
			.accessibilityIdentifier("identity.logo.results")
		}
	}

	private var image: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text("The image is scaled down to fit 128 by 128 pixels and saved in the budget file.")
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
			Button("Choose Image\u{2026}") { isChoosingImage = true }
				.buttonStyle(.secondary)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("identity.image.choose")
		}
	}

	private static let suggested = [
		"🏦", "💰", "💵", "💳", "🪙", "💎", "🏠", "🚗", "🎓", "🏥",
		"✈️", "🛒", "🐷", "📈", "🧾", "🎁", "🏖️", "🔒", "👪", "⭐️"
	]
}

private struct LogoChoice: View {
	let logo: BankLogoView
	let isCurrent: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			VStack(spacing: Spacing.s1) {
				AccountTile(shown: .logo(logoId: logo.id), size: 40, name: logo.name, fullLogo: true)
				Text(logo.name)
					.font(.text(.caption))
					.lineLimit(2)
					.multilineTextAlignment(.center)
					.frame(maxWidth: .infinity)
			}
			.padding(Spacing.s1)
			.background(isCurrent ? AnyShapeStyle(.surfaceSelected) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Radius.control))
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(logo.name)
		.accessibilityAddTraits(isCurrent ? .isSelected : [])
		.accessibilityIdentifier("identity.logo.\(logo.id)")
	}
}

/// A category's emoji: type one, use the name's suggestion, or have none.
struct CategoryEmojiSheet: View {
	@State var model: CategoryEmojiModel
	let name: String
	@FocusState private var isEmojiFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(name) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				Text(model.current ?? "\u{2013}")
					.font(.text(.headline))
					.accessibilityIdentifier("categoryEmoji.current")
				HStack {
					TextField("Emoji", text: $model.emojiText)
						.veritasField()
						.frame(width: 120)
						.focused($isEmojiFocused)
						.onSubmit(apply)
						.accessibilityIdentifier("categoryEmoji.field")
					Button("Use Emoji", action: apply)
						.buttonStyle(.secondary)
						.disabled(model.isReadOnly || model.emojiText.trimmingCharacters(in: .whitespaces).isEmpty)
						.accessibilityIdentifier("categoryEmoji.apply")
				}
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("categoryEmoji.problem")
				}
			}
		} footer: {
			Group {
				Button("Suggested") { Task { if await model.useSuggestion() { dismiss() } } }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("categoryEmoji.suggested")
				Button("No Emoji") { Task { if await model.clear() { dismiss() } } }
					.buttonStyle(.ghost)
					.accessibilityIdentifier("categoryEmoji.none")
			}
			.disabled(model.isReadOnly)
			Spacer()
			Button("Close", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("categoryEmoji.close")
		}
		.onAppear { isEmojiFocused = true }
		.tracksUnsavedEdits([model.emojiText])
		.containerIdentifier("sheet.categoryEmoji")
	}

	private func apply() {
		Task { if await model.choose(model.emojiText) { dismiss() } }
	}
}
