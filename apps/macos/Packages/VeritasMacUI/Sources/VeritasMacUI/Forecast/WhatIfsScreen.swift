import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What-ifs (R-FC-2): each what-if with its events, which Forecast can
/// compare against the baseline. An event dated in the past stays, flagged,
/// until it is re-dated or removed (D67).
struct WhatIfsScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: WhatIfsModel
	@State private var isCreating = false
	@State private var renaming: ScenarioSummary?
	@State private var deleting: ScenarioSummary?
	@State private var editing: EventEditing?
	@State private var opened: ScenarioSummary?
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: WhatIfsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? WhatIfsModel(workspace: workspace))
	}

	var body: some View {
		PageScaffold(explainer: model.scenarios.isEmpty ? nil : ForecastWords.whatIfsExplainer) {
			EmptyView()
		} sections: {
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: Spacing.s4, alignment: .top)], spacing: Spacing.s4) {
				ForEach(model.scenarios, id: \.id) { scenario in
					WhatIfCard(
						model: model,
						scenario: scenario,
						open: { opened = scenario },
						rename: { renaming = scenario },
						delete: { deleting = scenario },
						addEvent: { editing = EventEditing(scenario: scenario, event: nil) }
					)
				}
			}
		}
		.loads(!model.hasLoaded, failure: model.failure, in: workspace) { await model.load() }
		.overlay {
			if model.hasLoaded, model.failure == nil, model.scenarios.isEmpty {
				EmptyState(titles: DelightWords.Empty.whatIfsTitles, symbol: "arrow.triangle.branch", message: DelightWords.Empty.whatIfsMessage) {
					Button("New What-If") { isCreating = true }
						.buttonStyle(.primary)
						.disabled(model.isReadOnly)
				}
				.containerIdentifier("whatIfs.empty")
			}
		}
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Button { isCreating = true } label: {
					Label("New What-If", systemImage: "plus")
				}
				.buttonStyle(.primary)
				.labelStyle(.titleAndIcon)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("whatIfs.new")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.takeover(isPresented: $isCreating, size: .medium) { NewWhatIfSheet(model: model) }
		.takeover(item: $renaming, size: .small) { RenameWhatIfSheet(model: model, scenario: $0) }
		.takeover(item: $opened, size: .medium) { WhatIfEventsSheet(model: model, id: $0.id, name: $0.name) }
		.takeover(item: $editing, size: .medium) { EventSheet(model: model, editing: $0) }
		.takeoverConfirm(
			item: $deleting,
			title: { "Delete \($0.name)?" },
			message: { ForecastWords.deleteConsequence(events: $0.events.count) }
		) { scenario in
			ConfirmButton("Delete What-If", role: .destructive) { guard !NSEvent.isRepeatClick() else { return }; Task { _ = await model.delete(scenario.id) } }
				.accessibilityIdentifier("whatIfs.delete.confirm")
		}
		.task(id: workspace.changeCount) { await model.load() }
		.containerIdentifier("screen.whatIfs")
	}
}

extension ScenarioSummary: @retroactive Identifiable {}

/// The event the editor sheet adds to or changes in one what-if.
struct EventEditing: Identifiable {
	let scenario: ScenarioSummary
	let event: ScenarioEventItem?

	var id: String { "\(scenario.id).\(event?.id ?? "new")" }
}

/// One idea: what changes, and what it does to net worth by the far end of the
/// forecast. Clicking it opens its events.
private struct WhatIfCard: View {
	let model: WhatIfsModel
	let scenario: ScenarioSummary
	let open: () -> Void
	let rename: () -> Void
	let delete: () -> Void
	let addEvent: () -> Void

	private var isCompared: Bool { model.isCompared(scenario.id) }
	private var past: Int { scenario.events.count(where: \.inThePast) }

	private var summary: String {
		guard let first = scenario.events.first(where: { !$0.inThePast }) ?? scenario.events.first else {
			return "Add an event, like a purchase or a raise, to see how it changes the forecast."
		}
		let sentence = model.words.sentence(first.change)
		return scenario.events.count > 1 ? "\(sentence), \(ForecastWords.more(scenario.events.count - 1))" : sentence
	}

