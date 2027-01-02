import SwiftUI
import VeritasDesign
import VeritasKit

extension View {
	func settingsPage() -> some View {
		padding(Spacing.s5)
			.frame(maxWidth: 640, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .leading)
	}
}

struct DatesAndNumbersSettingsView: View {
	@Bindable var model: WorkspaceModel
	@State private var currencies: [CurrencyOption] = []
	@AppStorage(DatePreferences.formatKey, store: AppPreferences.store) private var dateFormat = DatePreferences.Format.system
	@AppStorage(DatePreferences.weekStartKey, store: AppPreferences.store) private var weekStart = DatePreferences.WeekStart.system
	@AppStorage(DatePreferences.fiscalYearStartKey, store: AppPreferences.store) private var fiscalYearStart = 1

	private var currencyCode: String { model.overview?.currencyCode ?? "" }

	private var currencyChoices: [CurrencyOption] {
		let none = CurrencyOption(code: "", name: "None", symbol: "", numberStyle: .commaDot)
		let listed = currencies.filter { !$0.code.isEmpty }
		return [none] + (listed.isEmpty && !currencyCode.isEmpty ? [CurrencyOption(code: currencyCode, name: currencyCode, symbol: "", numberStyle: .commaDot)] : listed)
	}

	var body: some View {
		GroupedRows {
			LabeledRow("Currency") {
				Picker("Currency", selection: Binding(get: { currencyCode }, set: { code in Task { await model.setCurrency(code) } })) {
					ForEach(currencyChoices) { currency in
						Text(currency.menuTitle).tag(currency.code)
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(model.readOnly != nil)
				.accessibilityIdentifier("settings.currency")
			}
			.settingsTarget("budget.currency")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Number format") {
				Picker("Number format", selection: Binding(get: { model.numberStyle }, set: { style in Task { await model.setNumberFormat(style) } })) {
					ForEach(FormatChoices.numberStyles, id: \.self) { style in
						Text(FormatChoices.numberFormatLabel(style, hidesDecimals: model.format.hidesDecimals)).tag(style)
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(model.readOnly != nil)
				.accessibilityIdentifier("settings.numberFormat")
			}
			.settingsTarget("budget.numberFormat")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Hide decimal places") {
				Toggle("Hide decimal places", isOn: Binding(get: { model.format.hidesDecimals }, set: { hidden in Task { await model.setHideFraction(hidden) } }))
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.disabled(model.readOnly != nil)
					.accessibilityIdentifier("settings.hideDecimals")
			}
			.settingsTarget("budget.hideDecimals")
			Divider().padding(.leading, Spacing.s4)
			if !currencyCode.isEmpty {
				LabeledRow("Symbol position") {
					Picker("Symbol position", selection: Binding(get: { model.format.symbolFirst }, set: { first in Task { await model.setSymbolFirst(first) } })) {
						ForEach([true, false], id: \.self) { first in
							Text(FormatChoices.symbolPositionLabel(symbolFirst: first, symbol: model.format.currencySymbol, space: model.format.symbolSpace)).tag(first)
						}
					}
					.labelsHidden()
					.fixedSize()
					.disabled(model.readOnly != nil)
					.accessibilityIdentifier("settings.symbolPosition")
				}
				.settingsTarget("budget.symbolPosition")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Add space between amount and symbol") {
					Toggle("Add space between amount and symbol", isOn: Binding(get: { model.format.symbolSpace }, set: { space in Task { await model.setSymbolSpace(space) } }))
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.disabled(model.readOnly != nil)
						.accessibilityIdentifier("settings.symbolSpace")
				}
				.settingsTarget("budget.symbolSpace")
				Divider().padding(.leading, Spacing.s4)
			}
			LabeledRow("Date format") {
				Picker("Date format", selection: $dateFormat) {
					ForEach(DatePreferences.Format.allCases) { Text($0.title).tag($0) }
				}
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("settings.dateFormat")
			}
			.settingsTarget("dates.format")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("First day of the week") {
				Picker("First day of the week", selection: $weekStart) {
					ForEach(DatePreferences.WeekStart.allCases) { Text($0.title).tag($0) }
				}
				.labelsHidden()
				.fixedSize()
				.help("The day calendars start their weeks, including the dashboard's calendar card and Wrapped.")
				.accessibilityIdentifier("settings.weekStart")
			}
			.settingsTarget("dates.weekStart")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Fiscal year starts in") {
				Picker("Fiscal year starts in", selection: $fiscalYearStart) {
					ForEach(1...12, id: \.self) { Text(DatePreferences.monthName($0)).tag($0) }
				}
				.labelsHidden()
				.fixedSize()
				.help("Year and Quarter ranges in reports start in this month. Tax and Wrapped stay on the calendar year.")
				.accessibilityIdentifier("settings.fiscalYear")
			}
			.settingsTarget("dates.fiscalYear")
		}
		.settingsPage()
		.task { currencies = await model.currencyOptions() }
	}
}

