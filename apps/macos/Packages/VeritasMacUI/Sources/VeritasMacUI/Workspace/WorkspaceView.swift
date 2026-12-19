import SwiftUI
import VeritasDesign
import VeritasKit

struct WorkspaceView: View {
	@Bindable var model: WorkspaceModel
	let tour: GuidedTour
	@State private var paletteChoice: PaletteItem?
	@Environment(AssistantSettings.self) private var assistant: AssistantSettings?
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	private var offersAssistant: Bool { assistant?.offersPanel ?? false }

	var body: some View {
		NavigationSplitView {
			SidebarView(model: model)
				.navigationSplitViewColumnWidth(min: 200, ideal: Size.sidebar, max: 320)
		} detail: {
			detailColumn
		}
		.disabled(model.isPageCovered)
		.toolbar(model.wrappedStoryYear == nil ? .automatic : .hidden, for: .windowToolbar)
		.environment(\.focusRequest, model.focusRequest)
		.onChange(of: model.isSettingsShown) { _, shown in
			// The page is enabled again a turn later; ask for focus then.
			if !shown { Task { @MainActor in model.focusRequest += 1 } }
		}
		.accessibilityHidden(model.isPageCovered)
		.overlay {
			if let year = model.wrappedStoryYear {
				WrappedStoryView(workspace: model, year: year)
					.id(year)
					.motionTransition(.fade)
			}
		}
		.blur(radius: model.isSettingsShown && !reduceTransparency ? Blur.scrim : 0)
		.motion(.overlay, value: model.isSettingsShown)
		.onChange(of: model.overview?.document) {
			model.isSettingsShown = false
			model.closeWrappedStory()
		}
		.overlay {
			SettingsPopup(model: model, isShown: model.isSettingsShown)
		}
		.sheet(isPresented: $model.isPaletteShown, onDismiss: activatePaletteChoice) {
			CommandPaletteView(index: model.paletteIndex, format: model.format) { item in
				paletteChoice = item
				model.isPaletteShown = false
			}
		}
	}

