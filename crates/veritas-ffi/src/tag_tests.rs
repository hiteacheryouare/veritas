use std::sync::Arc;

use veritas_domain::BudgetData;

use crate::session::{Core, Session};
use crate::test_support::{Scratch, imported};
use crate::{
	Command, EntityKind, FfiError, NoteSegment, TagSummary, TransactionDraft, apply_tag_completion,
	parse_notes,
};

type Open = (Scratch, Core<crate::session::NativeStore>);

fn data(core: &Core<crate::session::NativeStore>) -> BudgetData {
	core.call(|session| Ok(session.data()?.clone())).unwrap()
}

fn undo_name(core: &Core<crate::session::NativeStore>) -> Option<String> {
	core.state().unwrap().undo_name
}

fn redo_name(core: &Core<crate::session::NativeStore>) -> Option<String> {
	core.state().unwrap().redo_name
}

fn tags(core: &Core<crate::session::NativeStore>) -> Vec<TagSummary> {
	core.call(|session| {
		Ok(veritas_session::register::tag_summaries(session.data()?)
			.into_iter()
			.map(|tag| TagSummary {
				name: tag.name,
				color: tag.color,
				hidden: tag.hidden,
				count: tag.count as u64,
				id: tag.id.map(|id| id.to_string()),
			})
			.collect())
	})
	.unwrap()
}

fn named(core: &Core<crate::session::NativeStore>, name: &str) -> Option<TagSummary> {
	tags(core).into_iter().find(|tag| tag.name == name)
}

fn rows(
	scratch: &Scratch,
	core: &Core<crate::session::NativeStore>,
	table: &str,
) -> Vec<Vec<Option<String>>> {
	let conn = crate::test_support::exported_actual_db(scratch.root(), core);
	let mut statement = conn
		.prepare(&format!("SELECT * FROM {table} ORDER BY id"))
		.unwrap();
	let columns = statement.column_count();
	statement
		.query_map([], |row| {
			(0..columns)
				.map(|at| {
					row.get::<_, rusqlite::types::Value>(at)
						.map(|value| match value {
							rusqlite::types::Value::Null => None,
							rusqlite::types::Value::Integer(n) => Some(n.to_string()),
							rusqlite::types::Value::Text(text) => Some(text),
							other => Some(format!("{other:?}")),
						})
				})
				.collect()
		})
		.unwrap()
		.map(Result::unwrap)
		.collect()
}

fn account(core: &Core<crate::session::NativeStore>) -> String {
	data(core)
		.accounts
		.values()
		.find(|account| !account.tombstone && !account.closed)
		.unwrap()
		.id
		.to_string()
}

fn draft(account: &str, notes: &str) -> TransactionDraft {
	TransactionDraft {
		id: None,
		account_id: account.to_owned(),
		date: "2026-11-14".to_owned(),
		amount: -2_500,
		payee_id: None,
		payee_name: Some("Corner Shop".to_owned()),
		category_id: None,
		notes: Some(notes.to_owned()),
		cleared: false,
		splits: Vec::new(),
	}
}

fn set_color(core: &Core<crate::session::NativeStore>, tag: &str, color: Option<&str>) {
	core.perform(Command::SetTagColor {
		tag: tag.to_owned(),
		color: color.map(ToOwned::to_owned),
	})
	.unwrap();
}

#[test]
fn saving_a_transaction_with_a_tag_in_its_notes_writes_no_tags_row() {
	let (scratch, core): Open = imported("small");
	let before = rows(&scratch, &core, "tags");
	let account = account(&core);

	let change = core
		.perform(Command::AddTransaction {
			transaction: draft(&account, "lunch #brand-new-tag and #another"),
		})
		.unwrap();
	assert!(
		change
			.entities
			.iter()
			.all(|entity| entity.kind != EntityKind::Tag),
		"{change:?}"
	);
	assert_eq!(rows(&scratch, &core, "tags"), before);
	let id = change
		.entities
		.iter()
		.find(|entity| entity.kind == EntityKind::Transaction)
		.and_then(|entity| entity.id.clone())
		.unwrap();

	core.perform(Command::EditTransaction {
		transaction_id: id,
		transaction: draft(&account, "lunch #edited-tag"),
	})
	.unwrap();
	assert_eq!(rows(&scratch, &core, "tags"), before);

	let listed = named(&core, "edited-tag").unwrap();
	assert_eq!(
		(listed.count, listed.color, listed.hidden),
		(1, None, false)
	);
}

