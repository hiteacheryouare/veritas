import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The selected register rows' actions, published for the window so the
/// Transactions menu reaches them. A `nil` action is disabled.
struct RegisterActions {
	let makeTransfer: (() -> Void)?
}

extension FocusedValues {
	@Entry var registerActions: RegisterActions?
}

/// One account's register (R-ACC-2, design/mockups/register.html): its
/// balance over time, filters, and every transaction.
struct AccountRegisterScreen: View {
	@Bindable var workspace: WorkspaceModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	let accountID: String
	@State private var room = RegisterRoom.full
	@State private var needsYouHeight: CGFloat = 0
	@State private var register: RegisterModel
	@State private var accounts: AccountsModel
	@State private var editing: TransactionEditorModel?
	@State private var moving: MoveMoneyModel?
	@State private var deleting: [RegisterRow] = []
	@State private var deletingPayments: [RegisterRow] = []
	@State private var reconcile: ReconcileModel?
	@State private var search = ""
	@State private var isChoosingPicture = false
	@State private var isEditingNote = false
	@State private var values: AssetValuesModel
	@State private var valueEditor: AssetValueEditorModel?
	@State private var isShowingValueHistory = false
	@State private var wallet: WalletModel
	@State private var cardForm: CardForm?
	@State private var deletingValue: (value: AssetValue, words: AssetValueDelete)?
	@State private var interest: AccountInterestModel
	@State private var interestSheet: InterestSheet?
	@AppStorage(Celebrations.loanPaidOffKey, store: AppPreferences.store) private var postmarksLoans = true
	@State private var postmarked: Date?
	@Environment(\.effectStarted) private var effectStarted

	init(workspace: WorkspaceModel, accountID: String, register: RegisterModel? = nil, accounts: AccountsModel? = nil, reconcile: ReconcileModel? = nil) {
		self.workspace = workspace
		self.accountID = accountID
		_register = State(initialValue: register ?? RegisterModel(workspace: workspace, scope: .account(accountId: accountID)))
		_accounts = State(initialValue: accounts ?? AccountsModel(workspace: workspace))
		_reconcile = State(initialValue: reconcile)
		_values = State(initialValue: AssetValuesModel(workspace: workspace, accountID: accountID))
		_wallet = State(initialValue: WalletModel(workspace: workspace))
		_interest = State(initialValue: AccountInterestModel(workspace: workspace, accountID: accountID))
	}

	private var showsNeedsYou: Bool { reconcile == nil && (interest.hasFailed || interest.needsAnswer) }
	private var needsYouRoom: CGFloat { showsNeedsYou ? needsYouHeight + Spacing.s3 : 0 }

	private func open(_ destination: InterestDestination) {
		switch destination {
		case .loanDetails(let opening):
			interestSheet = .loanDetails(LoanDetailsModel(workspace: workspace, accountID: accountID, accountName: name ?? "", opening: opening))
		case .findRate:
			openInterest { await InterestSheet.findRate(for: $0, in: workspace) }
		case .split(let payment):
			Task {
				let id = payment.transactionId
				if let row = await workspace.report({ try await $0.registerRow(id) }) {
					moving = MoveMoneyModel(workspace: workspace, fromID: accountID, editing: row, splitting: payment)
				}
			}
		}
	}

	private func openInterest(_ make: @escaping (AccountDetail) async -> InterestSheet?) {
		guard let account else { return }
		Task { if let sheet = await make(account) { interestSheet = sheet } }
	}

	private func openInterestSettings() {
		openInterest { await InterestSheet.settings(for: $0, in: workspace) }
	}

	/// The account's interest settings, or its first rate.
	@ViewBuilder private var interestMenu: some View {
		if interest.offersRateInMenu {
			Button(action: openInterestSettings) { Label(InterestWords.addRate, systemImage: "percent") }
				.disabled(register.isReadOnly)
				.accessibilityIdentifier("register.addRate")
		} else if interest.hasSavingsSettings {
			Button(action: openInterestSettings) { Label(InterestWords.settings, systemImage: "percent") }
				.disabled(register.isReadOnly)
				.accessibilityIdentifier("register.interestSettings")
		} else if interest.interest?.home == .budgetLoan {
			Button { moveOffBudget() } label: { Label(InterestWords.moveOffBudget, systemImage: "percent") }
				.disabled(register.isReadOnly)
				.accessibilityIdentifier("register.moveOffBudget")
		}
		if interest.isLoan {
			Button { open(.loanDetails(.asIs)) } label: { Label(InterestWords.loanDetailsMenu, systemImage: "doc.text") }
				.disabled(register.isReadOnly)
				.accessibilityIdentifier("register.loanDetails")
		}
	}

	private func moveOffBudget() {
		Task { await accounts.requestFlip(accountID) }
	}

	/// VAL-3.9: a value update row is never retyped; it opens its value.
	private func open(_ row: RegisterRow) {
		if row.valueUpdate {
			if let value = values.values.first(where: { $0.id == row.assetValueId }) { valueEditor = values.editor(value) }
		} else if row.transferAccountId != nil, row.lines.isEmpty {
			moving = MoveMoneyModel(workspace: workspace, fromID: accountID, editing: row)
		} else {
			editing = TransactionEditorModel(workspace: workspace, accountID: accountID, editing: row)
		}
	}

	private func askToDelete(_ value: AssetValue) {
		Task {
			if let words = await values.deletion(value) { deletingValue = (value, words) }
		}
	}

