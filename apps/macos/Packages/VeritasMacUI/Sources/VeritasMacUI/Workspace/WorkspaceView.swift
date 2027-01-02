import SwiftUI
import VeritasDesign
import VeritasKit

struct WorkspaceView: View {
	static let sidebarMinimumWidth: CGFloat = 200

	@Bindable var model: WorkspaceModel
	let tour: GuidedTour
	@State var cardFlight = CardFlight()
	@Environment(TakeoverCenter.self) private var takeovers: TakeoverCenter?
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	var body: some View {
		NavigationSplitView {
			SidebarView(model: model)
				.navigationSplitViewColumnWidth(min: Self.sidebarMinimumWidth, ideal: Size.sidebar, max: 320)
		} detail: {
			detailColumn
		}
		.disabled(model.isPageCovered)
		.drawsCardsEarly(WalletScreen.firstCards(in: model.cards))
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
		.asksForCardPassword(model.cardSecrets)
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
				.modifier(ToastClearance())
				.id(pageID)
				.motionTransition(pageTransition)
				.onAppear { if !loadsOnArrival { Signposts.pageReady() } }
			CardFlightLayer(flight: cardFlight)
		}
		.coordinateSpace(.named(CardFlight.space))
		.environment(\.cardFlight, cardFlight)
		.motion(.pageIn, value: pageID)
			.tourOverlay(tour, isOnStepScreen: model.destination == tour.destination)
			.onChange(of: tour.current) {
				if let destination = tour.destination {
					model.go(to: destination)
				}
			}
			.sharesNotices(notices)
			.overlay {
				if let toasts {
					LiftedToast(center: toasts)
				}
			}
			.onChange(of: model.destination) { _, destination in
				model.dismissWithholdingResult()
				if let card = cardFlight.left(for: destination, arrival: model.arrival, in: model) { model.pendingCardID = card }
			}
			.onChange(of: model.settings?.folderState.url) { _, folder in
				if folder != nil { model.dismissals.restore(BackupFolderReminder.id) }
			}
			.onChange(of: model.stepCount) { _, step in
				toasts?.clear(unlessTagged: step)
			}
			.onChange(of: model.cardNews) { _, news in
				if let news { toasts?.offerUndo(news.message, icon: news.icon, in: model, step: news.step) }
			}
			.onChange(of: model.interestNews) { _, news in
				if let news { toasts?.offerUndo(news.message, icon: news.icon, in: model, step: news.step) }
			}
			.holdsWorkingStrip()
			.navigationTitle(model.title(of: model.destination))
			.environment(\.identities, model.identities)
			.environment(\.tagDirectory, model.tagDirectory)
			.toolbar { WorkspaceToolbar(model: model) }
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
		if cardFlight.holdsStill(to: model.destination, arrival: model.arrival) { return .flight }
		return switch model.arrival {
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

	/// Every notice that applies now, toned by what it means, minus the ones the person closed.
	/// What each one says when it comes back is in design/layouts.md §9.
	var notices: [NoticeItem] {
		var items: [NoticeItem] = []
		let today = WorkspaceModel.today()
		func add(_ id: String, _ kind: Notice.Kind, _ message: String, happened: String = "", action: Notice.Action?, link: Notice.Link? = nil, lasts: NoticeDismissals.Lasts) {
			let news = "\(message)|\(happened)"
			guard !model.dismissals.hides(id, saying: news) else { return }
			items.append(NoticeItem(id: id, kind: kind, message: message, action: action, link: link) { model.dismissals.dismiss(id, saying: news, lasts: lasts) })
		}
		if let notice = model.readOnlyNotice {
			let action = notice.action.map { action in
				Notice.Action(action.title) {
					switch action {
					case .showIntegrityReport: model.showIntegrityReport()
					}
				}
			}
			let learnMore = notice.learnMore.map { Notice.Link(GuideLink.title, url: $0) }
			add(Self.readOnlyNotice, .warning, notice.message, action: action, link: learnMore, lasts: .thisOpening)
		}
		if let notice = model.overview?.documentNotice, !notice.needsAnswer {
			var happened = ""
			if case .writtenAgain(_, _, let generation) = notice { happened = generation }
			add("documentBanner", .info, notice.message, happened: happened, action: nil, lasts: .thisOpening)
		}
		if model.lostLoanInterest > 0 {
			let count = Notice.Action(InterestWords.countInNetProfit) {
				Task { await model.perform(.interest(command: .countLostInterest, today: WorkspaceModel.today())) }
			}
			add(NoticeDismissals.lostInterest, .warning, InterestWords.lost(model.lostLoanInterest), action: model.readOnly == nil ? count : nil, lasts: .untilItChanges)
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
		if let reminder = model.settings?.folderReminder(model.dismissals) {
			items.append(NoticeItem(id: BackupFolderReminder.id, kind: .warning, message: reminder.message, action: Notice.Action(BackupWords.folderBannerAction, identifier: "backupFolderBannerAction", run: chooseBackupFolder), dismiss: reminder.close))
		}
		if model.settings?.folderIsUnavailable == true {
			add(NoticeDismissals.backupFolderUnavailable, .error, BackupWords.folderUnavailable, action: Notice.Action(BackupWords.folderBannerAction, identifier: "backupFolderUnavailableAction", run: chooseBackupFolder), lasts: .thisOpening)
		}
		if let unadded = model.overview?.unaddedEntries {
			add(NoticeDismissals.schedules, .warning, unadded.words, happened: today, action: model.destination == unadded.page ? nil : Notice.Action(unadded.showPage) { model.go(to: unadded.page) }, lasts: .untilItChanges)
		}
		if let overview = model.overview, let problem = overview.snapshotProblem {
			add(NoticeDismissals.snapshots, .warning, SnapshotWords.banner(problem: problem, fromImport: overview.snapshotProblemIsImport), happened: "\(today)|\(problem)", action: Notice.Action(BackupWords.showSettings) { model.showSettings(target: Self.snapshotNoticeTarget) }, lasts: .untilItChanges)
		}
		if isSetupBannerShown {
			items.append(NoticeItem(id: "setupBanner", kind: .action, message: OnboardingWords.Nudge.line, action: Notice.Action(OnboardingWords.Nudge.action) { Task { await model.startFinishingSetup() } }) { model.setupFinished() })
		}
		if let reminder = model.billReminder {
			let page = model.billReminderPage
			let show = Notice.Action(BillWords.show(page), identifier: "billReminder.show") {
				model.go(to: .screen(page))
				model.dismissBillReminder()
			}
			items.append(NoticeItem(id: "billReminder", kind: .info, message: reminder, action: model.destination == .screen(page) ? nil : show) { model.dismissBillReminder() })
		}
		if let result = model.withholdingResult {
			items.append(NoticeItem(id: "withholdingResult", kind: .success, isJustDone: true, message: result, action: Notice.Action("Undo", identifier: "withholdingUndo") { Task { await model.undoWithholding() } }) { model.dismissWithholdingResult() })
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
		} else if model.destination == .screen(.automations) {
			AutomationsScreen(workspace: model)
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
			MagicMoneyScreen(workspace: model)
		} else if model.destination == .screen(.goals) {
			GoalsScreen(workspace: model)
		} else if case .goal(let id) = model.destination {
			GoalsScreen(workspace: model, focusing: id)
				.id(id)
		} else if model.destination == .screen(.wallet) {
			WalletScreen(workspace: model)
		} else if model.destination == .screen(.accounts) {
			AccountsScreen(workspace: model)
		} else if case .combined(let kind) = model.destination {
			CombinedRegisterScreen(workspace: model, kind: kind)
				.id(kind)
		} else if case .account(let id) = model.destination, model.cards.card(forAccount: id) != nil {
			CardScreen(workspace: model, accountID: id)
				.id(id)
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

/// Room for the undo toast and the working strip under a page's last row. It stays once either has shown, until the page
/// is left, or the rows would move under the pointer as they go.
struct ToastClearance: ViewModifier {
	@Environment(ToastCenter.self) private var toasts: ToastCenter?
	@Environment(StripRoom.self) private var stripRoom: StripRoom?
	@State private var kept: CGFloat = 0

	private var room: CGFloat {
		let toast = toasts.map { $0.current == nil ? 0 : max($0.height, Size.controlLarge) } ?? 0
		let (strip, lift) = (stripRoom?.height ?? 0, stripRoom?.lift ?? 0)
		let bars = toast > 0 ? toast + lift : strip
		return bars > 0 ? bars + 2 * Spacing.s5 : 0
	}

	func body(content: Content) -> some View {
		content
			.contentMargins(.bottom, max(room, kept), for: .scrollContent)
			.environment(\.toastRoom, max(room, kept))
			.onChange(of: room, initial: true) { kept = max(kept, $1) }
	}
}

extension EnvironmentValues {
	/// The same room, for an AppKit scroll view: content margins don't reach one.
	@Entry var toastRoom: CGFloat = 0
}
