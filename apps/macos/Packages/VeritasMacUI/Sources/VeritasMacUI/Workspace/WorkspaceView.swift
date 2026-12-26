import SwiftUI
import VeritasDesign
import VeritasKit

struct WorkspaceView: View {
	static let sidebarMinimumWidth: CGFloat = 200

	@Bindable var model: WorkspaceModel
	let tour: GuidedTour
	@Environment(TakeoverCenter.self) private var takeovers: TakeoverCenter?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@State private var conversation = AskConversation()
	@Environment(AssistantSettings.self) private var assistant: AssistantSettings?
	@State private var inspectorWidth = Size.inspector
	@State private var settledInspectorWidth = Size.inspector
	@Environment(\.askWidthLimit) private var askWidthLimit
	@Environment(AskRoom.self) private var askRoom: AskRoom?
	@State private var sidebar = NavigationSplitViewVisibility.automatic

	var body: some View {
		NavigationSplitView(columnVisibility: $sidebar) {
			SidebarView(model: model)
				.navigationSplitViewColumnWidth(min: Self.sidebarMinimumWidth, ideal: Size.sidebar, max: 320)
		} detail: {
			detailColumn
		}
		.disabled(model.isPageCovered)
		.toolbar(model.wrappedStoryYear == nil && model.trouble == nil && model.conflict == nil ? .automatic : .hidden, for: .windowToolbar)
		.environment(\.focusRequest, model.focusRequest)
		.onChange(of: takeovers?.isActive) { _, active in
			// The page is enabled again a turn later; ask for focus then.
			if active == false { Task { @MainActor in model.focusRequest += 1 } }
		}
		.accessibilityHidden(model.isPageCovered)
		.overlay {
			if let year = model.wrappedStoryYear {
				WrappedStoryView(workspace: model, year: year)
					.id(year)
					.motionTransition(.fade)
			}
		}
		.overlay(alignment: .top) { palette }
		.onChange(of: model.overview?.document) {
			model.isSettingsShown = false
			model.isPaletteShown = false
			model.closeWrappedStory()
		}
		.takeover(isPresented: $model.isSettingsShown, size: .large) {
			SettingsPopup(model: model)
		}
		.preference(key: InspectorRoomKey.self, value: model.isAssistantShown ? settledInspectorWidth : 0)
		.onChange(of: sidebar) { _, visibility in
			if askRoom?.sidebarChanged(to: visibility) == true { model.isAssistantShown = false }
		}
		.onChange(of: askRoom?.sidebar) { _, visibility in
			if let visibility { Motion.performInAppKit(.settle) { sidebar = visibility } }
		}
		// Ask slides in through narrower and wider widths; the window makes room for the one it rests at.
		.task(id: inspectorWidth) {
			try? await Task.sleep(for: .milliseconds(200))
			if !Task.isCancelled { settledInspectorWidth = inspectorWidth }
		}
	}

	@ViewBuilder private var palette: some View {
		if model.isPaletteShown {
			GeometryReader { proxy in
				ZStack(alignment: .top) {
					Color.clear
						.contentShape(.rect)
						.onTapGesture { model.isPaletteShown = false }
					CommandPaletteView(index: model.paletteIndex, format: model.format) { item in
						model.isPaletteShown = false
						model.activate(item)
					} close: {
						model.isPaletteShown = false
					}
					.padding(.top, proxy.size.height * 0.2)
				}
				.frame(maxWidth: .infinity)
			}
			.motionTransition(.dialog)
		}
	}