#[test]
fn a_tag_color_is_set_cleared_and_undone_as_one_step() {
	let (scratch, core): Open = imported("small");
	let account = account(&core);
	core.perform(Command::AddTransaction {
		transaction: draft(&account, "trip #holiday"),
	})
	.unwrap();
	let before = rows(&scratch, &core, "tags");

	set_color(&core, "holiday", Some("#AA00ff"));
	assert_eq!(
		named(&core, "holiday").unwrap().color.as_deref(),
		Some("#AA00ff")
	);
	assert_eq!(undo_name(&core).as_deref(), Some("Set Tag Color"));
	let after = rows(&scratch, &core, "tags");
	assert_eq!(after.len(), before.len() + 1);
	let row = after
		.iter()
		.find(|row| row[1].as_deref() == Some("holiday"))
		.unwrap();
	assert_eq!(
		row[1..],
		[
			Some("holiday".to_owned()),
			Some("#AA00ff".to_owned()),
			None,
			Some("0".to_owned()),
			Some("0".to_owned())
		]
	);

	set_color(&core, "holiday", None);
	assert_eq!(named(&core, "holiday").unwrap().color, None);

	core.undo().unwrap();
	assert_eq!(
		named(&core, "holiday").unwrap().color.as_deref(),
		Some("#AA00ff")
	);
	assert_eq!(redo_name(&core).as_deref(), Some("Set Tag Color"));
	core.undo().unwrap();
	assert_eq!(named(&core, "holiday").unwrap().color, None);
	let created = rows(&scratch, &core, "tags")
		.into_iter()
		.find(|row| row[1].as_deref() == Some("holiday"))
		.unwrap();
	assert_eq!(
		created[4].as_deref(),
		Some("1"),
		"undoing a create tombstones the row"
	);
	core.redo().unwrap();
	core.redo().unwrap();
	assert_eq!(named(&core, "holiday").unwrap().color, None);
}

