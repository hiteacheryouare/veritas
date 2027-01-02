import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// One window. It keeps its budget and its place across relaunches.
struct WorkspaceWindow: View {
	static let id = "workspace"
	/// The sidebar at its 252 plus the one-month Budget page (design/layouts.md).
	static let minimumSize = CGSize(width: 927, height: 560)

	@State private var model = WorkspaceModel(
		library: LaunchEnvironment.library(),
		localSettings: LaunchEnvironment.localSettings,
		recents: LaunchEnvironment.recentBudgets,
		offersUpgradeAfterImport: LaunchEnvironment.offersUpgradeAfterImport,
		hints: LaunchEnvironment.hints,
		offersBankFile: true,
		panels: LaunchEnvironment.panels,
		bridgeRoot: LaunchEnvironment.bridgeRoot,
		bridgeDefaults: LaunchEnvironment.bridgeDefaults,
		bridgeHelper: LaunchEnvironment.bridgeHelper
	)
	@State private var tour = GuidedTour(defaults: LaunchEnvironment.tourDefaults)
	@State private var takeovers = TakeoverCenter()
	@State private var toasts = ToastCenter()
	@State private var stripRoom = StripRoom()
	@State private var splash: LaunchSplash?
	@State private var ownWindow = WindowBox()
	@State private var firstScreenLockup: CGRect?
	@State private var sidebarLockup: CGRect?
	@SceneStorage("destination") private var storedDestination = Destination.start
	@SceneStorage("budgetDocument") private var storedBudgetDocument = ""
	/// A file Finder or the Dock asked to open before this window had restored.
	@State private var launchDocument: URL?
	@AppStorage(ExperienceLevel.storageKey, store: AppPreferences.store) private var experience = ExperienceLevel.default
	/// Dense is an app preference: a change in one window reaches the others.
	@AppStorage(BudgetPreferences.denseKey, store: AppPreferences.store) private var dense = false

	private var tagColorSetter: ((String, String?) -> Void)? {
		guard model.readOnly == nil else { return nil }
		return { tag, color in Task { await model.setTagColor(tag, color) } }
	}

	init() {
		self.init(splash: LaunchEnvironment.launchSplash())
	}

	init(splash: LaunchSplash?) {
		_splash = State(initialValue: splash)
	}

	/// Set outside every sheet and popover the window presents, so they get it too.
	var body: some View {
		TakeoverHost(center: takeovers, bottomRoom: stripRoom.lift) {
			window
		}
		.overlay { WorkingStripHost(jobs: model.working, room: stripRoom) }
		.onChange(of: takeovers.isActive, initial: true) { _, active in
			model.isTakeoverShown = active
			toasts.isCovered = active
		}
		.keepsNoWindowPicture()
		.environment(toasts)
		.environment(stripRoom)
		.environment(\.experienceLevel, experience)
		.veritasRootTint()
			.onChange(of: dense) { _, dense in
				if model.isDense != dense { model.setDense(dense) }
			}
	}

	@State private var showsOpening = false
	@State private var openingLine = "Opening budget"