struct SidebarSettingsView: View {
	@AppStorage(SidebarLayout.orderKey, store: AppPreferences.store) private var order = ""
	@AppStorage(SidebarLayout.hiddenKey, store: AppPreferences.store) private var hidden = ""
	@AppStorage(SidebarLayout.startScreenKey, store: AppPreferences.store) private var startScreen = ""

	private var layout: SidebarLayout { SidebarLayout(order: order, hidden: hidden, startScreen: startScreen) }

	private func change(_ edit: (inout SidebarLayout) -> Void) {
		var next = layout
		edit(&next)
		order = next.order.map(\.rawValue).joined(separator: ",")
		hidden = Screen.sections.filter(next.hidden.contains).map(\.rawValue).joined(separator: ",")
		startScreen = next.startScreen.rawValue
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionHeader("Sections")
				GroupedRows {
					ForEach(Array(layout.order.enumerated()), id: \.element) { index, screen in
						if index > 0 { Divider().padding(.leading, Spacing.s4) }
						SidebarSectionRow(
							screen: screen,
							isShown: !layout.isHidden(screen),
							canHide: layout.visible.count > 1 || layout.isHidden(screen),
							canMoveUp: layout.canMove(screen, by: -1),
							canMoveDown: layout.canMove(screen, by: 1),
							setShown: { shown in change { $0.setHidden(screen, !shown) } },
							move: { offset in Motion.perform(.settle) { change { $0.move(screen, by: offset) } } }
						)
					}
				}
				.settingsTarget("sidebar.sections")
			}
			GroupedRows {
				LabeledRow("Start on") {
					Picker("Start on", selection: Binding(get: { layout.start }, set: { screen in change { $0.startScreen = screen } })) {
						ForEach(layout.visible, id: \.self) { Text($0.title).tag($0) }
					}
					.labelsHidden()
					.fixedSize()
					.help("The screen new windows and newly opened budgets start on.")
					.accessibilityIdentifier("settings.startScreen")
				}
				.settingsTarget("sidebar.startScreen")
			}
		}
		.settingsPage()
	}
}

private struct SidebarSectionRow: View {
	let screen: Screen
	let isShown: Bool
	let canHide: Bool
	let canMoveUp: Bool
	let canMoveDown: Bool
	let setShown: (Bool) -> Void
	let move: (Int) -> Void

	var body: some View {
		HStack(spacing: Spacing.s3) {
			Toggle(isOn: Binding(get: { isShown }, set: setShown)) {
				Label(screen.title, systemImage: screen.symbol)
					.labelStyle(SidebarIconLabelStyle())
			}
			.toggleStyle(.checkbox).veritasToggle()
			.disabled(isShown && !canHide)
			.help(isShown && !canHide ? "The sidebar keeps at least one section." : isShown ? "Hide \(screen.title) from the sidebar" : "Show \(screen.title) in the sidebar")
			.accessibilityIdentifier("settings.sidebar.\(screen.rawValue).shown")
			Spacer(minLength: Spacing.s3)
			Button { move(-1) } label: { Image(systemName: "chevron.up") }
				.buttonStyle(.icon)
				.disabled(!canMoveUp)
				.help("Move \(screen.title) up")
				.accessibilityLabel("Move \(screen.title) Up")
				.accessibilityIdentifier("settings.sidebar.\(screen.rawValue).up")
			Button { move(1) } label: { Image(systemName: "chevron.down") }
				.buttonStyle(.icon)
				.disabled(!canMoveDown)
				.help("Move \(screen.title) down")
				.accessibilityLabel("Move \(screen.title) Down")
				.accessibilityIdentifier("settings.sidebar.\(screen.rawValue).down")
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: Size.row)
	}
}

struct BudgetScreenSettingsView: View {
	@Bindable var model: WorkspaceModel
	@AppStorage(BudgetPreferences.defaultMonthKey, store: AppPreferences.store) private var defaultMonth = BudgetPreferences.DefaultMonth.current
	@AppStorage(BudgetPreferences.showsSpentKey, store: AppPreferences.store) private var showsSpent = true
	@AppStorage(BudgetPreferences.showsBarsKey, store: AppPreferences.store) private var showsBars = true
	@AppStorage(BudgetPreferences.groupsStartCollapsedKey, store: AppPreferences.store) private var groupsStartCollapsed = false