#[test]
fn deleting_hiding_and_reviving_a_tag_are_named_undo_steps_that_never_hard_delete() {
	let (scratch, core): Open = imported("small");
	let account = account(&core);
	core.perform(Command::AddTransaction {
		transaction: draft(&account, "#kept"),
	})
	.unwrap();

	core.perform(Command::CreateTag {
		tag: "kept".to_owned(),
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Add Tag"));
	set_color(&core, "kept", Some("#112233"));

	core.perform(Command::SetTagsHidden {
		tags: vec!["kept".to_owned()],
		hidden: true,
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Hide Tag"));
	assert!(
		named(&core, "kept").unwrap().hidden,
		"hidden tags stay in tags()"
	);
	core.perform(Command::SetTagsHidden {
		tags: vec!["kept".to_owned()],
		hidden: false,
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Show Tag"));

	core.perform(Command::DeleteTags {
		tags: vec!["kept".to_owned()],
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Delete Tag"));
	let tombstoned = rows(&scratch, &core, "tags")
		.into_iter()
		.find(|row| row[1].as_deref() == Some("kept"))
		.unwrap();
	assert_eq!(
		tombstoned[4].as_deref(),
		Some("1"),
		"tombstoned, not removed"
	);
	let listed = named(&core, "kept").unwrap();
	assert_eq!(
		(listed.color, listed.count),
		(None, 1),
		"now only in the notes"
	);
	assert!(
		data(&core)
			.transactions
			.values()
			.any(|t| t.notes.as_deref() == Some("#kept"))
	);

	set_color(&core, "kept", Some("#445566"));
	let revived: Vec<_> = rows(&scratch, &core, "tags")
		.into_iter()
		.filter(|row| row[1].as_deref() == Some("kept"))
		.collect();
	assert_eq!(revived.len(), 1, "the same row comes back");
	assert_eq!(revived[0][0], tombstoned[0]);
	assert_eq!(revived[0][2].as_deref(), Some("#445566"));
	assert_eq!(revived[0][4].as_deref(), Some("0"));

	core.undo().unwrap();
	let again = rows(&scratch, &core, "tags")
		.into_iter()
		.find(|row| row[1].as_deref() == Some("kept"))
		.unwrap();
	assert_eq!(again, tombstoned);
}

#[test]
fn tag_commands_refuse_what_actual_refuses() {
	let (_scratch, core): Open = imported("small");
	let invalid = |command: Command| matches!(core.perform(command), Err(FfiError::Invalid { .. }));
	assert!(invalid(Command::CreateTag {
		tag: "two words".to_owned()
	}));
	assert!(invalid(Command::CreateTag {
		tag: "#x".to_owned()
	}));
	assert!(invalid(Command::CreateTag {
		tag: " ".to_owned()
	}));
	assert!(invalid(Command::SetTagColor {
		tag: "ok".to_owned(),
		color: Some("blue".to_owned())
	}));
	assert!(invalid(Command::SetTagColor {
		tag: "ok".to_owned(),
		color: Some("#12345".to_owned())
	}));
	assert!(invalid(Command::SetTagColor {
		tag: "a b".to_owned(),
		color: None
	}));
	assert!(matches!(
		core.perform(Command::DeleteTags {
			tags: vec!["never-existed".to_owned()]
		}),
		Err(FfiError::NotFound { .. })
	));
	assert_eq!(
		undo_name(&core),
		None,
		"a refused command leaves nothing to undo"
	);
}

#[test]
fn renaming_discovering_and_deleting_tags_are_one_undo_step_each() {
	let (_scratch, core): Open = imported("small");
	let account = account(&core);
	for notes in ["#trip flights", "hotel #trip #work"] {
		core.perform(Command::AddTransaction {
			transaction: draft(&account, notes),
		})
		.unwrap();
	}
	let start = data(&core);

	core.perform(Command::DiscoverTags).unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Find Tags in Notes"));
	let found = data(&core);
	let steps = core.perform(Command::DiscoverTags).unwrap();
	assert!(steps.entities.is_empty(), "nothing is left to discover");
	core.perform(Command::SetTagDescription {
		tag: "trip".to_owned(),
		description: "Summer".to_owned(),
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Edit Tag Description"));
	core.undo().unwrap();

	core.perform(Command::RenameTag {
		tag: "trip".to_owned(),
		name: "travel".to_owned(),
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Rename Tag"));
	assert_eq!(named(&core, "travel").unwrap().count, 2);
	assert!(named(&core, "trip").is_none());

	core.perform(Command::DeleteTags {
		tags: vec!["travel".to_owned(), "work".to_owned()],
	})
	.unwrap();
	assert_eq!(undo_name(&core).as_deref(), Some("Delete Tags"));
	assert_eq!(named(&core, "travel").unwrap().count, 2, "in the notes");

	core.undo().unwrap();
	core.undo().unwrap();
	assert_eq!(data(&core).tags, found.tags);
	assert_eq!(data(&core).transactions, start.transactions);
}

#[test]
fn a_color_is_checked_before_there_is_a_tag() {
	assert!(crate::check_tag_color("#1A2b3C".to_owned()).is_ok());
	for odd in ["", "#12", "teal", "#+12345"] {
		assert!(matches!(
			crate::check_tag_color(odd.to_owned()),
			Err(FfiError::Invalid { .. })
		));
	}
}

#[test]
fn the_tag_list_says_how_many_there_are_before_the_search() {
	let (_scratch, core): Open = imported("small");
	core.perform(Command::AddTag {
		tag: "zebra10".to_owned(),
		color: Some("#112233".to_owned()),
		description: Some(String::new()),
	})
	.unwrap();
	core.perform(Command::AddTag {
		tag: "Zebra9".to_owned(),
		color: None,
		description: Some("Stripes".to_owned()),
	})
	.unwrap();
	let session = Session {
		core: Arc::new(core),
	};
	let list = session.tag_list("zebra".to_owned(), false).unwrap();
	let shown: Vec<_> = list
		.tags
		.iter()
		.map(|tag| (tag.name.as_str(), tag.description.as_deref()))
		.collect();
	assert_eq!(shown, [("Zebra9", Some("Stripes")), ("zebra10", None)]);
	let all = session.tag_list(String::new(), false).unwrap();
	assert_eq!(list.unfiltered, all.tags.len() as u64);
	let ids: Vec<_> = session
		.tags()
		.unwrap()
		.into_iter()
		.filter(|tag| tag.name.to_lowercase().starts_with("zebra"))
		.map(|tag| tag.id.unwrap())
		.collect();
	assert!(list.tags.iter().all(|tag| ids.contains(&tag.id)));
}

#[test]
fn suggestions_come_from_the_open_budget_and_accepting_one_edits_the_text() {
	let (_scratch, core): Open = imported("small");
	let account = account(&core);
	for notes in ["#groceries #gifts", "#groceries"] {
		core.perform(Command::AddTransaction {
			transaction: draft(&account, notes),
		})
		.unwrap();
	}
	core.perform(Command::SetTagsHidden {
		tags: vec!["gifts".to_owned()],
		hidden: true,
	})
	.unwrap();
	let session = Session {
		core: Arc::new(core),
	};

	let found = session
		.suggest_tags("buy #g".to_owned(), 6)
		.unwrap()
		.unwrap();
	assert_eq!((found.range_start, found.range_end), (4, 6));
	assert_eq!(
		found
			.matches
			.iter()
			.map(|tag| tag.name.as_str())
			.collect::<Vec<_>>(),
		["groceries"],
		"gifts is hidden"
	);
	assert_eq!(found.matches[0].count, 2);
	assert_eq!(found.create.as_deref(), Some("g"));
	assert_eq!(session.suggest_tags("buy g".to_owned(), 5).unwrap(), None);
	let everything = session.suggest_tags("#".to_owned(), 1).unwrap().unwrap();
	assert!(everything.matches.iter().all(|tag| !tag.hidden));
	assert!(everything.matches.iter().any(|tag| tag.name == "groceries"));

	let edit = apply_tag_completion("buy #g".to_owned(), 4, 6, "groceries".to_owned());
	assert_eq!(edit.text, "buy #groceries ");
	assert_eq!(edit.cursor, 15);
	let edit = apply_tag_completion("buy #g now".to_owned(), 4, 6, "groceries".to_owned());
	assert_eq!(
		(edit.text.as_str(), edit.cursor),
		("buy #groceries now", 14)
	);
}

#[test]
fn notes_are_split_into_text_and_tags() {
	let text = |content: &str| NoteSegment::Text {
		content: content.to_owned(),
	};
	let tag = |name: &str| NoteSegment::Tag {
		name: name.to_owned(),
	};
	assert_eq!(
		parse_notes("milk #food ##not-a-tag".to_owned()),
		[text("milk "), tag("food"), text(" #not-a-tag")]
	);
	assert_eq!(parse_notes(String::new()), []);
}

mod against_actual {
	use std::path::Path;

	use serde_json::{Value, json};
	use veritas_session::CancelToken;

	use super::named;
	use crate::Command;
	use crate::session::Core;
	use crate::session::tests::{
		actual_apply, actual_reads, imported_from, table, this_month, two_account_base,
	};

	const COLUMNS: [&str; 5] = ["tag", "color", "description", "hidden", "tombstone"];

	/// A dump's `tags` rows without their ids, by name.
	fn tags_without_ids(dump: &Value) -> Vec<Value> {
		let mut rows: Vec<Value> = table(dump, "tags")
			.iter()
			.map(|row| {
				let mut kept = serde_json::Map::new();
				for column in COLUMNS {
					kept.insert(column.to_owned(), row[column].clone());
				}
				Value::Object(kept)
			})
			.collect();
		rows.sort_by_key(|row| row["tag"].as_str().unwrap_or_default().to_owned());
		rows
	}

	fn export(core: &Core<crate::session::NativeStore>, to: &Path) {
		core.export_actual_zip(
			&to.display().to_string(),
			crate::ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
	}

	fn tag_color(tag: &str, color: Option<&str>) -> Command {
		Command::SetTagColor {
			tag: tag.to_owned(),
			color: color.map(ToOwned::to_owned),
		}
	}

	fn hidden(tag: &str, hidden: bool) -> Command {
		Command::SetTagsHidden {
			tags: vec![tag.to_owned()],
			hidden,
		}
	}

	fn create(tag: &str) -> Command {
		Command::CreateTag {
			tag: tag.to_owned(),
		}
	}

	fn delete(tag: &str) -> Command {
		Command::DeleteTags {
			tags: vec![tag.to_owned()],
		}
	}

	#[test]
	fn tags_made_in_veritas_are_the_rows_actual_makes_for_the_same_operations() {
		let (_, today) = this_month();
		let (scratch, base, ..) = two_account_base("tags-oracle");
		let core = imported_from(&scratch, &base, "veritas");
		for command in [
			create("alpha"),
			tag_color("bravo", Some("#FF0000")),
			tag_color("charlie", Some("  #00ff00 ")),
			tag_color("bravo", Some("#0000FF")),
			hidden("alpha", true),
			tag_color("delta", Some("#111111")),
			delete("delta"),
			tag_color("delta", Some("#123456")),
			tag_color("charlie", None),
			create("bravo"),
			create("echo"),
			hidden("echo", true),
			delete("echo"),
			hidden("foxtrot", true),
			hidden("golf", true),
			hidden("golf", false),
			create("hotel"),
			tag_color("hotel", Some("#abcdef")),
		] {
			core.perform(command).unwrap();
		}
		let veritas = scratch.0.join("veritas.zip");
		export(&core, &veritas);

		let actual = scratch.0.join("actual.zip");
		let ops = json!([
			{"op": "createTag", "id": "t-alpha", "tag": "alpha"},
			{"op": "createTag", "id": "t-bravo", "tag": "bravo", "color": "#FF0000"},
			{"op": "createTag", "id": "t-charlie", "tag": "charlie", "color": "#00ff00"},
			{"op": "updateTag", "id": "t-bravo", "fields": {"color": "#0000FF"}},
			{"op": "updateTag", "id": "t-alpha", "fields": {"hidden": true}},
			{"op": "createTag", "id": "t-delta", "tag": "delta", "color": "#111111"},
			{"op": "deleteTag", "id": "t-delta"},
			{"op": "recreateTag", "tag": "delta", "color": "#123456"},
			{"op": "updateTag", "id": "t-charlie", "fields": {"color": null}},
			{"op": "recreateTag", "tag": "bravo"},
			{"op": "createTag", "id": "t-echo", "tag": "echo"},
			{"op": "updateTag", "id": "t-echo", "fields": {"hidden": true}},
			{"op": "deleteTag", "id": "t-echo"},
			{"op": "createTag", "id": "t-foxtrot", "tag": "foxtrot"},
			{"op": "updateTag", "id": "t-foxtrot", "fields": {"hidden": true}},
			{"op": "createTag", "id": "t-golf", "tag": "golf"},
			{"op": "updateTag", "id": "t-golf", "fields": {"hidden": true}},
			{"op": "updateTag", "id": "t-golf", "fields": {"hidden": false}},
			{"op": "createTag", "id": "t-hotel", "tag": "hotel"},
			{"op": "updateTag", "id": "t-hotel", "fields": {"color": "#abcdef"}},
		]);
		if !actual_apply(&base, ops, &actual, &today) {
			return;
		}

		let ours = actual_reads(&veritas, &today).expect("Actual opens the export");
		let theirs = actual_reads(&actual, &today).unwrap();
		let (ours_tags, theirs_tags) = (tags_without_ids(&ours), tags_without_ids(&theirs));
		assert_eq!(ours_tags.len(), 8);
		assert_eq!(
			ours_tags, theirs_tags,
			"the tags table differs from Actual's"
		);
	}

	#[test]
	fn a_tag_color_set_in_actual_is_read_and_kept_byte_for_byte_by_veritas() {
		let (_, today) = this_month();
		let (scratch, base, ..) = two_account_base("tags-actual-colors");
		let colored = scratch.0.join("colored.zip");
		let ops = json!([
			{"op": "createTag", "id": "t-red", "tag": "red", "color": "#E53935", "description": "Reds"},
			{"op": "createTag", "id": "t-plain", "tag": "plain"},
			{"op": "createTag", "id": "t-quiet", "tag": "quiet", "color": "#00897b"},
			{"op": "updateTag", "id": "t-quiet", "fields": {"hidden": true}},
			{"op": "createTag", "id": "t-gone", "tag": "gone", "color": "#795548"},
			{"op": "deleteTag", "id": "t-gone"},
			{"op": "updateTag", "id": "t-plain", "fields": {"color": "#3949AB"}},
		]);
		if !actual_apply(&base, ops, &colored, &today) {
			return;
		}

		let core = imported_from(&scratch, &colored, "adopted");
		let color_of = |name: &str| named(&core, name).and_then(|tag| tag.color);
		assert_eq!(color_of("red").as_deref(), Some("#E53935"));
		assert_eq!(color_of("plain").as_deref(), Some("#3949AB"));
		assert_eq!(color_of("quiet").as_deref(), Some("#00897b"));
		assert!(named(&core, "quiet").unwrap().hidden);
		assert!(named(&core, "gone").is_none(), "a deleted tag isn't listed");

		let reexported = scratch.0.join("reexported.zip");
		export(&core, &reexported);
		let theirs = actual_reads(&colored, &today).unwrap();
		let ours = actual_reads(&reexported, &today).expect("Actual opens the re-export");
		assert_eq!(
			table(&ours, "tags"),
			table(&theirs, "tags"),
			"the tags table, ids included, is as Actual left it"
		);
		assert_eq!(table(&ours, "tags").len(), 4);
	}

	#[test]
	fn renaming_discovering_and_adding_write_what_actuals_tag_page_writes() {
		let (_, today) = this_month();
		let (scratch, empty, checking, ..) = two_account_base("tag-page-oracle");
		let core = imported_from(&scratch, &empty, "noted");
		for notes in [
			"#trip flights",
			"hotel #trip#work ##trip",
			"#tripod é#trip\u{a0}bus",
			"#Trip #gone",
			"#trip #trip\n#a.b",
		] {
			core.perform(Command::AddTransaction {
				transaction: super::draft(&checking, notes),
			})
			.unwrap();
		}
		let base = scratch.0.join("noted.zip");
		export(&core, &base);

		let core = imported_from(&scratch, &base, "veritas");
		for command in [
			create("gone"),
			delete("gone"),
			Command::AddTag {
				tag: "trip".to_owned(),
				color: Some("#112233".to_owned()),
				description: Some("Away".to_owned()),
			},
			Command::DiscoverTags,
			Command::RenameTag {
				tag: "trip".to_owned(),
				name: "travel$&".to_owned(),
			},
			Command::RenameTag {
				tag: "a.b".to_owned(),
				name: "ab".to_owned(),
			},
		] {
			core.perform(command).unwrap();
		}
		let veritas = scratch.0.join("veritas.zip");
		export(&core, &veritas);

		let actual = scratch.0.join("actual.zip");
		let ops = json!([
			{"op": "createTag", "id": "t-gone", "tag": "gone"},
			{"op": "deleteTag", "id": "t-gone"},
			{"op": "createTag", "id": "t-trip", "tag": "trip", "color": "#112233", "description": "Away"},
			{"op": "discoverTags"},
			{"op": "renameTag", "tag": "trip", "name": "travel$&"},
			{"op": "renameTag", "tag": "a.b", "name": "ab"},
		]);
		if !actual_apply(&base, ops, &actual, &today) {
			return;
		}
		let ours = actual_reads(&veritas, &today).expect("Actual opens the export");
		let theirs = actual_reads(&actual, &today).unwrap();
		assert_eq!(tags_without_ids(&ours), tags_without_ids(&theirs));
		let notes = |dump: &Value| -> Vec<(Value, Value)> {
			table(dump, "transactions")
				.iter()
				.map(|row| (row["id"].clone(), row["notes"].clone()))
				.collect()
		};
		assert!(
			notes(&ours)
				.iter()
				.any(|(_, text)| text == "hotel #travel$&#work ##trip")
		);
		assert_eq!(notes(&ours), notes(&theirs));
	}

	#[test]
	fn whether_actual_shows_hidden_tags_comes_through_a_round_trip() {
		let (_, today) = this_month();
		let (scratch, base, ..) = two_account_base("tags-show-hidden");
		let shown = scratch.0.join("shown.zip");
		let ops = json!([{"op": "setPreference", "id": "show-hidden-tags", "value": "true"}]);
		if !actual_apply(&base, ops, &shown, &today) {
			return;
		}
		let core = imported_from(&scratch, &shown, "adopted");
		core.perform(create("new")).unwrap();
		let back = scratch.0.join("back.zip");
		export(&core, &back);
		let dump = actual_reads(&back, &today).unwrap();
		assert!(
			table(&dump, "preferences")
				.iter()
				.any(|row| row["id"] == "show-hidden-tags" && row["value"] == "true")
		);
	}
}