	private var cards: AccountCards? {
		let cards = workspace.cards.paymentCards(forAccount: accountID)
		guard !cards.isEmpty else { return nil }
		return AccountCards(cards: cards, shelf: workspace.cards, accountName: name, open: { cardForm = .details($0) }) { workspace.go(to: .screen(.wallet)) }
	}

	private var account: AccountDetail? { accounts.account(accountID) }
	/// The sidebar already knows the account, so its name and balance show while the register loads.
	private var listed: SidebarAccount? { workspace.overview?.accounts.first { $0.id == accountID } }
	private var name: String? { account?.name ?? listed?.name }
	private var balance: Int64? { account?.total ?? listed?.balance }

	private var notesContext: RegisterNotesContext {
		RegisterNotesContext(
			tags: workspace.tagDirectory,
			edit: { row in open(row) },
			setTagColor: { tag, color in Task { await workspace.setTagColor(tag, color) } },
			tagColor: { TagColorModel(workspace: workspace, tag: $0) },
			manageTags: { workspace.perform(.manageTags) },
			isReadOnly: register.isReadOnly
		)
	}

	/// No transactions at all, as opposed to none that match the filters.
	private var isEmpty: Bool { register.hasLoaded && register.total == 0 && register.filter == RegisterModel.unfiltered }

