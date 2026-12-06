import SwiftUI
import VeritasDesign
import VeritasKit

/// Settings as a popup over the workspace: an index of groups with a search
/// box, and a page per group that slides in. Esc or a click outside closes it.
struct SettingsPopup: View {
	@Bindable var model: WorkspaceModel
	@Environment(AssistantSettings.self) private var assistant: AssistantSettings?
	@State private var group: SettingsGroup?
	@State private var query = ""
	@State private var goingBack = false
	@State private var pendingTarget: String?
	@State private var highlight: String?
	@FocusState private var isSearchFocused: Bool
	@FocusState private var isCardFocused: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var groups: [SettingsGroup] {
		SettingsGroup.allCases.filter { $0 != .assistant || assistant != nil }
	}

	var body: some View {
		ZStack {
			Rectangle()
				.fill(.thinMaterial)
				.contentShape(.rect)
				.onTapGesture(perform: close)
				.motionTransition(.fade)
				.accessibilityHidden(true)
			card
				.motionTransition(.rise)
		}
		.background {
			Button("Close settings", action: close)
				.keyboardShortcut(.cancelAction)
				.opacity(0)
				.accessibilityHidden(true)
		}
	}

	private var card: some View {
		VStack(spacing: 0) {
			header
			Divider()
			ZStack {
				if let group {
					page(group)
						.motionTransition(goingBack ? .pop : .push)
				} else {
					index
						.motionTransition(goingBack ? .pop : .push)
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.clipped()
		}
		.frame(width: 580, height: 540)
		.background(.regularMaterial, in: .rect(cornerRadius: Radius.sheet))
		.overlay { RoundedRectangle(cornerRadius: Radius.sheet).strokeBorder(Color.edgeGrouped) }
		.shadow(color: .shadow, radius: 32, y: 12)
		.environment(\.settingsHighlight, highlight)
		.focusable()
		.focusEffectDisabled()
		.focused($isCardFocused)
		.accessibilityAddTraits(.isModal)
		.containerIdentifier("screen.settings")
	}

	private var header: some View {
		HStack(spacing: Spacing.s3) {
			if let group {
				ZStack {
					Text("\(group.emoji) \(group.title)")
						.font(.text(.heading, weight: .semibold))
					HStack {
						Button {
							show(nil)
						} label: {
							Label("Settings", systemImage: "chevron.left")
						}
						.buttonStyle(.plain)
						.foregroundStyle(.accent)
						.accessibilityIdentifier("settings.back")
						Spacer()
					}
				}
			} else {
				Text("Settings")
					.font(.text(.heading, weight: .semibold))
				searchField
			}
		}
		.padding(.horizontal, Spacing.s5)
		.frame(height: 52)
	}

	private var searchField: some View {
		HStack(spacing: Spacing.s2) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.textTertiary)
				.accessibilityHidden(true)
			TextField("Search settings", text: $query)
				.textFieldStyle(.plain)
				.focused($isSearchFocused)
				.accessibilityIdentifier("settings.search")
			if !query.isEmpty {
				Button {
					query = ""
				} label: {
					Image(systemName: "xmark.circle.fill").foregroundStyle(.textTertiary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Clear search")
			}
		}
		.padding(.horizontal, Spacing.s3)
		.frame(height: 30)
		.background(.surfaceControl, in: .rect(cornerRadius: Radius.control))
		.overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.edgeControl) }
	}

	@ViewBuilder private var index: some View {
		let results = SettingsCatalog.search(query, groups: groups)
		ScrollView {
			VStack(spacing: Spacing.s2) {
				if query.trimmingCharacters(in: .whitespaces).isEmpty {
					ForEach(groups) { group in
						SettingsGroupRow(emoji: group.emoji, title: group.title, detail: group.summary) { show(group) }
							.accessibilityIdentifier("settings.group.\(group.rawValue)")
					}
				} else if results.isEmpty {
					Text("No settings match \"\(query)\"")
						.foregroundStyle(.textSecondary)
						.frame(maxWidth: .infinity)
						.padding(.top, Spacing.s6)
						.accessibilityIdentifier("settings.noResults")
				} else {
					ForEach(results) { result in
						SettingsGroupRow(emoji: result.group.emoji, title: result.title, detail: result.target == nil ? result.group.summary : result.group.title) {
							show(result.group, target: result.target)
						}
						.accessibilityIdentifier("settings.result.\(result.id)")
					}
				}
			}
			.padding(Spacing.s4)
		}
		.defaultFocus($isSearchFocused, true)
		.onAppear { isSearchFocused = true }
	}