	var body: some View {
		GroupedRows {
			LabeledRow("Open on") {
				Picker("Open on", selection: $defaultMonth) {
					ForEach(BudgetPreferences.DefaultMonth.allCases) { Text($0.title).tag($0) }
				}
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("settings.defaultMonth")
			}
			.settingsTarget("budget.defaultMonth")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Show the Spent column") {
				Toggle("Show the Spent column", isOn: $showsSpent)
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.accessibilityIdentifier("settings.showsSpent")
			}
			.settingsTarget("budget.showsSpent")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Show progress bars") {
				Toggle("Show progress bars", isOn: $showsBars)
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.help("The bar beside each envelope that shows how much is left.")
					.accessibilityIdentifier("settings.showsBars")
			}
			.settingsTarget("budget.showsBars")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Dense rows") {
				Toggle("Dense rows", isOn: Binding(get: { model.isDense }, set: { model.setDense($0) }))
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.help("Fit more envelopes on the Budget screen (⇧⌘D).")
					.accessibilityIdentifier("settings.dense")
			}
			.settingsTarget("layout.dense")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Start with groups collapsed") {
				Toggle("Start with groups collapsed", isOn: $groupsStartCollapsed)
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.help("Each time a budget opens, its groups start folded so only their totals show.")
					.accessibilityIdentifier("settings.groupsCollapsed")
			}
			.settingsTarget("budget.groupsCollapsed")
			Divider().padding(.leading, Spacing.s4)
			LabeledRow("Show hidden envelopes") {
				Toggle("Show hidden envelopes", isOn: $model.showsHiddenEnvelopes)
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.accessibilityIdentifier("settings.showHidden")
			}
			.settingsTarget("budget.hidden")
		}
		.settingsPage()
	}
}

struct NudgesSettingsView: View {
	let model: WorkspaceModel
	@FocusedValue(\.tour) private var tour
	@AppStorage(ToBudgetCelebration.storageKey) private var celebrates = true
	@AppStorage(Celebrations.monthCoveredKey, store: AppPreferences.store) private var glowsWhenCovered = true
	@AppStorage(Celebrations.goalReachedKey, store: AppPreferences.store) private var celebratesGoals = true
	@AppStorage(Celebrations.loanPaidOffKey, store: AppPreferences.store) private var postmarksLoans = true
	@AppStorage(Celebrations.giftCardSpentKey, store: AppPreferences.store) private var postmarksGiftCards = true
	@AppStorage(NudgePreferences.billRemindersKey, store: AppPreferences.store) private var remindsAboutBills = true
	@AppStorage(NudgePreferences.billReminderDaysKey, store: AppPreferences.store) private var billReminderDays = 3
	@AppStorage(ExperienceLevel.storageKey, store: AppPreferences.store) private var experience = ExperienceLevel.default