	private var effect: String? {
		scenario.events.isEmpty ? nil : model.differences[scenario.id].flatMap(model.words.effect)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Button(action: open) {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(scenario.name)
						.font(.text(.heading, weight: .semibold))
						.foregroundStyle(.textPrimary)
						.lineLimit(2)
						.padding(.trailing, Spacing.s6)
					Text(summary)
						.foregroundStyle(.textSecondary)
						.lineLimit(3)
					if let effect {
						Text(effect).font(.figures(.body, weight: .semibold)).foregroundStyle(.textPrimary)
					}
					if past > 0 {
						Label(ForecastWords.inThePast(past), systemImage: "clock.arrow.circlepath")
							.font(.text(.caption))
							.foregroundStyle(.moneyLow)
					}
				}
				.multilineTextAlignment(.leading)
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.accessibilityIdentifier("whatIfs.open.\(scenario.id)")
			Button(isCompared ? ForecastWords.stopComparing : ForecastWords.compare) { model.setCompared(scenario.id, !isCompared) }
				.buttonStyle(.ghost)
				.padding(.leading, -Spacing.s2)
				.disabled(!isCompared && !model.canCompareMore)
				.help(isCompared || model.canCompareMore ? "" : "You can compare up to \(ForecastModel.maxCompared) what-ifs at once.")
				.accessibilityLabel("\(isCompared ? ForecastWords.stopComparing : ForecastWords.compare), \(scenario.name)")
				.accessibilityIdentifier("whatIfs.compare.\(scenario.id)")
		}
		.padding(Spacing.s4)
		.cardSurface()
		.overlay(alignment: .topTrailing) {
			MoreMenu("Actions for \(scenario.name)", identifier: "whatIfs.actions.\(scenario.id)") {
				Button(ForecastWords.editEvents, action: open)
				Button(ForecastWords.addEvent, action: addEvent)
				Divider()
				Button("Rename…", action: rename)
				Button("Delete…", role: .destructive, action: delete)
			}
			.disabled(model.isReadOnly)
			.padding(Spacing.s2)
		}
		.containerIdentifier("whatIfs.card.\(scenario.id)")
	}
}

/// The events behind a what-if, where each one is changed or taken out.
private struct WhatIfEventsSheet: View {
	let model: WhatIfsModel
	let id: String
	let name: String
	@State private var editing: EventEditing?
	@Environment(\.dismissTakeover) private var dismiss

	private var scenario: ScenarioSummary? { model.scenarios.first { $0.id == id } }

	var body: some View {
		TakeoverDialog(scenario?.name ?? name) {
			GroupedRows {
				if let scenario {
					if scenario.events.isEmpty {
						Text("Add an event, like a purchase or a raise, to see how it changes the forecast.")
							.foregroundStyle(.textSecondary)
							.fixedSize(horizontal: false, vertical: true)
							.frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
							.padding(.horizontal, Spacing.s4)
					}
					ForEach(Array(scenario.events.enumerated()), id: \.element.id) { index, event in
						if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
						EventRow(model: model, scenario: scenario, event: event) {
							editing = EventEditing(scenario: scenario, event: event)
						}
					}
				}
			}
			.containerIdentifier("whatIfs.events.\(id)")
		} footer: {
			Button(ForecastWords.addEvent) {
				if let scenario { editing = EventEditing(scenario: scenario, event: nil) }
			}
			.buttonStyle(.secondary)
			.disabled(model.isReadOnly || scenario == nil)
			.accessibilityIdentifier("whatIfs.addEvent.\(id)")
			Button("Done") { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("whatIfs.events.done")
		}
		.takeover(item: $editing, size: .medium) { EventSheet(model: model, editing: $0) }
		.containerIdentifier("sheet.whatIfEvents")
	}
}

private struct EventRow: View {
	let model: WhatIfsModel
	let scenario: ScenarioSummary
	let event: ScenarioEventItem
	let edit: () -> Void

	var body: some View {
		HStack(spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(model.words.sentence(event.change))
					.foregroundStyle(event.inThePast ? Color.textSecondary : Color.textPrimary)
					.fixedSize(horizontal: false, vertical: true)
				if event.inThePast {
					Label("In the past", systemImage: "clock.arrow.circlepath")
						.font(.text(.caption))
						.foregroundStyle(.moneyLow)
				}
			}
			Spacer(minLength: Spacing.s4)
			Button("Edit", action: edit)
				.buttonStyle(.ghost)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("whatIfs.event.edit.\(event.id)")
			MoreMenu("Actions for \(model.words.sentence(event.change))", identifier: "whatIfs.event.more.\(event.id)") {
				Button("Remove", role: .destructive) { guard !NSEvent.isRepeatClick() else { return }; Task { _ = await model.remove(event.id, from: scenario.id) } }
					.accessibilityIdentifier("whatIfs.event.remove.\(event.id)")
			}
			.disabled(model.isReadOnly)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: 44)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("whatIfs.event.\(event.id)")
	}
}
