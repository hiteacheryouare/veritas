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
		},
		WebsitePicture(name: "goals", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let goals = GoalsScreenModel(workspace: workspace)
				await goals.load()
				goals.showArchive(true)
				let window = Picture.stage(CGSize(width: width, height: 680)) {
					GoalsScreen(workspace: workspace, goals: goals)
				}
				defer { window.close() }
				try await Picture.take("goals", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 390)))
			}
		},
		WebsitePicture(name: "goal-reached", appearances: [.light]) {
			try await PictureHousehold.open { workspace in
				let goals = GoalsScreenModel(workspace: workspace)
				await goals.load()
				let laptop = try #require(goals.open.first { $0.name == "New Laptop" })
				try #require(await goals.retarget(laptop, target: laptop.available, date: nil))
				goals.focus(laptop.id)
				let window = Picture.stage(CGSize(width: width, height: 680)) {
					GoalsScreen(workspace: workspace, goals: goals)
				}
				defer { window.close() }
				try await Picture.take("goal-reached", [.light], in: window, crop: .rect(CGRect(x: 0, y: 0, width: 580, height: 285)))
			}
		},
		WebsitePicture(name: "wrapped-story", appearances: [.dark]) {
			try await wrapped { workspace, model in
				let biggest = try #require(model.moments.firstIndex { $0.kind == .shape }, "the year has a biggest month")
				model.show(biggest)
				let window = Picture.stage(ScreenPicture.size) { WrappedStoryView(workspace: workspace, model: model) }
				defer { window.close() }
				try await Picture.take("wrapped-story", [.dark], in: window)
			}
		},
		WebsitePicture(name: "wrapped-wall", appearances: [.dark]) {
			try await wrapped { workspace, model in
				model.showWall()
				model.hidesAmounts = true
				let window = Picture.stage(ScreenPicture.size) { WrappedStoryView(workspace: workspace, model: model) }
				defer { window.close() }
				try await Picture.take("wrapped-wall", [.dark], in: window)
			}
		},
		WebsitePicture(name: "wrapped-pdf", appearances: [.light]) {
			try await wrapped { _, model in
				let choice = WrappedPDFChoice()
				choice.showsAmounts = true
				let story = try #require(model.pdfStory(choice))
				let pdf = try #require(WrappedExport.pdf(story.moments, credit: story.credit))
				try Picture.write(Picture.pages(pdf, [0, 1, 2, -1], height: 360), named: "wrapped-pdf", .light)
			}
		},
		WebsitePicture(name: "tax-pdf", appearances: [.light]) {
			try await PictureHousehold.open { workspace in
				let tax = TaxSummaryModel(workspace: workspace, thisYear: 2026)
				await tax.load()
				let pdf = TaxPDF.data(try #require(tax.document, "the household has a tax summary"))
				try Picture.write(Picture.pages(pdf, [0, 1, -1], height: 360), named: "tax-pdf", .light)
			}
		}
	]

	private static func wrapped(_ body: (WorkspaceModel, WrappedModel) async throws -> Void) async throws {
		try await PictureHousehold.open { workspace in
			let model = WrappedModel(workspace: workspace, year: 2026, today: PictureHousehold.today)
			await model.load()
			try #require(!model.moments.isEmpty, "the household has a 2026 to wrap")
			try await body(workspace, model)
		}
	}
}