	@ToolbarContentBuilder private var toolbar: some ToolbarContent {
			ToolbarItemGroup(placement: .primaryAction) {
				if values.canUpdate {
					Button {
						valueEditor = values.editor()
					} label: {
						Label("Update Value…", systemImage: "pencil.and.list.clipboard")
					}
					.labelStyle(.titleAndIcon)
					.buttonStyle(.secondary)
					.accessibilityIdentifier("register.updateValue")
				}
				MoreMenu(identifier: "register.more") {
					Button {
						reconcile = ReconcileModel(workspace: workspace, accountID: accountID)
						register.isReconciling = true
					} label: {
						Label("Reconcile", systemImage: "checkmark.seal")
					}
					.disabled(reconcile != nil || register.isReadOnly)
					.accessibilityIdentifier("register.reconcile")
					Button {
						workspace.perform(.moveMoney)
					} label: {
						Label("Move Money", systemImage: "arrow.left.arrow.right")
					}
					.disabled(register.isReadOnly)
					.accessibilityIdentifier("register.moveMoney")
					interestMenu
				}
			}
			ToolbarItem(placement: .primaryAction) {
				Button {
					editing = TransactionEditorModel(workspace: workspace, accountID: accountID)
				} label: {
					Label("Add Transaction", systemImage: "plus")
				}
				.labelStyle(.titleAndIcon)
				.buttonStyle(.primary)
				.disabled(register.isReadOnly)
				.help("Add transaction (⌘N)")
				.accessibilityIdentifier("register.add")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
	}

	var body: some View {
		AccountPage {
			VStack(alignment: .leading, spacing: 0) {
				if let reconcile {
					ReconcileBar(model: reconcile, format: register.format, updateValue: values.canUpdate ? { valueEditor = values.editor() } : nil, interest: interest) {
						self.reconcile = nil
						register.isReconciling = false
					}
					.motionTransition(.reveal)
				}
				AccountHeader(
					accountID: accountID,
					name: name,
					shown: workspace.identities.shown(forAccount: accountID, name: name ?? ""),
					note: account?.note,
					isReadOnly: register.isReadOnly,
					editNote: { if !register.isReadOnly { isEditingNote = true } }
				) { isChoosingPicture = true }
				.veritasPopover(isPresented: $isEditingNote, arrowEdge: .bottom) {
					NotePrompt(text: account?.note ?? "", onClose: { isEditingNote = false }) { text in await accounts.setNote(accountID, text) }
				}
				.padding(.horizontal, Spacing.s5)
				.padding(.vertical, Spacing.s2)
			}
		} over: {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				// Its height is held from the first frame, so the table doesn't drop when the account loads.
				AccountSummary(
					balance: balance, cleared: account?.cleared, uncleared: account?.uncleared, filtered: register.totals?.filtered, format: register.format,
					isLoan: account?.offBudget != false && workspace.overview?.isLoan(accountID) == true, interest: interest, cards: cards, paidOffOn: workspace.paidOffOn(accountID), postmarked: postmarked, name: name ?? "", open: open,
					showRates: { interestSheet = .rates(interest.rates(named: name ?? "")) }, addRate: openInterestSettings, moveOffBudget: moveOffBudget
				)
				.revealsWhenFocused("register.summary")
				if showsNeedsYou {
					AccountNeedsYou(model: interest, open: open) { workspace.focusRequest += 1 }
						.onGeometryChange(for: CGFloat.self, of: \.size.height) { needsYouHeight = $0 }
						.motionTransition(.reveal)
				}
				if values.status?.eligible == true {
					ValueStrip(model: values) { isShowingValueHistory = true }
						.revealsWhenFocused("register.values")
				}
				if !isEmpty, register.hasGraph, let plotHeight = room.plotHeight {
					BalanceGraphCard(
						register: register, height: plotHeight, isLiability: workspace.overview?.isLiability(accountID) ?? false,
						isLoan: workspace.overview?.isLoan(accountID) ?? false, marked: values.markedDates, mutedAfter: values.status?.overdue == true ? values.status?.latestDate : nil
					)
				}
			}
		} filters: {
			RegisterFilters(register: register, search: $search, find: $workspace.isFindShown)
				.padding(.horizontal, Spacing.s5)
				.padding(.top, Spacing.s2)
				.padding(.bottom, Spacing.s3)
		} table: {
			RegisterTable(model: register, notes: notesContext, markAsInterest: interest.interest?.isOn == true && interest.hasSavingsSettings ? { row in
				Task { await interest.answers.mark(row.id) }
			} : nil) { row in
				open(row)
			} delete: { rows in
				if let update = rows.first(where: \.valueUpdate) {
					open(update)
					return
				}
				Task {
					deletingPayments = await register.paymentsDeleted(with: rows)
					deleting = rows
				}
			}
			.overlay {
				if !register.hasLoaded {
					ScreenState(kind: .loading)
				} else if isEmpty {
					EmptyState(titles: DelightWords.Empty.registerTitles, message: DelightWords.Empty.registerMessage) {
						Button("Add Transaction") { editing = TransactionEditorModel(workspace: workspace, accountID: accountID) }
							.buttonStyle(.primary)
							.disabled(register.isReadOnly)
							.accessibilityIdentifier("register.empty.action")
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.accessibilityIdentifier("register.empty")
				} else if register.matchesNothing {
					RegisterNoMatch(register: register, search: $search)
				}
			}
		}
		.onGeometryChange(for: RegisterRoom.self) { RegisterRoom(height: $0.size.height - needsYouRoom) } action: { room = $0 }
		.loads(false, failure: register.failure ?? accounts.failure, in: workspace) {
			await accounts.load()
			await register.load()
		}
		.onChange(of: workspace.hasUnseenPayoff(of: accountID), initial: true) { _, isUnseen in
			guard isUnseen else { return }
			workspace.payoffSeen(of: accountID)
			guard postmarksLoans else { return }
			Motion.perform(.settle) { postmarked = .now }
			effectStarted?(.loanPaidOff)
		}
		.background(.surfaceWindow)
		.navigationTitle(name ?? workspace.title(of: .account(id: accountID)))
		.navigationSubtitle(balance.map(register.format.currency) ?? "")
		.focusedSceneValue(
			\.registerActions,
			RegisterActions(makeTransfer: register.canMakeTransfer ? { Task { await register.makeTransfer() } } : nil)
		)
		.toolbar { toolbar }
		.takeover(isPresented: $isChoosingPicture, size: .medium) {
			AccountIdentitySheet(model: AccountIdentityPickerModel(workspace: workspace, accountID: accountID), name: name ?? "")
		}
		.takeover(item: $editing, size: .medium, onDismiss: { workspace.presentWithholdingOffer() }) { TransactionSheet(model: $0) }
		.takeover(item: $moving, size: .medium) { MoveMoneySheet(model: $0) }
		.takeover(item: $register.linking, onDismiss: { Task { await register.refreshMakeTransfer() } }) { LinkMoneySheet(model: $0) }
		.cardForms($cardForm, in: wallet)
		.interestSheets($interestSheet, in: workspace)
		.takeover(item: Binding(get: { accounts.flipConfirm }, set: { if $0 == nil { accounts.cancelFlip() } }), size: .medium) { OffBudgetFlipSheet(model: accounts, confirm: $0) }
		.takeover(item: $valueEditor, size: .medium) { editor in
			UpdateValueSheet(model: editor, delete: editor.editing.map { value in { valueEditor = nil; askToDelete(value) } })
		}
		.takeover(isPresented: $isShowingValueHistory, size: .medium) {
			ValueHistorySheet(model: values) { value in
				isShowingValueHistory = false
				valueEditor = values.editor(value)
			} delete: { value in
				askToDelete(value)
			}
		}
		.confirmsValueDeletion($deletingValue, format: register.format) { value in
			Task {
				if await values.delete(value) { toasts?.offerUndo("Deleted the value", in: workspace) }
			}
		}
		.confirmsDeletion(of: $deleting, payments: deletingPayments, in: register, workspace: workspace)
		.task(id: workspace.changeCount) {
			async let waiting: Void = interest.load()
			await register.load()
			await accounts.load()
			await values.load()
			await waiting
			await reconcile?.refresh()
		}
		.onChange(of: workspace.interest) { Task { await interest.load() } }
		.containerIdentifier("screen.register")
		.accessibilityLabel(name ?? workspace.title(of: .account(id: accountID)))
	}
}

/// A valued account's line under the balance: its badge when past its update
/// date, how often it asks for a value, and its history (VAL-12).
private struct ValueStrip: View {
	let model: AssetValuesModel
	let history: () -> Void

	var body: some View {
		HStack(spacing: Spacing.s3) {
			if let badge = model.status?.badge {
				ValueBadge(text: badge)
			} else if let date = model.status?.latestDate {
				Text("Updated \(RegisterRow.short(date))")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("value.updated")
			}
			Text("Update every")
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
			CadencePicker(model: model)
				.controlSize(.small)
			Button("Value History…", action: history)
				.controlSize(.small)
				.accessibilityIdentifier("register.valueHistory")
			Spacer()
		}
		.containerIdentifier("register.values")
	}
}

/// Search and status over the register's table.
struct RegisterFilters: View {
	let register: RegisterModel
	@Binding var search: String
	/// Set by ⌘F; the search field takes focus and clears it.
	@Binding var find: Bool
	@FocusState private var isSearchFocused: Bool
	@State private var chipsWrap = false

