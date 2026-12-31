import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Statement balance against what's cleared (R-ACC-3). Rows are checked off
/// in the register; Finish locks them once the difference is zero. In a
/// narrow window its groups move onto lines of their own rather than squeeze,
/// and a line added while reconciling stays until the bar closes, so Finish
/// doesn't move as the difference shrinks.
struct ReconcileBar: View {
	let model: ReconcileModel
	let format: MoneyFormat
	let updateValue: (() -> Void)?
	/// Interest that waits is asked about before the statement balance.
	let interest: AccountInterestModel?
	let done: () -> Void
	@State private var statement: AmountFieldModel
	@State private var figuresWidth: CGFloat = 0
	@State private var actionsWidth: CGFloat = 0

	init(model: ReconcileModel, format: MoneyFormat, updateValue: (() -> Void)?, interest: AccountInterestModel? = nil, done: @escaping () -> Void) {
		self.model = model
		self.format = format
		self.updateValue = updateValue
		self.interest = interest
		self.done = done
		_statement = State(initialValue: AmountFieldModel(amount: model.statementBalance ?? 0, style: .commaDot, reader: CoreAmountReader()))
	}

	static let valueHint = "Update Value sets the whole balance, so uncleared transactions can still leave a difference."

	var body: some View {
		Group {
			if let interest, let entry = interest.waiting.first {
				InterestEntryRow(entry: entry, answers: interest.answers, place: .reconciling, cancel: done)
					.id(entry.id)
			} else {
				statementBalance
			}
		}
		.padding(.horizontal, Spacing.s5)
		.padding(.vertical, Spacing.s3)
		.background(Color.accentSoft)
		.motion(.settle, value: interest?.waiting.first?.id)
		.containerIdentifier("reconcile.bar")
	}

	private var statementBalance: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ReflowLines(spacing: Spacing.s5, lineSpacing: Spacing.s2) {
				entry
				if let result = model.result {
					figures(result)
				}
				actions
			}
			if model.result?.offersAdjustment == false, updateValue != nil {
				Text(Self.valueHint)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityIdentifier("reconcile.valueHint")
			}
		}
	}

	private var entry: some View {
		HStack(spacing: Spacing.s2) {
			HStack(spacing: Spacing.s1) {
				Text("Statement balance")
					.font(.text(.body, weight: .medium))
				WhatsThis("Reconciling", "Match this register to your bank statement: check off what the statement shows until the difference is zero.")
			}
			AmountTextField(field: statement, takesFocus: true, label: "Statement balance") { exit in
				if exit == .done || exit == .next { check() }
				if exit == .cancel { done() }
			}
			.frame(width: 130)
			.accessibilityIdentifier("reconcile.statement")
			Button("Check") { check() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("reconcile.check")
		}
		.fixedSize()
	}

	private func figures(_ result: Reconciliation) -> some View {
		HStack(spacing: Spacing.s4) {
			LabeledFigure(title: "Cleared", value: format.reconciling(result.cleared))
			LabeledFigure(title: "Difference", value: format.reconciling(result.difference))
				.foregroundStyle(result.difference == 0 ? Color.moneyAvailable : Color.moneyOverspent)
				.accessibilityIdentifier("reconcile.difference")
		}
		.fixedSize()
		.onGeometryChange(for: CGFloat.self, of: \.size.width) { figuresWidth = max(figuresWidth, $0) }
		.frame(minWidth: figuresWidth, alignment: .leading)
	}

	private var actions: some View {
		HStack(spacing: Spacing.s2) {
			if let result = model.result, result.difference != 0 {
				if result.offersAdjustment {
					Button("Add Adjustment") { Task { await model.addAdjustment() } }
						.buttonStyle(.secondary)
						.help("Adds a cleared transaction for the difference")
						.accessibilityIdentifier("reconcile.adjust")
				} else if let updateValue {
					Button("Update Value…", action: updateValue)
						.buttonStyle(.secondary)
						.accessibilityIdentifier("reconcile.updateValue")
				}
			}
			Button("Cancel", role: .cancel) { done() }
				.buttonStyle(.secondary)
			Button("Finish") {
				Task { if await model.finish() { done() } }
			}
			.buttonStyle(.primary)
			.disabled(!model.isBalanced)
			.accessibilityIdentifier("reconcile.finish")
		}
		.fixedSize()
		.onGeometryChange(for: CGFloat.self, of: \.size.width) { actionsWidth = max(actionsWidth, $0) }
		.frame(minWidth: actionsWidth, alignment: .trailing)
	}

	private func check() {
		Task {
			if let amount = await statement.commit() { await model.check(amount) }
		}
	}
}

/// Groups side by side at their own widths, each starting a new line when it
/// doesn't fit beside the one before. The last group keeps to the trailing edge.
struct ReflowLines: Layout {
	let spacing: CGFloat
	let lineSpacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
		let width = room(proposal.width, sizes)
		let frames = Self.frames(for: sizes, width: width, spacing: spacing, lineSpacing: lineSpacing)
		return CGSize(width: max(width, sizes.map(\.width).max() ?? 0), height: frames.map(\.maxY).max() ?? 0)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
		let frames = Self.frames(for: sizes, width: bounds.width, spacing: spacing, lineSpacing: lineSpacing)
		for (subview, frame) in zip(subviews, frames) {
			subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
		}
	}

	private func room(_ offered: CGFloat?, _ sizes: [CGSize]) -> CGFloat {
		if let offered, offered.isFinite { return offered }
		return sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
	}

	static func frames(for sizes: [CGSize], width: CGFloat, spacing: CGFloat, lineSpacing: CGFloat) -> [CGRect] {
		var lines: [[Int]] = [[]]
		var used: CGFloat = 0
		for (index, size) in sizes.enumerated() {
			if let last = lines.last, !last.isEmpty, used + spacing + size.width > width {
				lines.append([])
				used = 0
			}
			used += (lines[lines.count - 1].isEmpty ? 0 : spacing) + size.width
			lines[lines.count - 1].append(index)
		}
		var frames = Array(repeating: CGRect.zero, count: sizes.count)
		var top: CGFloat = 0
		for line in lines where !line.isEmpty {
			let height = line.map { sizes[$0].height }.max() ?? 0
			var x: CGFloat = 0
			for index in line {
				let size = sizes[index]
				let left = index == sizes.count - 1 ? max(x, width - size.width) : x
				frames[index] = CGRect(x: left, y: top + (height - size.height) / 2, width: size.width, height: size.height)
				x = left + size.width + spacing
			}
			top += height + lineSpacing
		}
		return frames
	}
}
