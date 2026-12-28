import SwiftUI
import VeritasDesign
import VeritasKit

/// Every page's order and spacing (design/system.md §14): the summary, one line of help for
/// newcomers, then the sections.
struct PageScaffold<Summary: View, Sections: View>: View {
	var explainer: String?
	/// A notice above the page has already left 8 of the 16.
	var isUnderNotice = false
	@ViewBuilder let summary: Summary
	@ViewBuilder let sections: Sections
	@Environment(\.experienceLevel) private var level

	private var shownExplainer: String? { level.showsExplainers ? explainer : nil }

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s6) {
				if Summary.self != EmptyView.self || shownExplainer != nil {
					VStack(alignment: .leading, spacing: Spacing.s3) {
						summary
						if let shownExplainer { Explainer(shownExplainer) }
					}
				}
				sections
			}
			.padding(.top, isUnderNotice ? Spacing.s2 : Spacing.s4)
			.padding(.horizontal, Spacing.s5)
			.padding(.bottom, Spacing.s6)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.background(.surfaceWindow)
	}
}