	private var detailColumn: some View {
		ZStack {
			// A page's minimum never reaches the split view. The pane's minimum counts the sidebar's inset, and macOS
			// 27.0.1 counts it again beside the sidebar, and a minimum height that depends on width (wrapping text) loops
			// AppKit's constraint passes there. Each page fits 674 on its own (PageMinimumWidthTests).
			page
				.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
				.id(pageID)
				.motionTransition(pageTransition)
				.onAppear { if !loadsOnArrival { Signposts.pageReady() } }
				.contentMargins(.bottom, toasts?.current == nil ? 0 : Size.controlLarge + 2 * Spacing.s5, for: .scrollContent)
		}
		.motion(.pageIn, value: pageID)
			.tourOverlay(tour, isOnStepScreen: model.destination == tour.destination)
			.onChange(of: tour.current) {
				if let destination = tour.destination {
					model.go(to: destination)
				}
			}
			.safeAreaInset(edge: .top, spacing: 0) {
				bannerStack
			}
			.overlay {
				if let toasts {
					ToastOverlay(center: toasts)
				}
			}
			.onChange(of: model.destination) { model.dismissWithholdingResult() }
			.onChange(of: model.settings?.folderState.url) { _, folder in
				if folder != nil { model.dismissals.restore("backupFolderBanner") }
			}
			.onChange(of: model.stepCount) { _, step in
				toasts?.clear(unlessTagged: step)
			}
			.navigationTitle(model.title(of: model.destination))
			.environment(\.identities, model.identities)
			.environment(\.tagDirectory, model.tagDirectory)
			.toolbar { WorkspaceToolbar(model: model) }
			.inspector(isPresented: $model.inspectorShown) {
				AskView(workspace: model, conversation: conversation)
					.frame(minHeight: 0, maxHeight: .infinity)
					.onGeometryChange(for: CGFloat.self) { min(max($0.size.width.rounded(.up), AskRoom.widths.lowerBound), AskRoom.widths.upperBound) } action: { inspectorWidth = $0 }
					.id(model.overview?.document)
					.inspectorColumnWidth(min: AskRoom.widths.lowerBound, ideal: min(Size.inspector, askWidthLimit), max: askWidthLimit)
			}
			.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
				assistant?.refresh()
			}
	}

	/// Pages that end their signpost once their rows are in.
	private var loadsOnArrival: Bool {
		switch model.destination {
		case .screen(.budget), .account, .combined: true
		default: false
		}
	}

	private var pageID: PageID {
		PageID(directory: model.overview?.document, destination: model.destination)
	}

	/// A page leaves with the transition it was drawn with, so a drilled page
	/// always leaves the way it came, as going back is how it's left.
	private var pageTransition: MotionTransition {
		switch model.arrival {
		case .drill: MotionTransition("drill", insertion: MotionTransition.push.insertion, removal: MotionTransition.pop.removal)
		case .back: MotionTransition("back", insertion: MotionTransition.pop.insertion, removal: MotionTransition.page.removal)
		case .peer: .page
		}
	}

	/// Where the backup and snapshot notices' Show Settings land: the control
	/// each is about, in Backups.
	static let backupNoticeTarget = "backups.last"
	static let snapshotNoticeTarget = "snapshots.list"
	/// The sidebar's Read-only line shows this one again after it was closed.
	static let readOnlyNotice = "readOnlyBanner"

	private var isSetupBannerShown: Bool {
		model.isSetupPending && model.destination == .screen(.budget)
	}

	@ViewBuilder private var bannerStack: some View {
		VStack(spacing: 0) {
			NoticeStack(notices)
		}
	}

	/// Every notice that applies now, toned by what it means, minus the ones the person closed.
	/// What each one says when it comes back is in design/layouts.md §9.
	var notices: [NoticeItem] {
		var items: [NoticeItem] = []
		let today = WorkspaceModel.today()
		func add(_ id: String, _ kind: Notice.Kind, _ message: String, happened: String = "", action: Notice.Action?, lasts: NoticeDismissals.Lasts) {
			let news = "\(message)|\(happened)"
			guard !model.dismissals.hides(id, saying: news) else { return }
			items.append(NoticeItem(id: id, kind: kind, message: message, action: action) { model.dismissals.dismiss(id, saying: news, lasts: lasts) })
		}
		if let notice = model.readOnlyNotice {
			let action = notice.action.map { action in
				Notice.Action(action.title) {
					switch action {
					case .showIntegrityReport: model.showIntegrityReport()
					}
				}
			}
			add(Self.readOnlyNotice, .warning, notice.message, action: action, lasts: .thisOpening)
		}
		if let notice = model.overview?.documentNotice, !notice.needsAnswer {
			add("documentBanner", .info, notice.message, action: nil, lasts: .thisOpening)
		}
		let showSettings = Notice.Action(BackupWords.showSettings) { model.showSettings(target: Self.backupNoticeTarget) }
		if let backup = model.settings?.backup {
			// A new day's failure is a new one, and so is one after a backup that worked.
			let run = "\(today)|\(backup.lastAt?.timeIntervalSince1970 ?? 0)"
			if let problem = backup.lastProblem {
				add(NoticeDismissals.backup, .error, BackupWords.lastBackupFailed(problem), happened: run, action: showSettings, lasts: .untilItChanges)
			} else if let note = backup.lastNote {
				add(NoticeDismissals.backup, .warning, note, action: showSettings, lasts: .untilItChanges)
			}
		}
		if model.settings?.needsBackupFolder == true {
			add("backupFolderBanner", .warning, BackupWords.folderBanner, action: Notice.Action(BackupWords.folderBannerAction, identifier: "backupFolderBannerAction", run: chooseBackupFolder), lasts: .openings(3))
		}
		if model.settings?.folderIsUnavailable == true {
			add(NoticeDismissals.backupFolderUnavailable, .error, BackupWords.folderUnavailable, action: Notice.Action(BackupWords.folderBannerAction, identifier: "backupFolderUnavailableAction", run: chooseBackupFolder), lasts: .thisOpening)
		}
		if model.overview?.scheduleProblem != nil {
			add(NoticeDismissals.schedules, .warning, "We couldn't add the bills and paychecks that auto-post, so your balances may be missing some. We'll try again every few minutes.", happened: today, action: model.destination == .screen(.bills) ? nil : Notice.Action("Show Bills") { model.go(to: .screen(.bills)) }, lasts: .untilItChanges)
		}
		if let overview = model.overview, let problem = overview.snapshotProblem {
			add(NoticeDismissals.snapshots, .warning, SnapshotWords.banner(problem: problem, fromImport: overview.snapshotProblemIsImport), happened: "\(today)|\(problem)", action: Notice.Action(BackupWords.showSettings) { model.showSettings(target: Self.snapshotNoticeTarget) }, lasts: .untilItChanges)
		}
		if isSetupBannerShown {
			items.append(NoticeItem(id: "setupBanner", kind: .action, message: OnboardingWords.Nudge.line, action: Notice.Action(OnboardingWords.Nudge.action) { Task { await model.startFinishingSetup() } }) { model.setupFinished() })
		}
		if let reminder = model.billReminder {
			let showBills = Notice.Action("Show Bills", identifier: "billReminder.show") {
				model.go(to: .screen(.bills))
				model.dismissBillReminder()
			}
			items.append(NoticeItem(id: "billReminder", kind: .info, message: reminder, action: model.destination == .screen(.bills) ? nil : showBills) { model.dismissBillReminder() })
		}
		if let result = model.withholdingResult {
			items.append(NoticeItem(id: "withholdingResult", kind: .success, message: result, action: Notice.Action("Undo", identifier: "withholdingUndo") { Task { await model.undoWithholding() } }) { model.dismissWithholdingResult() })
		}
		return items
	}

	private func chooseBackupFolder() {
		Task {
			guard let folder = await BackupFolderPicker.choose() else { return }
			await model.settings?.chooseFolderFromBanner(folder)
		}
	}

	/// The screen for the current destination.
	@ViewBuilder var page: some View {
		if model.destination == .screen(.budget) {
			BudgetScreen(workspace: model)
		} else if model.destination == .screen(.bills) {
			BillsScreen(workspace: model)
		} else if model.destination == .screen(.rules) {
			RulesScreen(workspace: model)
		} else if model.destination == .screen(.statements) {
			StatementsScreen(workspace: model)
		} else if model.destination == .screen(.forecast) {
			ForecastScreen(workspace: model)
		} else if model.destination == .screen(.whatIfs) {
			WhatIfsScreen(workspace: model)
		} else if model.destination == .screen(.tax) {
			TaxScreen(workspace: model)
		} else if model.destination == .screen(.wrapped) {
			WrappedScreen(workspace: model)
		} else if model.destination == .screen(.magicMoney) {
			MagicMoneyScreen(workspace: model, conversation: conversation)
		} else if model.destination == .screen(.goals) {
			GoalsScreen(workspace: model)
		} else if case .goal(let id) = model.destination {
			GoalsScreen(workspace: model, focusing: id)
				.id(id)
		} else if model.destination == .screen(.accounts) {
			AccountsScreen(workspace: model)
		} else if case .combined(let kind) = model.destination {
			CombinedRegisterScreen(workspace: model, kind: kind)
				.id(kind)
		} else if case .account(let id) = model.destination {
			AccountRegisterScreen(workspace: model, accountID: id)
				.id(id)
		} else if model.destination == .screen(.reports) {
			DashboardScreen(workspace: model)
		} else if case .report(.card(let id)) = model.destination {
			DashboardScreen(workspace: model, opening: id)
				.id(id)
		} else if case .report(let report) = model.destination {
			ReportFocusScreen(workspace: model, report: report)
				.id(report.rawValue)
		} else if model.destination == .screen(.netProfit) {
			NetProfitScreen(workspace: model)
		} else if model.destination == .screen(.sankey) {
			SankeyScreen(workspace: model)
		} else if model.destination == .screen(.customReports) {
			CustomReportsScreen(workspace: model)
		} else {
			ScreenView(destination: model.destination, title: model.title(of: model.destination))
		}
	}
}

/// A page's identity: a new budget or a new destination is a new page, which
/// fades through from the last one, or pushes in when opened from a row.
private struct PageID: Hashable {
	let directory: URL?
	let destination: Destination
}
