import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every envelope's tax bucket and every tag's meaning in one dialog (TAX-9, TAX-10).
/// Save writes the changes as one undo step.
struct TaxSetupSheet: View {
	let model: TaxSetupModel
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(TaxSetupWords.title) {
			if model.isLoaded {
				VStack(alignment: .leading, spacing: Spacing.s5) {
					envelopes
					tags
					if let problem = model.problem {
						ProblemNote(text: problem)
							.accessibilityIdentifier("taxSetup.problem")
					}
				}
			} else if model.loadFailed {
				VStack(spacing: Spacing.s3) {
					ProblemNote(text: TaxSetupWords.loadFailed)
					Button(TaxSetupWords.tryAgain) { Task { await model.load() } }
						.buttonStyle(.secondary)
						.accessibilityIdentifier("taxSetup.tryAgain")
				}
				.frame(maxWidth: .infinity, minHeight: 200)
			} else {
				ScreenState(kind: .loading).frame(minHeight: 200)
			}
		} footer: {
			Button("Cancel") { dismiss() }
				.buttonStyle(.secondary)
			Button("Save") {
				Task { if await model.save() { dismiss() } }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(!model.hasChanges || model.isReadOnly || model.isSaving)
			.accessibilityIdentifier("taxSetup.save")
		}
		.tracksUnsavedEdits(model.hasChanges, isReady: model.isLoaded)
		.task { await model.load() }
	}

	private var envelopes: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SectionTitle(TaxSetupWords.envelopes)
			Intro(text: TaxSetupWords.envelopesIntro)
			ForEach(model.groups) { group in
				VStack(alignment: .leading, spacing: Spacing.s1) {
					Text(group.name)
						.font(.text(.caption, weight: .semibold))
						.foregroundStyle(.textSecondary)
						.padding(.leading, Spacing.s1)
						.accessibilityAddTraits(.isHeader)
					GroupedRows {
						ForEach(Array(group.envelopes.enumerated()), id: \.element.id) { index, envelope in
							if index > 0 { Divider().overlay(Color.separator) }
							EnvelopeBucketRow(model: model, envelope: envelope)
						}
					}
				}
			}
			Intro(text: TaxSetupWords.mixedNote)
		}
		.containerIdentifier("taxSetup.envelopes")
	}

	private var tags: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SectionTitle(TaxSetupWords.tags)
			Intro(text: TaxSetupWords.tagsIntro)
			if model.tags.isEmpty {
				Intro(text: TaxSetupWords.noTags)
			} else {
				GroupedRows {
					ForEach(Array(model.tags.enumerated()), id: \.element.id) { index, tag in
						if index > 0 { Divider().overlay(Color.separator) }
						TagMeaningRow(model: model, tag: tag)
					}
				}
			}
		}
		.containerIdentifier("taxSetup.tags")
	}
}

private struct Intro: View {
	let text: String

	var body: some View {
		Text(text)
			.font(.text(.body))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}
}

private struct EnvelopeBucketRow: View {
	let model: TaxSetupModel
	let envelope: TaxSetupModel.Envelope

	private var bucket: TaxBucket? { model.bucket(for: envelope) }

	/// The core flags only the saved bucket, so the note shows until the choice changes.
	private var oppositeNote: String? {
		guard envelope.countsOpposite, let saved = envelope.saved, bucket == saved else { return nil }
		return TaxBuckets.oppositeNote(saved, kind: envelope.kind)
	}

	var body: some View {
		HStack(spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(envelope.name)
					.font(.text(.body))
					.foregroundStyle(.textPrimary)
				if envelope.archived || envelope.hidden {
					Text(envelope.archived ? TaxSetupWords.archived : TaxSetupWords.hidden)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
				}
				if let oppositeNote {
					Text(oppositeNote)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("taxSetup.opposite.\(envelope.id)")
				}
			}
			Spacer(minLength: Spacing.s4)
			// The outer nil is an unknown stored bucket, shown until a pick replaces it (TAX-10).
			Picker(envelope.name, selection: Binding<TaxBucket??>(
				get: { model.showsUnknownBucket(envelope) ? nil : .some(bucket) },
				set: { choice in if case .some(let picked) = choice { model.setBucket(picked, for: envelope) } }
			)) {
				ForEach(TaxBuckets.all, id: \.self) { Text(TaxBuckets.name($0)).tag(TaxBucket??.some($0)) }
				Divider()
				Text(TaxBuckets.noBucket).tag(TaxBucket??.some(nil))
				if model.showsUnknownBucket(envelope) {
					Text(TaxBuckets.unknownBucket).tag(TaxBucket??.none)
				}
			}
			.labelsHidden()
			.fixedSize()
			.disabled(model.isReadOnly)
			.help(model.showsUnknownBucket(envelope) ? "" : bucket.map(TaxBuckets.description) ?? TaxBuckets.noBucketDescription)
			.accessibilityIdentifier("taxSetup.envelope.\(envelope.id)")
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
	}
}

private struct TagMeaningRow: View {
	let model: TaxSetupModel
	let tag: TaxSetupModel.Tag

	private var meaning: TaxSetupModel.TagChoice { model.meaning(for: tag) }

	private var help: String {
		switch meaning {
		case .bucket(let bucket): TaxBuckets.description(bucket)
		case .leaveOut, .notMapped, .unknown: ""
		}
	}

	var body: some View {
		HStack(spacing: Spacing.s4) {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text("#\(tag.name)")
					.font(.text(.body))
					.foregroundStyle(.textPrimary)
				Text(TaxBuckets.transactionCount(tag.count))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
			Spacer(minLength: Spacing.s4)
			Picker("#\(tag.name)", selection: Binding(get: { meaning }, set: { model.setMeaning($0, for: tag) })) {
				Text(TaxBuckets.notMapped).tag(TaxSetupModel.TagChoice.notMapped)
				Divider()
				ForEach(TaxBuckets.all, id: \.self) { Text(TaxBuckets.name($0)).tag(TaxSetupModel.TagChoice.bucket($0)) }
				Divider()
				Text(TaxBuckets.leaveOut).tag(TaxSetupModel.TagChoice.leaveOut)
				if tag.saved == .unknown {
					Text(TaxBuckets.unknownBucket).tag(TaxSetupModel.TagChoice.unknown)
				}
			}
			.labelsHidden()
			.fixedSize()
			.disabled(model.isReadOnly)
			.help(help)
			.accessibilityIdentifier("taxSetup.tag.\(tag.name)")
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Size.row)
	}
}