	@ViewBuilder private var window: some View {
		@Bindable var model = model
		// A modifier on an if/else belongs to each branch, so an overlay here would start over when the budget replaces the blank window.
		ZStack {
			if let flow = model.onboarding {
				OnboardingView(
					flow: flow,
					chooseZip: chooseActualZip,
					isCovered: splash?.isShown == true,
					lockupMoved: { if splash?.isShown == true { firstScreenLockup = $0 } }
				)
			} else if let lesson = model.lessonReplay {
				LessonReplayView(lesson: lesson, close: model.endLessonReplay)
			} else if model.phase == .open, Self.buildsWorkspace(during: splash?.stage), model.openingName != nil || !showsOpening {
				WorkspaceView(model: model, tour: tour)
					.environment(\.launchCovers, splash?.isShown == true)
					.environment(\.sidebarLockupMoved, splash?.isShown == true ? { sidebarLockup = $0 } : nil)
			} else if model.phase == .open || !model.hasRestored || model.openingName != nil || showsOpening {
				ScreenState(kind: .loading, line: openingLine, isFullPage: true, progress: model.openingMeter.amount?.fraction, delay: showsOpening ? 0 : Motion.Duration.readyGate)
			} else {
				FirstScreenView(
					model: model,
					start: start,
					isCovered: splash?.isShown == true,
					lockupMoved: { if splash?.isShown == true { firstScreenLockup = $0 } }
				)
			}
			if let desk = model.csvDraft?.desk {
				Color.clear.allowsHitTesting(false).errorAlert(model: desk)
			}
			if let splash, splash.isShown {
				LaunchSplashView(splash: splash, landing: landing)
					.transition(.identity)
			}
		}
		.frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
		.background(.surfaceWindow)
		.busyGate(model.openingName != nil, shows: $showsOpening)
		.onChange(of: model.openingName, initial: true) { _, name in
			if let name {
				openingLine = "Opening \(name)"
			} else if model.phase == .open {
				AccessibilityNotification.Announcement(WorkingWords.opened(model.overview?.name ?? "Budget")).post()
			}
		}
		.environment(\.identities, model.identities)
		.environment(\.tagDirectory, model.tagDirectory)
		.environment(\.setTagColor, tagColorSetter)
		.focusedSceneValue(\.workspace, model)
		.focusedSceneValue(\.tour, tour)
		.fileImporter(isPresented: $model.isImportPanelShown, allowedContentTypes: [.zip]) { result in
			guard case .success(let zip) = result else { return }
			Task { await importActualZip(zip) }
		}
		.fileDialogMessage("Choose the .zip from Export data in Actual's settings.")
		.fileImporter(isPresented: Binding(
			get: { model.isTransactionFilePickerShown && LaunchEnvironment.transactionFileWithoutPanel == nil },
			set: { model.isTransactionFilePickerShown = $0 }
		), allowedContentTypes: model.onboarding == nil ? Self.bankFileTypes : Self.statementFileTypes) { result in
			guard case .success(let file) = result else { return }
			readBankFile(file)
		}
		.onChange(of: model.isTransactionFilePickerShown) { _, shown in
			guard shown, let stub = LaunchEnvironment.transactionFileWithoutPanel else { return }
			model.isTransactionFilePickerShown = false
			model.reviewTransactionFile(stub.data, named: stub.name)
		}
		.fileImporter(isPresented: Binding(
			get: { model.isAppCsvPickerShown && LaunchEnvironment.appCsvWithoutPanel == nil },
			set: { model.isAppCsvPickerShown = $0 }
		), allowedContentTypes: Self.csvFileTypes, allowsMultipleSelection: false) { result in
			guard case .success(let files) = result, let file = files.first else { return model.appCsvPickerCancelled() }
			readAppCsv(file)
		} onCancellation: {
			model.appCsvPickerCancelled()
		}
		.fileDialogMessage("Choose a CSV from Mint, Monarch, Copilot or any app that exports one.")
		.onChange(of: model.isAppCsvPickerShown) { _, shown in
			guard shown, let stub = LaunchEnvironment.appCsvWithoutPanel else { return }
			model.isAppCsvPickerShown = false
			model.reviewAppCsv(stub.data, named: stub.name)
		}
		.fileImporter(isPresented: Binding(
			get: { model.isYnabPickerShown && LaunchEnvironment.ynabWithoutPanel == nil },
			set: { model.isYnabPickerShown = $0 }
		), allowedContentTypes: Self.ynabFileTypes, allowsMultipleSelection: true) { result in
			guard case .success(let files) = result else { return }
			readYnabFiles(files)
		}
		.fileDialogMessage(YnabWords.pickerMessage)
		.onChange(of: model.isYnabPickerShown) { _, shown in
			guard shown, let stub = LaunchEnvironment.ynabWithoutPanel else { return }
			model.isYnabPickerShown = false
			reviewYnab(stub)
		}
		.takeover(item: sheetBinding(.small), size: .small, onDismiss: { model.presentWithholdingOffer() }) { sheet in
			sheetContent(sheet)
		}
		.takeover(item: sheetBinding(.medium), size: .medium, onDismiss: { model.presentWithholdingOffer() }) { sheet in
			sheetContent(sheet)
		}
		.takeover(item: sheetBinding(.large), size: .large, onDismiss: { model.presentWithholdingOffer() }) { sheet in
			sheetContent(sheet)
		}
		.takeover(item: $model.withholding, size: .medium) { withholding in
			WithholdingSheet(model: withholding)
		}
		.takeover(item: $model.transactionImport, size: ImportTransactionsSheet.size) { transactionImport in
			ImportTransactionsSheet(model: transactionImport)
		}
		.takeover(item: $model.csvImport, size: .large, onDismiss: { model.csvSheetDismissed() }) { csvImport in
			CsvImportSheet(model: csvImport)
		}
		.takeover(item: $model.ynabImport, size: .large) { ynabImport in
			YnabImportSheet(model: ynabImport)
		}
		.takeover(item: $model.ynabPairs, size: .large) { ynabPairs in
			YnabPairsSheet(model: ynabPairs)
		}
		.takeover(isPresented: Binding(get: { !model.actualEdits.isEmpty && model.onboarding == nil }, set: { if !$0 { model.dismissActualEdits() } }), size: .medium) {
			ActualEditsSheet(lines: ActualEditWords.lines(model.actualEdits, format: model.format))
		}
		.takeover(item: $model.csvMappings, size: .medium) { csvMappings in
			CsvMappingsSheet(model: csvMappings)
		}
		.takeover(item: $model.upgrade, size: .medium) { upgrade in
			UpgradeDialog(model: upgrade, format: model.format)
		}
		.takeover(item: Binding(get: { model.reverting?.question }, set: { question in
			if question == nil { model.reverting = nil }
		}), size: .small) { question in
			if let reverting = model.reverting {
				UpgradeQuestionSheet(model: reverting, question: question, format: model.format)
			}
		}
		.takeover(isPresented: $model.isOpenPickerShown, size: .medium) {
			OpenBudgetSheet(recents: model.recents) { budget in
				Task { await model.openListedBudget(budget) }
			} openOther: {
				Task { await model.openOther() }
			} delete: { budget in
				model.askToDelete(name: budget.name, document: budget.document)
			}
			.confirmsBudgetDeletion(model)
		}
		.asksAboutDocuments(model)
		.offersToOpenCopies(model)
		.reviewsExports(model)
		.onOpenURL { url in
			guard url.isFileURL, url.pathExtension == DocumentNames.fileExtension else { return }
			if model.hasRestored {
				Task { await model.openDocument(url) }
			} else {
				launchDocument = url
			}
		}
		.confirmsBudgetDeletion(model, isActive: !model.isOpenPickerShown)
		.errorAlert(model: model)
		.valueBelowZeroPrompt(model: model)
		.onChange(of: model.destination) { _, destination in
			storedDestination = destination
		}
		.onChange(of: model.overview?.document) { _, document in
			storedBudgetDocument = document?.path(percentEncoded: false) ?? ""
			if document == nil { tour.stop() }
		}
		.offersUpgradeThenTour(model, tour: tour)
		.reloadsWaitForEditors(model)
		.background(WindowReader(window: ownWindow))
		.onBecomingKey { $0.silenceHeldKeys() }
		.task {
			Signposts.firstFrame()
			OpenWorkspaces.shared.add(model, in: ownWindow)
			model.go(to: storedDestination)
			let document = LaunchEnvironment.budgetToOpenOnLaunch ?? launchDocument ?? restoredBudgetDocument
			let isOpenedFromFinder = document != nil && document == launchDocument
			launchDocument = nil
			if await !model.restore(document: document, asking: isOpenedFromFinder), document != nil {
				storedBudgetDocument = ""
			}
			if let opened = launchDocument {
				launchDocument = nil
				await model.openDocument(opened)
			}
			model.startOnboardingIfFirstLaunch()
			// Normally the phase change has released it already; this covers a launch with no budget to open.
			splash?.openFinished()
		}
		.onChange(of: model.phase) { _, phase in
			splash?.phaseChanged(to: phase)
		}
		.onDisappear {
			Task { await model.closeWindow() }
		}
	}

