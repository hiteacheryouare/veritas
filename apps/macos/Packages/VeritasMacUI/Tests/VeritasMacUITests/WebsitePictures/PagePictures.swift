import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The page width a 1392-point window leaves beside the sidebar.
@MainActor
enum PagePictures {
	static let width = ScreenPicture.size.width - Size.sidebar - 1

	nonisolated static let all: [WebsitePicture] = [
		WebsitePicture(name: "budget", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let screen = BudgetScreenModel(workspace: workspace, month: PictureHousehold.month)
				await screen.load()
				let window = Picture.stage(CGSize(width: width, height: 1_000)) {
					BudgetScreen(workspace: workspace, screen: screen)
				}
				defer { window.close() }
				try await Picture.take("budget", [.light, .dark], in: window)
			}
		}
	]
}