	private var celebrateTitle: String { SettingsCatalog.celebrateTitle(format: model.format) }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			GroupedRows {
				LabeledRow(celebrateTitle) {
					Toggle(celebrateTitle, isOn: $celebrates)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.help("Fine lines weave a ring around the check the first time it happens each month.")
						.accessibilityIdentifier("settings.celebrate")
				}
				.settingsTarget("budget.celebrate")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow(Celebrations.monthCoveredTitle) {
					Toggle(Celebrations.monthCoveredTitle, isOn: $glowsWhenCovered)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.help("An envelope's bar glows once when it's no longer overspent.")
						.accessibilityIdentifier("settings.monthCovered")
				}
				.settingsTarget("nudges.monthCovered")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow(Celebrations.goalReachedTitle) {
					Toggle(Celebrations.goalReachedTitle, isOn: $celebratesGoals)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.help("The goal's ring closes and turns over to show its medal.")
						.accessibilityIdentifier("settings.goalReached")
				}
				.settingsTarget("nudges.goalReached")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow(Celebrations.loanPaidOffTitle) {
					Toggle(Celebrations.loanPaidOffTitle, isOn: $postmarksLoans)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.help(Celebrations.loanPaidOffHelp)
						.accessibilityIdentifier("settings.loanPaidOff")
				}
				.settingsTarget("nudges.loanPaidOff")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow(Celebrations.giftCardSpentTitle) {
					Toggle(Celebrations.giftCardSpentTitle, isOn: $postmarksGiftCards)
						.toggleStyle(.switch).veritasToggle()
						.labelsHidden()
						.help(Celebrations.giftCardSpentHelp)
						.accessibilityIdentifier("settings.giftCardSpent")
				}
				.settingsTarget("nudges.giftCardSpent")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("Bill reminders") {
					HStack(spacing: Spacing.s2) {
						if remindsAboutBills {
							Picker("Days ahead", selection: $billReminderDays) {
								ForEach(NudgePreferences.billReminderDayChoices, id: \.self) { days in
									Text(days == 1 ? "Due tomorrow" : "Due in \(days) days").tag(days)
								}
							}
							.labelsHidden()
							.fixedSize()
							.accessibilityIdentifier("settings.billReminderDays")
						}
						Toggle("Bill reminders", isOn: $remindsAboutBills)
							.toggleStyle(.switch).veritasToggle()
							.labelsHidden()
							.help("When a budget opens, a banner names the bills and other payments due soon, and any that were missed.")
							.accessibilityIdentifier("settings.billReminders")
					}
				}
				.settingsTarget("nudges.bills")
			}
			VStack(alignment: .leading, spacing: Spacing.s2) {
				GroupedRows {
					LabeledRow("Explanations and hints") {
						Picker("Explanations and hints", selection: $experience) {
							ForEach(ExperienceLevel.allCases) { Text($0.title).tag($0) }
						}
						.labelsHidden()
						.fixedSize()
						.accessibilityIdentifier("settings.experience")
						.onChange(of: experience) { DetailsKind.forgetChoices() }
					}
					.settingsTarget("nudges.experience")
				}
				Text(experience.detail)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.padding(.horizontal, Spacing.s4)
					.accessibilityIdentifier("settings.experience.detail")
			}
			GroupedRows {
				LabeledRow("Tour of the Budget screen") {
					Button("Show Tour") {
						guard let tour else { return }
						model.isSettingsShown = false
						Task { tour.replay(await model.tourBudget()) }
					}
					.buttonStyle(.secondary)
					.disabled(tour == nil || model.phase != .open)
					.accessibilityIdentifier("settings.showTour")
				}
				.settingsTarget("nudges.tour")
				Divider().padding(.leading, Spacing.s4)
				LabeledRow("First-time hints") {
					Button("Reset All Hints") { model.resetAllHints() }
						.buttonStyle(.secondary)
						.disabled(!model.canResetHints)
						.accessibilityIdentifier("settings.resetHints")
				}
				.settingsTarget("nudges.hints")
			}
		}
		.settingsPage()
	}
}

struct ImportExportSettingsView: View {
	let model: WorkspaceModel

	private func importing(_ start: () -> Void) {
		model.isSettingsShown = false
		start()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionHeader("Import", subtitle: "Actual and YNAB come in as a new budget. Bank files and CSVs add transactions to this one.")
				GroupedRows {
					row("Actual", detail: "The .zip from Export data in Actual's settings.", action: "Choose File…", id: "settings.import.actual", target: "importExport.actual", enabled: model.phase != .working) {
						importing { model.isImportPanelShown = true }
					}
					Divider().padding(.leading, Spacing.s4)
					row("YNAB", detail: "The plan and register files from YNAB's export.", action: "Choose Files…", id: "settings.import.ynab", target: "importExport.ynab", enabled: model.canImportYnab) {
						importing { model.isYnabPickerShown = true }
					}
					Divider().padding(.leading, Spacing.s4)
					row("Bank file", detail: ImportWords.bankFileDetail(into: model.importTargetAccount?.name), action: "Choose File…", id: "settings.import.bankFile", target: "importExport.bankFile", enabled: model.importTargetAccount != nil) {
						importing { model.isTransactionFilePickerShown = true }
					}
					Divider().padding(.leading, Spacing.s4)
					row("Another app's CSV", detail: "Mint, Monarch, Copilot, or any CSV with an account column.", action: "Choose File…", id: "settings.import.appCsv", target: "importExport.appCsv", enabled: model.canImportAppCsv) {
						importing { model.isAppCsvPickerShown = true }
					}
					Divider().padding(.leading, Spacing.s4)
					row("CSV mappings", detail: "The column layouts saved from earlier CSV imports.", action: "Edit…", id: "settings.import.mappings", target: "importExport.mappings", enabled: model.phase == .open && model.readOnly == nil) {
						importing { model.showCsvMappings() }
					}
				}
			}
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionHeader("Export", subtitle: "A copy of this budget in another format.")
				GroupedRows {
					row("Actual", detail: "A .zip that Actual's Import can open.", action: "Export…", id: "settings.export.actual", target: "importExport.exportActual", enabled: model.canExport) {
						Task { await ExportPanel.saveActual(for: model) }
					}
					Divider().padding(.leading, Spacing.s4)
					row("YNAB CSV", detail: "Plan and register files in YNAB's layout.", action: "Export…", id: "settings.export.ynab", target: "importExport.exportYnab", enabled: model.phase == .open) {
						Task { await ExportPanel.saveYNAB(for: model) }
					}
					Divider().padding(.leading, Spacing.s4)
					row("OFX", detail: "Every account's transactions, for apps that read bank files.", action: "Export…", id: "settings.export.ofx", target: "importExport.exportOfx", enabled: model.phase == .open) {
						Task { await ExportPanel.saveOFX(for: model) }
					}
					Divider().padding(.leading, Spacing.s4)
					row("CSV", detail: "A .zip of spreadsheets, one for each part of the budget, with a README.", action: "Export…", id: "settings.export.csv", target: "importExport.exportCsv", enabled: model.phase == .open) {
						Task { await ExportPanel.saveCSV(for: model) }
					}
					Divider().padding(.leading, Spacing.s4)
					row("JSON", detail: "The whole budget as one file, for scripts and other tools.", action: "Export…", id: "settings.export.json", target: "importExport.exportJson", enabled: model.phase == .open) {
						Task { await ExportPanel.saveJSON(for: model) }
					}
				}
			}
		}
		.settingsPage()
	}

	private func row(_ title: String, detail: String, action: String, id: String, target: String, enabled: Bool, perform: @escaping () -> Void) -> some View {
		HStack(spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(title).font(.text(.body, weight: .medium))
				Text(detail)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: Spacing.s3)
			Button(action, action: perform)
				.buttonStyle(.secondary)
				.disabled(!enabled)
				.accessibilityLabel("\(action.replacing("…", with: "")) \(title)")
				.accessibilityIdentifier(id)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
		.settingsTarget(target)
	}
}