	private func sheetBinding(_ size: TakeoverSize) -> Binding<WorkspaceSheet?> {
		Binding(
			get: { model.sheet.flatMap { $0.takeoverSize == size ? $0 : nil } },
			set: { if $0 == nil, model.sheet?.takeoverSize == size { model.sheet = nil } }
		)
	}

	@ViewBuilder private func sheetContent(_ sheet: WorkspaceSheet) -> some View {
		switch sheet {
		case .integrityReport:
			IntegrityReportSheet(report: model.integrityReport) { await model.dismissOldScaleNotice() }
		case .addTransaction:
			TransactionSheet(workspace: model, accountID: model.accountOnScreen)
		case .moveMoney:
			MoveMoneySheet(workspace: model, fromID: model.currentAccountID)
		case .manageTags:
			TagManagerSheet(workspace: model)
		}
	}

	/// Building an open budget's window takes many frames, so it waits under
	/// the launch logo until the logo's clock has run, rather than stall it.
	static func buildsWorkspace(during splash: LaunchSplash.Stage?) -> Bool {
		splash != .playing
	}

	private var landing: LaunchSplashView.Landing? {
		model.phase == .open && model.onboarding == nil ? sidebarLockup.map { .sidebar($0) } : firstScreenLockup.map { .firstScreen($0) }
	}

	private var restoredBudgetDocument: URL? {
		storedBudgetDocument.isEmpty ? nil : URL(filePath: storedBudgetDocument)
	}