	private func choices(showsCount: Bool) -> some View {
		HStack(spacing: Spacing.s2) {
			RegisterFilterChips(register: register)
			Spacer(minLength: 0)
			if showsCount, !register.isUnfiltered {
				Text(register.total == 1 ? "1 transaction" : "\(register.total.formatted()) transactions")
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("register.count")
			}
		}
	}

	private func applySearch() async {
		let typed = search.trimmingCharacters(in: .whitespaces)
		let query = typed.isEmpty ? nil : typed
		guard register.filter.search != query else { return }
		await register.setFilter { $0.search = query }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			controls
			if chipsWrap { choices(showsCount: true) }
		}
		.controlSize(.large)
	}

	private var controls: some View {
		HStack(spacing: Spacing.s2) {
			RegisterRangePicker(register: register)
			SearchField("Search payees, envelopes or notes", text: $search, identifier: "register.search", isFocused: $isSearchFocused, isSearching: register.isSearching)
				.frame(minWidth: 220, idealWidth: 260, maxWidth: 260)
				.layoutPriority(1)
				.onSubmit { Task { await applySearch() } }
				.task(id: search) {
					if !search.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
					if !Task.isCancelled { await applySearch() }
				}
				.task(id: find) {
					guard find else { return }
					isSearchFocused = true
					find = false
				}
			// Beside the search field rather than around it, or a count arriving would take the keys.
			ViewThatFits(in: .horizontal) {
				choices(showsCount: true)
				choices(showsCount: false)
				Color.clear.frame(width: 0, height: 0)
					.onAppear { chipsWrap = true }
					.onDisappear { chipsWrap = false }
			}
			.frame(maxWidth: .infinity)
			MoreMenu("Filters", identifier: "register.filters", showsTitle: true) {
				Picker("Status", selection: Binding(get: { register.filter.status }, set: { status in
					Task { await register.setFilter { $0.status = status } }
				})) {
					Text("All transactions").tag(ClearedStatus?.none)
					Text("Uncleared").tag(ClearedStatus?.some(.uncleared))
					Text("Cleared").tag(ClearedStatus?.some(.cleared))
					Text("Reconciled").tag(ClearedStatus?.some(.reconciled))
				}
				.pickerStyle(.inline)
				.accessibilityIdentifier("register.status")
				if !register.tags.isEmpty {
					Picker("Tag", selection: Binding(get: { register.filter.tag }, set: { tag in
						Task { await register.setFilter { $0.tag = tag } }
					})) {
						Text("All tags").tag(String?.none)
						Divider()
						ForEach(register.tags, id: \.name) { tag in
							Text("#\(tag.name)  \(tag.count)").tag(String?.some(tag.name))
						}
					}
					.pickerStyle(.inline)
					.accessibilityIdentifier("register.tag")
				}
			}
		}
	}
}

/// The Filters menu's choices while they're on, each with a way off.
struct RegisterFilterChips: View {
	let register: RegisterModel

	var body: some View {
		if let status = register.filter.status {
			chip(Self.title(status), identifier: "register.chip.status") { $0.status = nil }
				.layoutPriority(1)
		}
		if let tag = register.filter.tag {
			chip("#\(tag)", identifier: "register.chip.tag") { $0.tag = nil }
				.help("#\(tag)")
		}
	}

	static func title(_ status: ClearedStatus) -> String {
		switch status {
		case .uncleared: "Uncleared"
		case .cleared: "Cleared"
		case .reconciled: "Reconciled"
		}
	}

	private func chip(_ title: String, identifier: String, clear: @escaping (inout RegisterFilter) -> Void) -> some View {
		Button {
			Task { await register.setFilter(clear) }
		} label: {
			HStack(spacing: Spacing.s1) {
				Text(title)
					.lineLimit(1)
				Image(systemName: "xmark")
					.font(.caption2.weight(.semibold))
			}
			.padding(.horizontal, Spacing.s2)
			.padding(.vertical, 3)
			.background(.accentSoft, in: .capsule)
		}
		.buttonStyle(.plain)
		.help("Show all")
		.accessibilityLabel("\(title) filter")
		.accessibilityHint("Removes the filter")
		.accessibilityIdentifier(identifier)
	}
}

/// The filters left nothing to show.
struct RegisterNoMatch: View {
	let register: RegisterModel
	@Binding var search: String

	var body: some View {
		EmptyState("No transactions match", symbol: "line.3.horizontal.decrease.circle") {
			Button("Clear Filters") {
				search = ""
				Task { await register.clearFilters() }
			}
			.buttonStyle(.secondary)
			.accessibilityIdentifier("register.noMatch.clear")
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.accessibilityIdentifier("register.noMatch")
	}
}

/// The account's end-of-day balance over the date filter, and how much it
/// changed, as in the register mockup.
struct BalanceGraph: View {
	let history: BalanceHistory?
	let format: MoneyFormat
	/// The core's placement (ST-9.1). A liability sits below zero by nature, so
	/// below zero it is drawn in neutral ink, not the overspent red. So is a
	/// combined register, which nets assets and liabilities (ST-12.8).
	var isLiability = false
	/// ST-9.10: more owed is drawn higher, so the line falls as the debt is paid, and what
	/// it reads out is owed or overpaid, never signed. No balance is changed.
	var isLoan = false
	/// VAL-6.2: the days a value was stated get a marker.
	var marked: Set<String> = []
	/// VAL-6.2: an overdue account's flat stretch after this day is drawn muted.
	var mutedAfter: String?
	@WithoutColor private var withoutColor
	/// Read only by the layer over the chart: years of days take too long to draw again for every one the pointer crosses.
	@State var hover = Hover()