/// Appearance › Seasonal touches: the master switch, one switch per layer
/// under it, and "Pretend it's", which moves only the seasonal layers' clock,
/// never a budget date.
struct SeasonalSettingsRows: View {
	@AppStorage(SeasonalSettings.enabledKey, store: AppPreferences.store) private var enabled = true
	@AppStorage(PretendDay.storageKey, store: AppPreferences.store) private var pretend = PretendDay.real.rawValue
	@State private var stored = SeasonalSettings.stored()

	private var days: [PretendDay] {
		PretendDay.allCases.filter { day in day.rawValue == pretend || (day.layer.map { SeasonalSettings.isOn($0) } ?? true) }
	}

	var body: some View {
		GroupedRows {
			LabeledRow(SeasonalWords.masterTitle) {
				Toggle(SeasonalWords.masterTitle, isOn: $enabled)
					.toggleStyle(.switch).veritasToggle()
					.labelsHidden()
					.help(SeasonalWords.masterHelp)
					.accessibilityIdentifier("settings.seasonal")
			}
			.settingsTarget("appearance.seasonal")
			ForEach(SeasonalLayer.allCases) { layer in
				Divider().padding(.leading, Spacing.s4)
				SeasonalLayerRow(layer: layer)
					.padding(.leading, Spacing.s4)
					.disabled(!enabled)
			}
			Divider().padding(.leading, Spacing.s4)
			LabeledRow(SeasonalWords.pretendTitle) {
				Picker(SeasonalWords.pretendTitle, selection: $pretend) {
					ForEach(days) { Text($0.title).tag($0.rawValue) }
				}
				.labelsHidden()
				.fixedSize()
				.help(SeasonalWords.pretendHelp)
				.accessibilityIdentifier("settings.pretend")
			}
			.settingsTarget("appearance.pretend")
			.disabled(!enabled)
			.onChange(of: pretend) { SeasonalPlays().forgetPreviews() }
			.onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in stored = SeasonalSettings.stored() }
		}
	}
}

private struct SeasonalLayerRow: View {
	let layer: SeasonalLayer
	@AppStorage private var isOn: Bool

	init(layer: SeasonalLayer) {
		self.layer = layer
		_isOn = AppStorage(wrappedValue: SeasonalSettings.defaultIsOn(layer, region: Locale.current.region?.identifier), layer.storageKey, store: AppPreferences.store)
	}

	var body: some View {
		LabeledRow(layer.title) {
			Toggle(layer.title, isOn: $isOn)
				.toggleStyle(.checkbox).veritasToggle()
				.labelsHidden()
				.accessibilityIdentifier("settings.seasonal.\(layer.rawValue)")
		}
	}
}
