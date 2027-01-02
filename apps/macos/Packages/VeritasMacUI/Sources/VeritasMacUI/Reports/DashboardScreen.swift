import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Reports' first tab: a page of cards, then the person's own reports and every
/// report we have (design/layouts.md §17).
struct DashboardScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: DashboardModel
	@State private var desk: CardDesk
	@State private var reports: [CustomReportItem] = []
	@State private var gallery: CardGalleryModel?
	@State private var editor: CardEditorModel?
	@State private var reportEditor: CustomReportsModel?
	@State private var removing: DashboardCard?
	@State private var isNaming = false
	@State private var isRenaming = false
	@State private var isDeleting = false
	@State private var isNarrow = false
	/// The card opened full size, as clicking a card in Actual opens its report.
	@State private var openedID: String?
	/// A card a pin asked for, opened once the pages have loaded.
	@State private var pendingOpening: String?
	@Namespace private var morphSpace

	init(workspace: WorkspaceModel, model: DashboardModel? = nil, opening: String? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? DashboardModel(workspace: workspace))
		_desk = State(initialValue: CardDesk(workspace: workspace))
		_pendingOpening = State(initialValue: opening)
	}

	private var opened: DashboardCard? {
		openedID.flatMap { id in model.sheet?.cards.first { $0.id == id } }
	}

	/// The grid stays in place under an opened card, so going back finds it
	/// where it was scrolled. The card grows into its page and shrinks back.
	var body: some View {
		ZStack {
			page
				.opacity(opened == nil ? 1 : 0)
				.allowsHitTesting(opened == nil)
				.accessibilityHidden(opened != nil)
			if let card = opened {
				CardDetail(card: card, workspace: workspace, model: model, desk: desk, morphSpace: morphSpace, edit: edit, open: { open($0) }, close: close)
					.motionTransition(.fade)
			}
		}
		.navigationTitle(opened.map { $0.title ?? $0.rawKind } ?? Screen.reports.title)
		.cardDesk(desk)
		.takeover(item: $gallery, size: .large) { gallery in
			CardGallery(model: gallery) { choice in
				Task { await model.add(choice.kind, config: choice.config ?? .empty) }
			} customize: { choice in
				Task { editor = await model.editor(adding: choice) }
			}
		}
		.takeover(item: $editor, size: .large) { editor in
			CardEditor(model: editor, reports: reports) { config in await model.add(editor.kind, config: config) }
		}
		.takeover(item: $reportEditor, size: .large) { ReportEditor(model: $0) }
		.takeoverConfirm(
			item: $removing,
			title: { ReportCardWords.removeTitle($0.title) },
			message: { _ in ReportCardWords.removeMessage }
		) { card in
			ConfirmButton(ReportCardWords.remove, role: .destructive) { guard !NSEvent.isRepeatClick() else { return }; Task { await model.remove(card) } }
		}
		.task(id: workspace.changeCount) { await load() }
		.onFiscalYearChange { await model.load() }
		.onChange(of: model.sheet?.id) {
			if let openedID, model.sheet?.cards.contains(where: { $0.id == openedID }) != true { self.openedID = nil }
		}
		.onChange(of: openedID, initial: true) {
			if openedID != nil, workspace.destination == .screen(.reports) {
				workspace.pageBack = { open(nil) }
			} else if openedID == nil {
				workspace.pageBack = nil
			}
		}
	}

	private func load() async {
		await model.load()
		reports = await model.customReports()
		if let id = pendingOpening {
			pendingOpening = nil
			if let sheet = model.sheets.first(where: { $0.cards.contains { $0.id == id } }) {
				model.pageID = sheet.id
				openedID = id
			}
		}
	}

	/// Bills and goals have pages of their own, which say more than a card's report could.
	private func open(_ card: DashboardCard?) {
		switch card?.kind {
		case .bills: workspace.go(to: .screen(.bills), arrival: .drill)
		case .goals: workspace.go(to: .screen(.goals), arrival: .drill)
		default: Motion.perform(.morph) { openedID = card?.id }
		}
	}

	private func edit(_ card: DashboardCard) {
		guard let kind = card.kind else { return }
		editor = CardEditorModel(workspace: workspace, card: card, kind: kind)
	}

	/// A card a pin opened has no grid to go back to, so back leaves for Reports.
	private func close() {
		if case .report = workspace.destination {
			workspace.go(to: .screen(.reports))
		} else {
			open(nil)
		}
	}

	private func addCard() {
		guard let sheet = model.sheet else { return }
		gallery = CardGalleryModel(workspace: workspace, sheet: sheet, reports: reports)
	}

	private func newReport() {
		let editor = CustomReportsModel(workspace: workspace)
		Task {
			await editor.startNew()
			reportEditor = editor
		}
	}

	private func editReport(_ report: CustomReportItem) {
		let editor = CustomReportsModel(workspace: workspace, choice: .custom(id: report.id))
		Task {
			await editor.load()
			await editor.edit()
			if editor.draft != nil { reportEditor = editor }
		}
	}

	private var page: some View {
		ScrollViewReader { scroll in
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.s6) {
					VStack(alignment: .leading, spacing: Spacing.s3) {
						Explainer(ReportCardWords.explainer)
						cards
					}
					if model.hasLoaded, !model.isEditing {
						YourReports(workspace: workspace, reports: reports, canCreate: model.canEdit, create: newReport, edit: editReport)
						AllReports(workspace: workspace)
					}
				}
				.padding(.top, Spacing.s4)
				.padding(.horizontal, Spacing.s5)
				.padding(.bottom, Spacing.s6)
			}
			.onChange(of: model.landed) { _, id in
				guard let id else { return }
				Motion.perform(.settle) { scroll.scrollTo(id, anchor: .center) }
				Task {
					try? await Task.sleep(for: .seconds(Motion.Duration.highlight))
					if model.landed == id { Motion.perform(.fast) { model.landed = nil } }
				}
			}
		}
		.onGeometryChange(for: Bool.self) { $0.size.width - 2 * Spacing.s5 < DashboardGrid.narrowest } action: { isNarrow = $0 }
		.background(.surfaceWindow)
		.loads(!model.hasLoaded, failure: model.failure, in: workspace) { await load() }
		.toolbar { if opened == nil { toolbar } }
		.containerIdentifier("screen.dashboard")
	}

	@ViewBuilder private var cards: some View {
		if let sheet = model.sheet {
			if sheet.cards.isEmpty {
				EmptyState(titles: DelightWords.Empty.dashboardTitles(sheet.name), symbol: "square.grid.2x2", message: DelightWords.Empty.dashboardMessage) {
					if model.canEdit { addButton }
				}
				.frame(maxWidth: .infinity, minHeight: 240)
				.containerIdentifier("dashboard.empty")
			} else {
				DashboardGrid(
					sheet: sheet, model: model, desk: desk, isNarrow: isNarrow, openedID: openedID, morphSpace: morphSpace,
					actions: CardActions(open: { open($0) }, edit: edit, remove: { removing = $0 })
				)
				.dimsWhileReloading(model.isLoading)
			}
		} else if model.hasLoaded {
			EmptyState(titles: DelightWords.Empty.dashboardsTitles, symbol: "rectangle.3.group", message: DelightWords.Empty.dashboardsMessage) {
				if model.canEdit {
					Button(ReportCardWords.newPage) { isNaming = true }.buttonStyle(.primary)
				}
			}
			.frame(maxWidth: .infinity, minHeight: 240)
		}
	}

	private var addButton: some View {
		Button(action: addCard) {
			Label(ReportCardWords.addCard, systemImage: "plus")
		}
		.buttonStyle(.primary)
		.labelStyle(.titleAndIcon)
		.disabled(model.sheet == nil)
		.accessibilityIdentifier("dashboard.add")
	}

	@ToolbarContentBuilder private var toolbar: some ToolbarContent {
		if model.sheets.count > 1 {
			ToolbarItem(placement: .primaryAction) { pageMenu }
				.visibilityPriority(.low)
		}
		if model.isEditing {
			ToolbarItem(placement: .primaryAction) {
				Button { model.isEditing = false } label: { Label("Done", systemImage: "checkmark") }
					.buttonStyle(.primary)
					.labelStyle(.titleAndIcon)
					.accessibilityIdentifier("dashboard.done")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		} else {
			ToolbarItem(placement: .primaryAction) { moreMenu }
			if model.canEdit {
				ToolbarSpacer(.fixed, placement: .primaryAction)
				ToolbarItem(placement: .primaryAction) { addButton }
					.sharedBackgroundVisibility(.hidden)
					.visibilityPriority(.high)
			}
		}
	}

	/// Actual's "Main ▾", for a budget that has more than one page.
	private var pageMenu: some View {
		Menu {
			Picker(ReportCardWords.page, selection: Binding(get: { model.sheet?.id ?? "" }, set: { model.pageID = $0 })) {
				ForEach(model.sheets) { Text($0.name).tag($0.id) }
			}
			.pickerStyle(.inline)
		} label: {
			Text(model.sheet?.name ?? "")
				.lineLimit(1)
				.truncationMode(.tail)
				.frame(maxWidth: 140)
		}
		.fixedSize()
		.help(model.sheet?.name ?? "")
		.accessibilityLabel(ReportCardWords.page)
		.accessibilityValue(model.sheet?.name ?? "")
		.accessibilityIdentifier("dashboard.pages")
	}

	private var moreMenu: some View {
		MoreMenu(identifier: "dashboard.more") {
			Button(ReportCardWords.editLayout) { model.isEditing = true }
				.disabled(!model.canPlace || model.sheet == nil || isNarrow)
				.accessibilityIdentifier("dashboard.edit")
			if model.canEdit {
				Divider()
				Button(ReportCardWords.newPage) { isNaming = true }
				Button(ReportCardWords.renamePage) { isRenaming = true }
					.disabled(model.sheet == nil)
				if model.sheets.count > 1 {
					Button(ReportCardWords.movePageUp) { Task { await model.moveDashboard(by: -1) } }
						.disabled(!model.canMoveDashboard(by: -1))
						.accessibilityIdentifier("dashboard.moveUp")
					Button(ReportCardWords.movePageDown) { Task { await model.moveDashboard(by: 1) } }
						.disabled(!model.canMoveDashboard(by: 1))
						.accessibilityIdentifier("dashboard.moveDown")
					Button(ReportCardWords.deletePage, role: .destructive) { isDeleting = true }
				}
			}
		}
		.veritasPopover(isPresented: $isNaming, arrowEdge: .bottom) {
			NamePrompt(title: ReportCardWords.newPageTitle, action: "Create", close: { isNaming = false }) { name in
				await model.createDashboard(named: name)
				return true
			}
		}
		.veritasPopover(isPresented: $isRenaming, arrowEdge: .bottom) {
			NamePrompt(title: ReportCardWords.renamePageTitle, action: "Rename", name: model.sheet?.name ?? "", close: { isRenaming = false }) { name in
				await model.renameDashboard(to: name)
				return true
			}
		}
		.takeoverConfirm(ReportCardWords.deletePageTitle(model.sheet?.name), isPresented: $isDeleting, message: ReportCardWords.deletePageMessage(cards: model.sheet?.cards.count ?? 0)) {
			ConfirmButton(ReportCardWords.deletePageConfirm, role: .destructive) { guard !NSEvent.isRepeatClick() else { return }; Task { await model.deleteDashboard() } }
		}
	}
}