	@Observable final class Hover {
		struct Spot: Equatable {
			let point: BalancePoint
			let position: CGPoint
		}

		var spot: Spot?
	}

	var body: some View {
		graph.onChange(of: history) { hover.spot = nil }
	}

	@ViewBuilder private var graph: some View {
		if let history, let plot = Plot(history, reversed: isLoan), let first = history.points.first, let last = history.points.last {
			ZStack {
				let (start, end) = Self.ends(from: first.date, to: last.date)
				let values = plot.days.map(\.y)
				let domain = Self.domain(values)
				let tones = Self.tones(isLiability: isLiability, isLoan: isLoan)
				let baseline = ZeroSplit.baseline(in: domain)
				let area = Self.split(Self.areaStop(values, baseline: baseline, isLoan: isLoan), above: tones.above.area.color, below: tones.below.area.color)
				let line = Self.split(Self.lineStop(values, isLoan: isLoan), above: tones.above.line.color, below: tones.below.line.color)
				Chart {
					ForEach(plot.line, id: \.x) { point in
						AreaMark(x: .value("Day", point.x), yStart: .value("Floor", baseline), yEnd: .value("Balance", point.y))
							.interpolationMethod(.monotone)
							.foregroundStyle(area)
						LineMark(x: .value("Day", point.x), y: .value("Balance", point.y))
							.interpolationMethod(.monotone)
							.foregroundStyle(line)
							.lineStyle(StrokeStyle(lineWidth: 1.5))
					}
					if let mutedAfter {
						ForEach(plot.line(from: mutedAfter), id: \.x) { point in
							LineMark(x: .value("Day", point.x), y: .value("Balance", point.y), series: .value("Series", "muted"))
								.interpolationMethod(.monotone)
								.foregroundStyle(Color.textTertiary)
								.lineStyle(StrokeStyle(lineWidth: 1.5))
						}
					}
					if withoutColor, domain.contains(0), values.contains(where: { $0 < 0 }) {
						RuleMark(y: .value("Zero", 0))
							.foregroundStyle(Color.textTertiary)
					}
					ForEach(plot.days.filter { marked.contains($0.point.date) }, id: \.point.date) { day in
						PointMark(x: .value("Day", day.x), y: .value("Balance", day.y))
							.symbolSize(24)
							.foregroundStyle(Color.textPrimary)
					}
				}
				.chartXAxis(.hidden)
				.chartYAxis(.hidden)
				.chartXScale(domain: plot.domain, range: .plotDimension(padding: 0))
				.chartYScale(domain: domain)
				.chartOverlay { proxy in
					Rectangle().fill(.clear).contentShape(.rect)
						.onContinuousHover { phase in
							switch phase {
							case .active(let location):
								let day = proxy.value(atX: location.x, as: Date.self).map(plot.day(holding:))
								let spot = day.flatMap { day -> Hover.Spot? in
									guard let x = proxy.position(forX: day.x), let y = proxy.position(forY: day.y) else { return nil }
									return Hover.Spot(point: day.point, position: CGPoint(x: x, y: y))
								}
								if hover.spot != spot { hover.spot = spot }
							case .ended:
								hover.spot = nil
							}
						}
				}
				.accessibilityChartDescriptor(BalanceChartDescriptor(days: plot.days, reversed: isLoan, format: format))
				// Over the chart rather than as a mark's annotation, which accessibility never reads.
				.overlay { HoverLayer(hover: hover, format: format, isLiability: isLiability, isLoan: isLoan) }
				.padding(.trailing, start == RegisterRow.full(first.date) ? 176 : 140)
				VStack(alignment: .trailing, spacing: Spacing.s0) {
					if let change = Self.shownChange(history, isLoan: isLoan) {
						Text(change.figure)
							.font(.figures(.heading, weight: .semibold))
							.accessibilityIdentifier("register.change")
						Text(change.direction.map { "\($0) since \(start)" } ?? "since \(start)")
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
					}
					Spacer()
					Text("\(start) – \(end)")
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
				.frame(maxWidth: .infinity, alignment: .trailing)
				.accessibilityHidden(true)
			}
			.accessibilityElement(children: .contain)
			.accessibilityIdentifier("register.graph")
			.accessibilityLabel(Self.spokenRange(history, format: format, isLoan: isLoan))
		} else {
			Color.clear
		}
	}

	/// The graph's first and last dates, with their years when those differ.
	static func ends(from first: String, to last: String) -> (start: String, end: String) {
		let show = first.prefix(4) == last.prefix(4) ? RegisterRow.short : RegisterRow.full
		return (show(first), show(last))
	}

	static func spokenRange(_ history: BalanceHistory, format: MoneyFormat, isLoan: Bool = false) -> String {
		guard let first = history.points.first, let last = history.points.last else { return "" }
		let (start, end) = ends(from: first.date, to: last.date)
		let clause = shownChange(history, isLoan: isLoan).map { change in change.figure + (change.direction.map { " " + $0 } ?? "") }
		if isLoan { return InterestWords.spokenOwed(from: (start, first.balance), to: (end, last.balance), change: clause, format: format) }
		let change = clause.map { ", " + $0 }
		return "Balance from \(start), \(format.amount(first.balance)), to \(end), \(format.amount(last.balance))\(change ?? "")"
	}

	/// The hovered day's rule, point and balance.
	private struct HoverLayer: View {
		let hover: Hover
		let format: MoneyFormat
		let isLiability: Bool
		let isLoan: Bool
		@State private var calloutSize = CGSize.zero

		var body: some View {
			GeometryReader { geometry in
				if let spot = hover.spot {
					Rectangle()
						.fill(Color.textTertiary)
						.frame(width: 1, height: geometry.size.height)
						.position(x: spot.position.x, y: geometry.size.height / 2)
						.accessibilityHidden(true)
					Circle()
						.fill((spot.point.balance < 0 ? BalanceGraph.belowLine(isLiability: isLiability) : BalanceGraph.aboveLine()).color)
						.frame(width: 7, height: 7)
						.position(spot.position)
						.accessibilityHidden(true)
					callout(spot.point)
						.fixedSize()
						.onGeometryChange(for: CGSize.self) { $0.size } action: { calloutSize = $0 }
						.opacity(calloutSize == .zero ? 0 : 1)
						.position(BalanceGraph.calloutCenter(x: spot.position.x, size: calloutSize, width: geometry.size.width))
				}
			}
			.allowsHitTesting(false)
		}

		private func callout(_ point: BalancePoint) -> some View {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(RegisterRow.full(point.date))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
				Text(BalanceGraph.shown(point.balance, format: format, isLoan: isLoan))
					.font(.figures(.body, weight: .semibold))
					.foregroundStyle(point.balance < 0 && !isLiability ? Color.moneyOverspent : Color.textPrimary)
			}
			.padding(Spacing.s2)
			.background(.surfaceRaised, in: .rect(cornerRadius: Radius.control))
			.overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.edgeControl) }
			.accessibilityElement(children: .combine)
			.accessibilityIdentifier("register.graph.callout")
		}
	}

	/// Along the top of the plot, beside the hovered day's rule: after it, or before
	/// it where it would run past the chart's end. Above the plot sit the balances.
	static func calloutCenter(x: CGFloat, size: CGSize, width: CGFloat) -> CGPoint {
		let half = size.width / 2
		let after = x + Spacing.s2 + half
		let before = x - Spacing.s2 - half
		let centre = after + half <= width || before - half < 0 ? after : before
		return CGPoint(x: min(max(centre, half), max(width - half, half)), y: size.height / 2)
	}

	/// What VoiceOver reads for one day of the audio graph.
	static func spoken(_ point: BalancePoint, format: MoneyFormat, isLoan: Bool = false) -> String {
		"\(RegisterRow.full(point.date)), \(shown(point.balance, format: format, isLoan: isLoan))"
	}

	/// A day's balance, or what a loan owes or is overpaid by.
	static func shown(_ balance: Int64, format: MoneyFormat, isLoan: Bool) -> String {
		isLoan ? InterestWords.owed(balance, format: format) : format.amount(balance)
	}

	/// The core's points on a time axis that runs from its first day to its last,
	/// the period it reported, so days sit apart by the time between them. The
	/// core sends the days with activity; between them the balance holds, so the
	/// line stays flat and eases into the next change just before its day,
	/// passing through every day's true balance. Actual draws the same curve
	/// (BalanceHistoryGraph.tsx:280, `type="monotone"`) through monthly points.
	struct Plot {
		struct Day {
			let point: BalancePoint
			let x: Date
			let y: Double
		}

		struct LinePoint {
			let x: Date
			let y: Double
		}

		/// A change eases in over this share of the graph, and never less than a day.
		private static let easing = 1.0 / 30

		let days: [Day]
		let line: [LinePoint]
		let domain: ClosedRange<Date>

		/// Whole days in UTC, so a daylight-saving change can't stretch or squeeze one.
		private static let calendar: Calendar = {
			var calendar = Calendar(identifier: .gregorian)
			calendar.timeZone = .gmt
			return calendar
		}()

		init?(_ history: BalanceHistory, reversed: Bool = false) {
			let days = history.points.compactMap { point in
				CivilDate.date(point.date, calendar: Self.calendar).map { Day(point: point, x: $0, y: Double(reversed ? -point.balance : point.balance) / 100) }
			}
			guard days.count == history.points.count, let first = days.first?.x, let last = days.last?.x, first < last else { return nil }
			self.days = days
			domain = first...last
			let ease = max(last.timeIntervalSince(first) * Self.easing, 86_400)
			line = days.indices.flatMap { index -> [LinePoint] in
				let day = days[index]
				let point = LinePoint(x: day.x, y: day.y)
				guard index + 1 < days.count, days[index + 1].x.timeIntervalSince(day.x) > ease else { return [point] }
				return [point, LinePoint(x: days[index + 1].x.addingTimeInterval(-ease), y: day.y)]
			}
		}

		func line(from date: String) -> [LinePoint] {
			guard let start = days.first(where: { $0.point.date >= date })?.x else { return [] }
			return line.filter { $0.x >= start }
		}

		/// Where `day` sits across the plot, from 0 at the first day to 1 at the last.
		func position(of day: Day) -> Double {
			day.x.timeIntervalSince(domain.lowerBound) / domain.upperBound.timeIntervalSince(domain.lowerBound)
		}

		/// The day whose balance the line shows at `date`: the latest one on or before it.
		func day(holding date: Date) -> Day {
			days.last { $0.x <= date } ?? days[0]
		}
	}

	/// The balance's range with room above and below, so a flat month draws a
	/// line through the middle instead of a filled block.
	static func domain(_ values: [Double]) -> ClosedRange<Double> {
		guard let low = values.min(), let high = values.max() else { return 0...1 }
		let pad = max((high - low) * 0.2, max(abs(high), abs(low)) * 0.02, 1)
		return (low - pad)...(high + pad)
	}

	/// The tokens and opacities the graph draws with, as a seam for tests.
	struct Ink: Equatable {
		let token: ColorToken
		let opacity: Double

		var color: Color { Color(token).opacity(opacity) }
	}

	struct Tone: Equatable {
		let line: Ink
		let area: Ink
	}

	/// The colors either side of the drawn zero. A loan's drawing is upside down, so what it owes is above.
	static func tones(isLiability: Bool, isLoan: Bool) -> (above: Tone, below: Tone) {
		let held = Tone(line: aboveLine(), area: aboveArea())
		let owed = Tone(line: belowLine(isLiability: isLiability), area: belowArea(isLiability: isLiability))
		return isLoan ? (above: owed, below: held) : (above: held, below: owed)
	}

	/// A balance of exactly zero takes the color of one below it, either way up.
	static func areaStop(_ values: [Double], baseline: Double, isLoan: Bool) -> Double {
		isLoan ? 1 - ZeroSplit.areaStop(values.map(-), baseline: -baseline) : ZeroSplit.areaStop(values, baseline: baseline)
	}

	static func lineStop(_ values: [Double], isLoan: Bool) -> Double {
		isLoan ? 1 - ZeroSplit.lineStop(values.map(-)) : ZeroSplit.lineStop(values)
	}

	static func aboveLine() -> Ink { Ink(token: ColorToken.moneyAvailableFill.chartMark, opacity: 1) }
	static func aboveArea() -> Ink { Ink(token: .moneyAvailableFill, opacity: 0.22) }
	static func belowLine(isLiability: Bool) -> Ink {
		isLiability ? Ink(token: .textPrimary, opacity: 1) : Ink(token: ColorToken.moneyOverspentFill.chartMark, opacity: 1)
	}
	static func belowArea(isLiability: Bool) -> Ink {
		isLiability ? Ink(token: .textPrimary, opacity: 0.08) : Ink(token: .moneyOverspentFill, opacity: 0.18)
	}

	/// Green above zero for every account: an overpaid card is an asset that day
	/// (ST-2). Below zero, an asset is red and a liability neutral. The color
	/// changes exactly where the balance crosses zero. Lines take the 3:1 chart
	/// shade of each fill; the area under them keeps the fill, faint.
	static func split(_ stop: Double, above: Color, below: Color) -> LinearGradient {
		let start = stop <= 0 ? below : above
		let end = stop >= 1 ? above : below
		return LinearGradient(
			stops: [.init(color: start, location: 0), .init(color: start, location: stop), .init(color: end, location: stop), .init(color: end, location: 1)],
			startPoint: .top, endPoint: .bottom
		)
	}

	struct ShownChange: Equatable {
		let figure: String
		var direction: String?
	}

	/// ST-9.7's figure, or for a loan ST-9.10's: the size of the change, and which way the debt went.
	static func shownChange(_ history: BalanceHistory, isLoan: Bool) -> ShownChange? {
		guard let fraction = history.change else { return nil }
		guard isLoan else { return ShownChange(figure: change(fraction)) }
		guard let first = history.points.first, let last = history.points.last, first.balance < 0, last.balance <= 0 else { return nil }
		// Rounding never says a debt is paid off while some of it is still owed.
		let figure = size(last.balance < 0 ? min(fraction, 0.999) : fraction)
		guard figure != size(0) else { return ShownChange(figure: figure) }
		return ShownChange(figure: figure, direction: fraction > 0 ? "less owed" : "more owed")
	}

	/// "+101.4%": the core's fraction, with its sign. One that rounds to nothing has none.
	static func change(_ fraction: Double) -> String {
		guard size(fraction) != size(0) else { return size(0) }
		return fraction.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always()))
	}

	private static func size(_ fraction: Double) -> String {
		abs(fraction).formatted(.percent.precision(.fractionLength(1)))
	}
}

