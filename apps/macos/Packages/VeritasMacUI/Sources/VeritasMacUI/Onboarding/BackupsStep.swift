import SwiftUI
import VeritasDesign
import VeritasKit

/// Choosing where backups go. It can be skipped; the window keeps asking until a folder is set.
struct BackupsStep: View {
	let flow: OnboardingFlow
	let advance: () -> Void

	var body: some View {
		StepScroll {
			StepHeading(title: OnboardingWords.Backups.title, line: OnboardingWords.Backups.line)
			if let folder = flow.backupFolder {
				Text(OnboardingWords.Backups.chosen(folder.path(percentEncoded: false)))
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("onboarding.backups.chosen")
			} else {
				Text(OnboardingWords.Backups.suggestion)
					.font(.figures(.body))
					.foregroundStyle(.textSecondary)
			}
		} actions: {
			if flow.backupFolder != nil {
				Button(OnboardingWords.Chrome.continue, action: advance)
					.primaryAction()
					.accessibilityIdentifier("onboarding.continue")
			} else {
				Button(OnboardingWords.Backups.skip) { Task { await flow.skipBackupFolder() } }
					.secondaryAction()
					.disabled(flow.isBusy)
					.accessibilityIdentifier("onboarding.backups.skip")
				Button(OnboardingWords.Backups.choose, action: choose)
					.primaryAction()
					.disabled(flow.isBusy)
					.accessibilityIdentifier("onboarding.backups.choose")
			}
		}
	}

	private func choose() {
		Task {
			guard let folder = await BackupFolderPicker.choose(prompt: OnboardingWords.Backups.panelPrompt, message: OnboardingWords.Backups.panelMessage) else { return }
			await flow.chooseBackupFolder(folder)
		}
	}
}
