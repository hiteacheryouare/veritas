import SwiftUI
import VeritasDesign
import VeritasKit

/// Settings as a dialog over the workspace: sections down the left, the open
/// section on the right and a search box that replaces it with results. The page
/// behind blurs and darkens (`WorkspaceView`). Esc, the close button or a click
/// outside closes it.
///
/// It stays in the view tree while hidden, so the scrim and the card are each
/// inserted and removed on their own and their transitions play.
struct SettingsPopup: View {
	@Bindable var model: WorkspaceModel
	var isShown = true
	private let firstGroup: SettingsGroup
	@Environment(AssistantSettings.self) private var assistant: AssistantSettings?
	@State private var group = SettingsGroup.appearance
	@State private var query = ""
	@State private var pendingTarget: String?
	@State private var highlight: String?
	@FocusState private var isSearchFocused: Bool
	@FocusState private var isCardFocused: Bool
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	init(model: WorkspaceModel, isShown: Bool = true, group: SettingsGroup = .appearance) {
		self.model = model
		self.isShown = isShown
		firstGroup = group
		_group = State(initialValue: group)
	}

	private var groups: [SettingsGroup] {
		SettingsGroup.allCases
	}

	private var hasAssistant: Bool {
		guard let assistant else { return false }
		if case .unavailable = assistant.availability { return false }
		return true
	}

	private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

	var body: some View {
		ZStack {
			if isShown {
				Rectangle()
					.fill(Color.surfaceScrim)
					.overlay { if reduceTransparency { Rectangle().fill(Color.surfaceScrim) } }
					.contentShape(.rect)
					.onTapGesture(perform: close)
					.motionTransition(.scrim)
					.accessibilityHidden(true)
				card
					.motionTransition(.dialog)
					.onDisappear {
						query = ""
						group = firstGroup
					}
			}
		}
		.motion(.overlay, value: isShown)
		.background {
			if isShown {
				Button("Close settings", action: close)
					.keyboardShortcut(.cancelAction)
					.opacity(0)
					.accessibilityHidden(true)
			}
		}
	}

	private var card: some View {
		HStack(spacing: 0) {
			sidebar
			Divider()
			VStack(spacing: 0) {
				header
				Divider()
				pane
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.clipped()
			}
		}
		.frame(width: 800, height: 540)
		.background(.surfaceRaised, in: .rect(cornerRadius: Radius.sheet))
		.clipShape(.rect(cornerRadius: Radius.sheet))
		.overlay { RoundedRectangle(cornerRadius: Radius.sheet).strokeBorder(Color.edgeGrouped) }
		.shadow(color: .shadow, radius: 32, y: 12)
		.environment(\.settingsHighlight, highlight)
		.focusable()
		.focusEffectDisabled()
		.focused($isCardFocused)
		.defaultFocus($isSearchFocused, true)
		.onAppear {
			isSearchFocused = true
			openRequestedTarget()
		}
		.onChange(of: model.settingsTarget) { openRequestedTarget() }
		.accessibilityAddTraits(.isModal)
		.containerIdentifier("screen.settings")
	}