/// The balance line as an audio graph: each day and its end-of-day balance.
private struct BalanceChartDescriptor: AXChartDescriptorRepresentable {
	let days: [BalanceGraph.Plot.Day]
	let reversed: Bool
	let format: MoneyFormat

	func makeChartDescriptor() -> AXChartDescriptor {
		let values = days.map(\.y)
		let low = values.min() ?? 0
		let x = AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: days.map(\.point.date))
		let title = reversed ? InterestWords.balanceOwed : "Balance"
		let y = AXNumericDataAxisDescriptor(title: title, range: low...max(values.max() ?? 0, low + 1), gridlinePositions: []) { value in
			BalanceGraph.shown(Int64(((reversed ? -value : value) * 100).rounded()), format: format, isLoan: reversed)
		}
		let series = AXDataSeriesDescriptor(
			name: title, isContinuous: true,
			dataPoints: days.map { AXDataPoint(x: $0.point.date, y: $0.y, label: BalanceGraph.spoken($0.point, format: format, isLoan: reversed)) }
		)
		return AXChartDescriptor(title: "\(title) by day", summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
	}
}

extension RegisterRow {
	static func full(_ date: String) -> String {
		DatePreferences.text(civil: date)
	}

	static func short(_ date: String) -> String {
		DatePreferences.text(civil: date, withYear: false)
	}
}

