import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// CSV-3: what each column holds, how dates and amounts are read, and the first
/// rows as they will be imported. A pre-filled mapping is a proposal until Continue.
struct CsvMapperStep: View {
	@Bindable var model: CsvImportModel
	@State private var showsMore = false

	var body: some View {
		if let mapper = model.mapper, let mapping = model.mapping {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				notes(mapper)
				if !model.savedMappings.isEmpty { startFromSaved }
				if mapper.needsDelimiter { delimiter(mapper, mapping) }
				columns(mapper, mapping)
				options(mapper, mapping)
				preview(mapper)
			}
		}
	}

	@ViewBuilder private func notes(_ mapper: CsvMapperView) -> some View {
		if let mismatch = mapper.expectedMismatch?.looksLike {
			ProblemNote(text: CsvWords.looksLike(mismatch)).accessibilityIdentifier("csv.mismatch")
		}
		if let text = CsvWords.proposal(mapper.proposal) {
			Text(text).foregroundStyle(.textSecondary).accessibilityIdentifier("csv.proposal")
		}
		if mapper.proposal == .none, !mapper.savedMatches.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(CsvWords.useSavedHeading).font(.text(.body, weight: .semibold))
				ForEach(mapper.savedMatches, id: \.id) { match in
					if let saved = model.savedMappings.first(where: { $0.id == match.id }) {
						Button(match.name) { Task { await model.start(from: saved) } }
					}
				}
			}
		}
		ForEach(mapper.problems, id: \.self) { problem in
			ProblemNote(text: CsvWords.problem(problem))
		}
		ForEach(mapper.notices, id: \.self) { notice in
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(CsvWords.notice(notice)).font(.text(.caption)).foregroundStyle(.textSecondary)
				if notice == .ynabRegister {
					Button(YnabWords.menuTitle) { model.importFromYnabInstead() }
						.accessibilityIdentifier("csv.importFromYnab")
				}
			}
		}
	}

	private var startFromSaved: some View {
		Menu(CsvWords.startFromSaved) {
			ForEach(model.savedMappings, id: \.id) { saved in
				Button(saved.name) { Task { await model.start(from: saved) } }
			}
		}
		.fixedSize()
		.accessibilityIdentifier("csv.startFromSaved")
	}

	private func delimiter(_ mapper: CsvMapperView, _ mapping: CsvMapping) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(CsvWords.delimiterQuestion)
			Picker("Separator", selection: Binding(get: { mapping.delimiter }, set: { value in Task { await model.edit { $0.delimiter = value } } })) {
				Text("Choose").tag(CsvDelimiter?.none)
				ForEach([CsvDelimiter.comma, .semicolon, .tab, .pipe], id: \.self) { Text(CsvWords.title($0)).tag(Optional($0)) }
			}
			.segmentedChoice()
			.accessibilityIdentifier("csv.delimiter")
			ForEach(Array(mapper.rawLines.prefix(4).enumerated()), id: \.offset) { _, line in
				Text(line).font(.system(.caption, design: .monospaced)).foregroundStyle(.textSecondary).lineLimit(1)
			}
		}
	}

	private func columns(_ mapper: CsvMapperView, _ mapping: CsvMapping) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(CsvWords.columnsHeading).font(.text(.body, weight: .semibold))
			GroupedRows {
				ForEach(Array(mapper.columns.enumerated()), id: \.offset) { index, header in
					if index > 0 { Divider().padding(.leading, Spacing.s4) }
					HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
						VStack(alignment: .leading, spacing: Spacing.s0) {
							Text(CsvWords.columnLabel(index, header: header, hasHeader: mapping.hasHeader)).font(.text(.body, weight: .medium))
							Text(samples(mapper, index)).font(.text(.caption)).foregroundStyle(.textSecondary).lineLimit(1)
						}
						Spacer(minLength: Spacing.s3)
						Picker("Role of column \(index + 1)", selection: Binding(
							get: { mapping.roles.indices.contains(index) ? mapping.roles[index] : nil },
							set: { role in Task { await model.setRole(role, forColumn: index) } }
						)) {
							Text(CsvWords.noRole).tag(CsvRole?.none)
							Divider()
							ForEach(model.roles, id: \.self) { Text(CsvWords.title($0)).tag(Optional($0)) }
						}
						.labelsHidden()
						.frame(width: 190)
						.accessibilityIdentifier("csv.role.\(index)")
					}
					.padding(.horizontal, Spacing.s4)
					.padding(.vertical, Spacing.s2)
				}
			}
		}
	}

	private func samples(_ mapper: CsvMapperView, _ column: Int) -> String {
		mapper.sampleCells.prefix(3).compactMap { $0.indices.contains(column) ? $0[column] : nil }.filter { !$0.isEmpty }.joined(separator: ", ")
	}

	private func options(_ mapper: CsvMapperView, _ mapping: CsvMapping) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				if case .ambiguous = mapper.date.proof {
					Text(CsvWords.dateAmbiguous)
					ForEach(Array(mapper.date.samples.prefix(3).enumerated()), id: \.offset) { _, sample in
						Text(CsvWords.ambiguousSample(sample)).font(.text(.caption)).foregroundStyle(.textSecondary)
					}
				} else if case .proven(let format) = mapper.date.proof {
					Text(CsvWords.provenFormat(format)).font(.text(.caption)).foregroundStyle(.textSecondary)
						.accessibilityIdentifier("csv.dateProof")
				} else if case .noneFit = mapper.date.proof {
					ProblemNote(text: CsvWords.dateNoneFit)
				}
				Picker(CsvWords.dateFormatQuestion, selection: Binding(
					get: { mapping.dateFormat },
					set: { value in Task { await model.edit { $0.dateFormat = value } } }
				)) {
					Text("Choose").tag(CsvDateFormat?.none)
					ForEach([CsvDateFormat.yearMonthDay, .monthDayYear, .dayMonthYear], id: \.self) { Text(CsvWords.title($0)).tag(Optional($0)) }
				}
				.accessibilityIdentifier("csv.dateFormat")
			}
			Toggle(CsvWords.firstLineIsHeader, isOn: Binding(
				get: { mapping.hasHeader }, set: { value in Task { await model.edit { $0.hasHeader = value } } }
			))
			.accessibilityIdentifier("csv.hasHeader")
			if !model.savedForHeaderless.isEmpty {
				Menu(CsvWords.useSavedHeading) {
					ForEach(model.savedForHeaderless, id: \.id) { saved in
						Button(saved.name) { Task { await model.start(from: saved) } }
					}
				}
				.fixedSize()
			}
			if mapping.hasSingleAmount {
				Toggle(CsvWords.reverseSigns, isOn: Binding(
					get: { mapping.reverseSigns }, set: { value in Task { await model.edit { $0.reverseSigns = value } } }
				))
				.accessibilityIdentifier("csv.reverseSigns")
			}
			MoreOptions(identifier: "csv.more", isExpanded: $showsMore) {
				VStack(alignment: .leading, spacing: Spacing.s3) {
					if model.hasExcludedColumn {
						Toggle(CsvWords.tagExcluded, isOn: Binding(get: { model.tagExcluded }, set: { value in Task { await model.toggleTagExcluded(value) } }))
							.accessibilityIdentifier("csv.tagExcluded")
					}
					Picker(CsvWords.decimalMark, selection: Binding(
						get: { mapping.decimalMark }, set: { value in Task { await model.edit { $0.decimalMark = value } } }
					)) {
						ForEach([CsvDecimalMark.automatic, .point, .comma], id: \.self) { Text(CsvWords.title($0)).tag($0) }
					}
					if mapping.roles.contains(.tags) {
						Picker(CsvWords.tagSeparator, selection: Binding(
							get: { mapping.tagSeparator }, set: { value in Task { await model.edit { $0.tagSeparator = value } } }
						)) {
							ForEach([CsvTagSeparator.comma, .semicolon, .pipe, .space, .whole], id: \.self) { Text(CsvWords.title($0)).tag($0) }
						}
					}
					Stepper(
						"\(CsvWords.skipFirst): \(mapping.skipFirst)",
						value: Binding(get: { Int(mapping.skipFirst) }, set: { value in Task { await model.edit { $0.skipFirst = UInt32(max(0, value)) } } }),
						in: 0...50
					)
					Stepper(
						"\(CsvWords.skipLast): \(mapping.skipLast)",
						value: Binding(get: { Int(mapping.skipLast) }, set: { value in Task { await model.edit { $0.skipLast = UInt32(max(0, value)) } } }),
						in: 0...50
					)
				}
			}
		}
	}

	private func preview(_ mapper: CsvMapperView) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(CsvWords.previewHeading).font(.text(.body, weight: .semibold))
			if mapper.sample.isEmpty {
				Text(CsvWords.nothingReadable).foregroundStyle(.textSecondary)
			} else {
				GroupedRows {
					ForEach(Array(mapper.sample.enumerated()), id: \.offset) { index, row in
						if index > 0 { Divider().padding(.leading, Spacing.s4) }
						HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
							Text(row.date).foregroundStyle(.textSecondary)
							Text(rowText(row))
							Spacer(minLength: Spacing.s3)
							Text(model.format.currency(row.amount)).font(.figures(.body))
						}
						.font(.text(.body))
						.padding(.horizontal, Spacing.s4)
						.padding(.vertical, Spacing.s2)
						.accessibilityElement(children: .combine)
					}
				}
				.accessibilityIdentifier("csv.preview")
			}
			Text(CsvWords.moneyTotals(moneyIn: mapper.moneyIn, moneyOut: mapper.moneyOut, format: model.format))
				.font(.text(.caption)).foregroundStyle(.textSecondary)
			if mapper.unreadable > 0 {
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(CsvWords.unreadableRows(mapper.unreadable)).font(.text(.caption))
					ForEach(mapper.refusalSamples, id: \.number) { refusal in
						Text(CsvWords.refusal(number: refusal.number, reason: refusal.reason))
							.font(.text(.caption)).foregroundStyle(.textSecondary)
					}
				}
			}
			if let offered = mapper.balance?.offered {
				Text(CsvWords.balanceOffered(offered, format: model.format)).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		}
	}

	private func rowText(_ row: CsvSampleRow) -> String {
		var parts = [row.payee ?? "No payee"]
		if let notes = row.notes, !notes.isEmpty { parts.append(notes) }
		if let category = row.category { parts.append(category) }
		if let account = row.account { parts.append(account) }
		return parts.joined(separator: ", ")
	}
}