	private var detailColumn: some View {
		ZStack {
			page
				.id(pageID)
				.motionTransition(pageTransition)
				.onAppear { if !loadsOnArrival { Signposts.pageReady() } }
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
					.motion(.settle, value: banners)
			}
			.navigationTitle(model.title(of: model.destination))
			.environment(\.identities, model.identities)
			.environment(\.tagDirectory, model.tagDirectory)
			.toolbar { WorkspaceToolbar(model: model, offersAssistant: offersAssistant) }
			.inspector(isPresented: Binding(get: { offersAssistant && model.isAssistantShown }, set: { model.isAssistantShown = $0 })) {
				if let assistant {
					AssistantInspector(workspace: model, settings: assistant)
						.id(model.overview?.document)
						.inspectorColumnWidth(min: 260, ideal: 320, max: 480)
				}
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

	private var isSetupBannerShown: Bool {
		model.isSetupPending && model.destination == .screen(.budget)
	}

	@ViewBuilder private var bannerStack: some View {
		VStack(spacing: 0) {
			if let notice = model.readOnlyNotice {
				ReadOnlyBanner(notice: notice) { action in
					switch action {
					case .showIntegrityReport: model.showIntegrityReport()
					}
				}
				.motionTransition(.reveal)
			}
			if let notice = model.overview?.documentNotice {
				documentBanner(notice)
					.accessibilityIdentifier("documentBanner")
					.motionTransition(.reveal)
			}
			if let problem = model.settings?.backup.lastProblem {
				NoticeBanner(symbol: "exclamationmark.triangle", message: BackupWords.lastBackupFailed(problem), actionTitle: BackupWords.showSettings) {
					model.go(to: .screen(.settings))
				}
				.accessibilityIdentifier("backupBanner")
				.motionTransition(.reveal)
			} else if let note = model.settings?.backup.lastNote {
				NoticeBanner(symbol: "exclamationmark.triangle", message: note, actionTitle: BackupWords.showSettings) {
					model.go(to: .screen(.settings))
				}
				.accessibilityIdentifier("backupBanner")
				.motionTransition(.reveal)
			}
			if model.settings?.needsBackupFolder == true {
				NoticeBanner(symbol: "externaldrive.badge.exclamationmark", message: BackupWords.folderBanner, actionTitle: BackupWords.folderBannerAction, actionIdentifier: "backupFolderBannerAction") {
					chooseBackupFolder()
				}
				.accessibilityIdentifier("backupFolderBanner")
				.motionTransition(.reveal)
			}
			if model.settings?.folderIsUnavailable == true {
				NoticeBanner(symbol: "externaldrive.badge.xmark", message: BackupWords.folderUnavailable, actionTitle: BackupWords.folderBannerAction, actionIdentifier: "backupFolderUnavailableAction") {
					chooseBackupFolder()
				}
				.accessibilityIdentifier("backupFolderUnavailableBanner")
				.motionTransition(.reveal)
			}
			if let problem = model.overview?.scheduleProblem {
				NoticeBanner(symbol: "calendar.badge.exclamationmark", message: "Bills didn't post today. \(problem)", actionTitle: "Show bills") {
					model.go(to: .screen(.bills))
				}
				.accessibilityIdentifier("scheduleBanner")
				.motionTransition(.reveal)
			}
			if let overview = model.overview, let problem = overview.snapshotProblem {
				NoticeBanner(symbol: "clock.badge.exclamationmark", message: SnapshotWords.banner(problem: problem, fromImport: overview.snapshotProblemIsImport), actionTitle: "Show settings") {
					model.go(to: .screen(.settings))
				}
				.accessibilityIdentifier("snapshotBanner")
				.motionTransition(.reveal)
			}
			setupBanner
			if let reminder = model.billReminder {
				NoticeBanner(symbol: "calendar.badge.clock", message: reminder, actionTitle: "Show bills", actionIdentifier: "billReminder.show", action: {
					model.go(to: .screen(.bills))
					model.dismissBillReminder()
				}, dismiss: { model.dismissBillReminder() })
				.accessibilityIdentifier("billReminder")
				.motionTransition(.reveal)
			}
			if let result = model.withholdingResult {
				NoticeBanner(symbol: "checkmark.circle", message: result, actionTitle: "Undo", actionIdentifier: "withholdingUndo", action: { Task { await model.undoWithholding() } }, dismiss: { model.dismissWithholdingResult() })
					.accessibilityIdentifier("withholdingResult")
					.motionTransition(.reveal)
			}
			FindBar(isShown: $model.isFindShown)
		}
	}

	@ViewBuilder private func documentBanner(_ notice: DocumentNotice) -> some View {
		let symbol = notice.stopsSaving ? "exclamationmark.octagon" : "exclamationmark.triangle"
		if case .missing = notice {
			NoticeBanner(symbol: symbol, message: notice.message, actionTitle: DocumentWords.saveElsewhere, actionIdentifier: "saveElsewhere") {
				Task { await model.saveElsewhere() }
			}
		} else {
			NoticeBanner(symbol: symbol, message: notice.message)
		}
	}

	private func chooseBackupFolder() {
		Task {
			guard let folder = await BackupFolderPicker.choose() else { return }
			await model.settings?.chooseFolderFromBanner(folder)
		}
	}

	@ViewBuilder private var setupBanner: some View {
		if model.isSetupPending, model.destination == .screen(.budget) {
			NoticeBanner(symbol: "tray.and.arrow.down", message: OnboardingWords.Nudge.line, actionTitle: OnboardingWords.Nudge.action) {
				Task { await model.startFinishingSetup() }
			}
			.accessibilityIdentifier("setupBanner")
			.motionTransition(.reveal)
		}
	}

	/// Which banners show, so the page below settles when one comes or goes.
	private var banners: [Bool] {
		[model.readOnly != nil, model.settings?.backup.lastProblem != nil, model.settings?.backup.lastNote != nil, model.settings?.needsBackupFolder == true, model.settings?.folderIsUnavailable == true, model.overview?.scheduleProblem != nil, model.overview?.snapshotProblem != nil, isSetupBannerShown, model.withholdingResult != nil]
	}

	/// The screen for the current destination.
	@ViewBuilder private var page: some View {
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
		} else if model.destination == .screen(.proposals) {
			ProposalsScreen(workspace: model)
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

	/// Runs after the palette has gone, so a command that opens a sheet
	/// doesn't race the palette's own sheet off the window.
	private func activatePaletteChoice() {
		guard let item = paletteChoice else { return }
		paletteChoice = nil
		model.activate(item)
	}
}

/// A page's identity: a new budget or a new destination is a new page, which
/// fades through from the last one, or pushes in when opened from a row.
private struct PageID: Hashable {
	let directory: URL?
	let destination: Destination
}