/// The account's picture and name. The picture opens its picker.
private struct AccountHeader: View {
	let accountID: String
	let name: String?
	let shown: AccountIdentityShown
	let note: String?
	let isReadOnly: Bool
	let editNote: () -> Void
	let change: () -> Void

	var body: some View {
		HStack(spacing: Spacing.s3) {
			if let name {
				Button(action: change) {
					AccountTile(shown: shown, size: 32, account: accountID, name: name, fullLogo: true)
						.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.disabled(isReadOnly)
				.help("Change picture")
				.accessibilityElement(children: .ignore)
				.accessibilityAddTraits(.isButton)
				.accessibilityLabel("Change picture for \(name)")
				.accessibilityValue(AccountTile.spokenName(shown, accountName: "") )
				.accessibilityIdentifier("account.picture.\(AccountTile.identifier(shown))")
				Text(name)
					.font(.text(.title, weight: .semibold))
					.lineLimit(1)
					.accessibilityIdentifier("account.title")
				if let note {
					NoteIndicator(note: note, edit: editNote)
				}
			}
		}
		.frame(height: 32)
	}
}

/// A register's balance, with what makes it up beside it.
struct RegisterSummary: View {
	let balance: Int64?
	let cleared: Int64?
	let uncleared: Int64?
	let filtered: Int64?
	let format: MoneyFormat
	var cards: AccountCards?