	private func start(_ source: OnboardingFlow.Source) {
		if source == .actual, let zip = LaunchEnvironment.importWithoutPanel {
			model.chosenSource = source
			Task { await importActualZip(zip) }
		} else {
			model.start(from: source)
		}
	}

	private func chooseActualZip() {
		if let zip = LaunchEnvironment.importWithoutPanel {
			Task { await importActualZip(zip) }
		} else {
			model.isImportPanelShown = true
		}
	}

	private static let csvFileTypes = CsvWords.fileExtensions.compactMap { UTType(filenameExtension: $0) }
	private static let statementFileTypes = OnboardingFlow.statementFileExtensions.compactMap { UTType(filenameExtension: $0) }
	private static let bankFileTypes = statementFileTypes + csvFileTypes

	private static let ynabFileTypes = [UTType.zip] + ["csv", "tsv", "txt"].compactMap { UTType(filenameExtension: $0) }

	private func readYnabFiles(_ urls: [URL]) {
		guard let files = model.ynabFiles(at: urls) else { return }
		reviewYnab(files)
	}

	/// Onboarding's YNAB step takes the files itself, so the new budget becomes the flow's own.
	private func reviewYnab(_ files: [YnabFile]) {
		if let flow = model.onboarding {
			flow.reviewYnabFiles(files)
		} else {
			model.reviewYnabFiles(files)
		}
	}

	private func readAppCsv(_ file: URL) {
		let scoped = file.startAccessingSecurityScopedResource()
		defer { if scoped { file.stopAccessingSecurityScopedResource() } }
		do {
			model.reviewAppCsv(try Data(contentsOf: file), named: file.lastPathComponent)
		} catch {
			model.appCsvPickerCancelled()
			model.alert = ErrorAlert(title: DocumentWords.cannotRead(file.lastPathComponent), message: DocumentWords.cannotReadAdvice)
		}
	}

	private func readBankFile(_ file: URL) {
		let scoped = file.startAccessingSecurityScopedResource()
		defer { if scoped { file.stopAccessingSecurityScopedResource() } }
		do {
			model.reviewTransactionFile(try Data(contentsOf: file), named: file.lastPathComponent)
		} catch {
			model.alert = ErrorAlert(title: DocumentWords.cannotRead(file.lastPathComponent), message: DocumentWords.cannotReadAdvice)
		}
	}

	private func importActualZip(_ zip: URL) async {
		if let flow = model.onboarding {
			await flow.importActualZip(zip)
		} else {
			await model.startImport(ofActualZip: zip)
		}
	}
}

private extension WorkspaceSheet {
	var takeoverSize: TakeoverSize {
		switch self {
		case .manageTags: .small
		case .integrityReport, .addTransaction, .moveMoney: .medium
		}
	}
}

extension View {
	func offersToOpenCopies(_ model: WorkspaceModel) -> some View {
		background { CopyPrompt(model: model) }
	}
}

/// A view, not a modifier, so reading the pending copy in its body is what brings the confirm up.
private struct CopyPrompt: View {
	let model: WorkspaceModel

	var body: some View {
		let copy = model.pendingCopy
		Color.clear.takeoverConfirm(
			item: Binding(get: { copy }, set: { if $0 == nil { model.pendingCopy = nil } }),
			title: \.message
		) { copy in
			ConfirmButton(DocumentWords.copyAccept) {
				Task { await model.openAsCopy(copy) }
			}
			.accessibilityIdentifier("copyPrompt.accept")
		}
	}
}

/// The tour waits for onboarding to end, for what an import has to show first, and for the upgrade list when
/// onboarding was left before its page.
private struct UpgradeThenTour: ViewModifier {
	let model: WorkspaceModel
	let tour: GuidedTour

	private struct Moment: Equatable {
		let document: URL?
		let isWaiting: Bool
	}

	private var moment: Moment {
		Moment(
			document: model.overview?.document,
			isWaiting: model.onboarding != nil || model.isImportFollowUpPending || model.isCheckingUpgradeOffer || model.upgrade != nil
		)
	}

	func body(content: Content) -> some View {
		content.onChange(of: moment) { _, moment in
			guard moment.document != nil, !moment.isWaiting else { return }
			Task {
				await model.presentPendingUpgrade()
				guard model.upgrade == nil else { return }
				tour.offer(await model.tourBudget())
			}
		}
	}
}

private extension View {
	func offersUpgradeThenTour(_ model: WorkspaceModel, tour: GuidedTour) -> some View {
		modifier(UpgradeThenTour(model: model, tour: tour))
	}
}