	private func page(_ group: SettingsGroup) -> some View {
		ScrollViewReader { proxy in
			ScrollView {
				content(for: group)
			}
			.task(id: pendingTarget) {
				guard let target = pendingTarget else { return }
				// The page has to finish sliding in before the scroll lands.
				try? await Task.sleep(for: .seconds(Motion.push.duration(reduceMotion: reduceMotion) * Motion.timeScale))
				proxy.scrollTo(target, anchor: .center)
				highlight = target
				pendingTarget = nil
				try? await Task.sleep(for: .seconds(Motion.Duration.highlight * Motion.timeScale))
				if highlight == target { highlight = nil }
			}
		}
	}

	@ViewBuilder private func content(for group: SettingsGroup) -> some View {
		switch group {
		case .backups:
			if let settings = model.settings {
				BackupSettingsView(settings: settings)
			}
		case .actual:
			ActualSettingsView(model: model)
		case .appearance:
			AppearanceSettingsView()
		case .assistant:
			if let assistant {
				AssistantSettingsView(settings: assistant)
			}
		}
	}

	/// The direction is set one turn before the page changes, so the page that
	/// leaves uses it too.
	private func show(_ next: SettingsGroup?, target: String? = nil) {
		goingBack = next == nil
		Task { @MainActor in
			pendingTarget = target
			group = next
			if next != nil { isCardFocused = true }
		}
	}

	private func close() {
		model.isSettingsShown = false
	}
}

private struct SettingsGroupRow: View {
	let emoji: String
	let title: String
	let detail: String
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.s3) {
				Text(emoji)
					.font(.system(size: 22))
					.frame(width: 36, height: 36)
					.background(.surfaceControl, in: .rect(cornerRadius: Radius.control))
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 2) {
					Text(title).font(.text(.body, weight: .semibold))
					Text(detail)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
				Spacer(minLength: Spacing.s3)
				Image(systemName: "chevron.right")
					.foregroundStyle(.textTertiary)
					.accessibilityHidden(true)
			}
			.padding(.horizontal, Spacing.s3)
			.frame(minHeight: 56)
			.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
	}
}

private struct ActualSettingsView: View {
	let model: WorkspaceModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack(spacing: Spacing.s3) {
				Button("Import from Actual…") { model.isImportPanelShown = true }
					.settingsTarget("actual.import")
				Button("Export to Actual…") {
					Task { await ExportPanel.run(for: model) }
				}
				.disabled(!model.canExport)
				.settingsTarget("actual.export")
			}
			.controlSize(.large)
		}
		.padding(Spacing.s5)
		.frame(maxWidth: 640, alignment: .leading)
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

private struct AppearanceSettingsView: View {
	@AppStorage(AppearanceSetting.storageKey) private var appearance = AppearanceSetting.system

	var body: some View {
		GroupedRows {
			LabeledRow("Appearance") {
				Picker("Appearance", selection: $appearance) {
					ForEach(AppearanceSetting.allCases, id: \.self) { setting in
						Text(setting.title).tag(setting)
					}
				}
				.pickerStyle(.segmented)
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("settings.appearance")
			}
			.settingsTarget("appearance.mode")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Accent") {
				AccentPicker()
			}
			.settingsTarget("appearance.accent")
		}
		.padding(Spacing.s5)
		.frame(maxWidth: 640, alignment: .leading)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onChange(of: appearance) { _, setting in setting.apply() }
	}
}