	var body: some View {
		PageSummary("Balance", .lead(
			SummaryFigure(id: "register.balance", label: "Balance", value: balance.map { .figure(format.currency($0)) } ?? .loading),
			supporting: supporting
		), trailing: cards.map { AnyView($0) })
	}

	private var supporting: [SummaryFigure] {
		var figures = [
			SummaryFigure(id: "register.cleared", label: "Cleared", value: cleared.map { .figure(format.amount($0)) } ?? .loading, help: ("Cleared", "The balance counting only transactions marked cleared, the ones that have already posted at your bank.")),
			SummaryFigure(id: "register.uncleared", label: "Uncleared", value: uncleared.map { .figure(format.amount($0)) } ?? .loading)
		]
		if let filtered {
			figures.insert(SummaryFigure(id: "register.filteredBalance", label: "Filtered balance", value: .figure(format.amount(filtered))), at: 0)
		}
		return figures
	}
}

/// The dates the register and its graph cover.
struct RegisterRangePicker: View {
	let register: RegisterModel

	enum Range: String, CaseIterable {
		case all, last30, thisMonth, lastMonth, thisYear

		var title: String {
			switch self {
			case .all: "All dates"
			case .last30: "Last 30 days"
			case .thisMonth: "This month"
			case .lastMonth: "Last month"
			case .thisYear: "This year"
			}
		}

		func bounds(today: Date = AppClock.shared.now) -> (String?, String?) {
			let calendar = Calendar.current.civil
			let civil = TransactionEditorModel.civilDate
			switch self {
			case .all: return (nil, nil)
			case .last30: return (civil(calendar.date(byAdding: .day, value: -30, to: today) ?? today), civil(today))
			case .thisMonth:
				let month = Month(date: civil(today)) ?? Month(year: 2026, month: 1)
				return (month.firstDay, month.lastDay)
			case .lastMonth:
				let month = (Month(date: civil(today)) ?? Month(year: 2026, month: 1)).adding(months: -1)
				return (month.firstDay, month.lastDay)
			case .thisYear:
				let year = calendar.component(.year, from: today)
				return (String(format: "%04d-01-01", year), civil(today))
			}
		}
	}

	private var range: Range {
		Range.allCases.first { $0.bounds() == (register.filter.from, register.filter.to) } ?? .all
	}

	var body: some View {
		Picker("Dates", selection: Binding(get: { range }, set: { choice in
			let (from, to) = choice.bounds()
			Task { await register.setFilter { $0.from = from; $0.to = to } }
		})) {
			ForEach(Range.allCases, id: \.self) { Text($0.title).tag($0) }
		}
		.labelsHidden()
		.fixedSize()
		.accessibilityIdentifier("register.range")
	}
}

/// How much of a register's page the graph may take, so a short window keeps its rows
/// (design/layouts.md §6). In steps, so resizing doesn't redraw the page at every point.
enum RegisterRoom {
	case full, short, compact

	init(height: CGFloat) {
		self = height >= 720 ? .full : height >= 600 ? .short : .compact
	}

	var plotHeight: CGFloat? {
		switch self {
		case .full: 120
		case .short: 72
		case .compact: nil
		}
	}
}

/// The balance over the chosen dates.
struct BalanceGraphCard: View {
	let register: RegisterModel
	let height: CGFloat
	let isLiability: Bool
	var isLoan = false
	var marked: Set<String> = []
	var mutedAfter: String?

	var body: some View {
		Card(isLoan ? InterestWords.graphTitle : "Balance over time") {
			BalanceGraph(history: register.history, format: register.format, isLiability: isLiability, isLoan: isLoan, marked: marked, mutedAfter: mutedAfter)
				.frame(height: height)
		}
		.padding(.top, Spacing.s4 - Spacing.s3)
	}
}

struct LabeledFigure: View {
	let title: String
	let value: String

	var body: some View {
		HStack(spacing: Spacing.s1) {
			Text(title).foregroundStyle(.textSecondary)
			Text(value).font(.figures(.body, weight: .semibold))
		}
		.accessibilityElement(children: .combine)
	}
}