	private var sidebar: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			searchField
			VStack(alignment: .leading, spacing: 2) {
				ForEach(groups) { entry in
					SettingsSidebarRow(group: entry, isSelected: entry == group && !isSearching) { show(entry) }
				}
			}
			Spacer(minLength: 0)
		}
		.padding(Spacing.s3)
		.frame(width: 252)
		.frame(maxHeight: .infinity)
		.background(.surfaceWindow)
	}

	private var header: some View {
		HStack(spacing: Spacing.s3) {
			Text(isSearching ? "Search results" : group.title)
				.font(.text(.title, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			Spacer()
			Button(action: close) {
				Image(systemName: "xmark")
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(.textSecondary)
					.frame(width: 26, height: 26)
					.background(.surfaceControl, in: .circle)
					.overlay { Circle().strokeBorder(Color.edgeControl) }
					.contentShape(.circle)
			}
			.buttonStyle(.plain)
			.help("Close (Esc)")
			.accessibilityLabel("Close settings")
			.accessibilityIdentifier("settings.close")
		}
		.padding(.horizontal, Spacing.s5)
		.frame(height: 56)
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

	@ViewBuilder private var pane: some View {
		if isSearching {
			results
		} else {
			page(group)
				.id(group)
				.motionTransition(.fade)
		}
	}

	private var results: some View {
		let hits = SettingsCatalog.search(query, groups: groups, format: model.format, hasCurrency: model.overview?.currencyCode != nil)
			.filter { assistant != nil || $0.target != "assistant.toggle" }
		return ScrollView {
			VStack(spacing: Spacing.s2) {
				if hits.isEmpty {
					Text("No settings match \"\(query)\"")
						.foregroundStyle(.textSecondary)
						.frame(maxWidth: .infinity)
						.padding(.top, Spacing.s6)
						.accessibilityIdentifier("settings.noResults")
				} else {
					ForEach(hits) { result in
						SettingsResultRow(group: result.group, title: result.title, detail: result.target == nil ? result.group.summary(hasAssistant: hasAssistant) : result.group.title) {
							show(result.group, target: result.target)
						}
						.accessibilityIdentifier("settings.result.\(result.id)")
					}
				}
			}
			.padding(Spacing.s4)
		}
	}

	private func page(_ group: SettingsGroup) -> some View {
		ScrollViewReader { proxy in
			ScrollView {
				content(for: group)
			}
			.task(id: pendingTarget) {
				guard let target = pendingTarget else { return }
				try? await Task.sleep(for: .seconds(Motion.Duration.fast * Motion.timeScale))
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
		case .appearance:
			AppearanceSettingsView()
		case .sidebar:
			SidebarSettingsView()
		case .budget:
			BudgetScreenSettingsView(model: model)
		case .dates:
			DatesAndNumbersSettingsView(model: model)
		case .nudges:
			NudgesSettingsView(model: model)
		case .backups:
			if let settings = model.settings {
				BackupSettingsView(settings: settings)
			}
		case .storage:
			StorageSettingsView(model: model)
		case .importExport:
			ImportExportSettingsView(model: model)
		case .assistant:
			VStack(spacing: 0) {
				if let assistant {
					AssistantSettingsView(settings: assistant)
				}
				OtherAIAppsSettingsView(model: model)
			}
		}
	}

	private func show(_ next: SettingsGroup, target: String? = nil) {
		query = ""
		Task { @MainActor in
			pendingTarget = target
			group = next
			isCardFocused = true
		}
	}

	private func close() {
		model.isSettingsShown = false
	}

	/// A menu item such as Magic Money › AI Settings… opens Settings on its row.
	private func openRequestedTarget() {
		guard isShown, let target = model.settingsTarget else { return }
		model.settingsTarget = nil
		guard let entry = SettingsCatalog.entries().first(where: { $0.target == target }) else { return }
		show(entry.group, target: target)
	}
}

private struct SettingsSidebarRow: View {
	let group: SettingsGroup
	let isSelected: Bool
	let action: () -> Void
	@State private var isHovering = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.s3) {
				Image(systemName: group.symbol)
					.font(.system(size: 13, weight: .medium))
					.frame(width: 20)
					.accessibilityHidden(true)
				Text(group.title)
					.font(.text(.body, weight: isSelected ? .semibold : .regular))
					.lineLimit(1)
				Spacer(minLength: 0)
			}
			.foregroundStyle(isSelected ? .textPrimary : .textSecondary)
			.padding(.horizontal, Spacing.s3)
			.frame(height: 32)
			.background(isSelected ? Color.surfaceSelected : isHovering ? Color.surfaceHover : .clear, in: .rect(cornerRadius: Radius.control))
			.contentShape(.rect(cornerRadius: Radius.control))
			.motion(.instant, value: isHovering)
		}
		.buttonStyle(.plain)
		.onHover { isHovering = $0 }
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("settings.group.\(group.rawValue)")
	}
}

private struct SettingsResultRow: View {
	let group: SettingsGroup
	let title: String
	let detail: String
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.s3) {
				Image(systemName: group.symbol)
					.font(.system(size: 15, weight: .medium))
					.foregroundStyle(.textSecondary)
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
