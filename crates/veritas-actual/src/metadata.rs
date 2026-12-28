//! `lastScheduleRun` and `budgetName` in a budget's metadata.json, read and
//! written the way Actual's `savePrefs` does: the rest of the file is kept as
//! it is, a new key goes last, and clearing a key leaves it out, as
//! `JSON.stringify` drops `undefined` (`lc/server/prefs.ts:64-78`).

use std::io::Write;
use std::path::Path;

use veritas_domain::{CivilDate, CoreError, file_error};

use crate::canonical::json::{self, Str, Value};

const LAST_SCHEDULE_RUN: &str = "lastScheduleRun";
const BUDGET_NAME: &str = "budgetName";

fn read(path: &Path) -> Result<Vec<(Str, Value)>, CoreError> {
	let bytes = std::fs::read(path).map_err(|error| file_error("read", path, &error))?;
	if bytes.len() as u64 > crate::archive::MAX_METADATA_SIZE {
		return Err(CoreError::Invalid(
			"This budget's Actual settings are damaged, so we can't export it to Actual. Budget › Check Budget for Problems… may find the cause.".to_owned(),
		));
	}
	match json::parse(&String::from_utf8_lossy(&bytes)) {
		Ok(Value::Object(entries)) => Ok(entries),
		_ => Err(CoreError::NotAnActualBudget(
			"the budget inside this zip is damaged. Export it from Actual again".to_owned(),
		)),
	}
}

/// The day Actual's schedule service last ran here, `YYYY-MM-DD`, as stored.
pub fn last_schedule_run(path: &Path) -> Result<Option<String>, CoreError> {
	Ok(read(path)?
		.into_iter()
		.find(|(key, _)| key.eq_ascii(LAST_SCHEDULE_RUN))
		.and_then(|(_, value)| match value {
			Value::String(day) => day.to_utf8(),
			_ => None,
		}))
}

/// Sets `lastScheduleRun` to `day`, or removes it with `None`. The file is
/// replaced atomically, so a crash leaves the old one or the new one.
pub fn set_last_schedule_run(path: &Path, day: Option<CivilDate>) -> Result<(), CoreError> {
	set_text(
		path,
		LAST_SCHEDULE_RUN,
		day.map(|day| day.to_string()).as_deref(),
	)
}

/// Sets `budgetName`, the name Actual's budget list shows, the same way.
pub fn set_budget_name(path: &Path, name: &str) -> Result<(), CoreError> {
	set_text(path, BUDGET_NAME, Some(name))
}

fn set_text(path: &Path, name: &str, text: Option<&str>) -> Result<(), CoreError> {
	let mut entries = read(path)?;
	let at = entries.iter().position(|(key, _)| key.eq_ascii(name));
	match (at, text) {
		(Some(at), Some(text)) => entries[at].1 = Value::String(Str::from(text)),
		(None, Some(text)) => entries.push((Str::from(name), Value::String(Str::from(text)))),
		(Some(at), None) => {
			entries.remove(at);
		}
		(None, None) => return Ok(()),
	}
	let mut out = Vec::new();
	json::stringify(&mut out, &Value::Object(entries))
		.map_err(|error| CoreError::Internal(error.to_string()))?;
	let partial = crate::export::partial_path(path)?;
	let written = std::fs::File::create_new(&partial)
		.and_then(|mut file| file.write_all(&out).and_then(|()| file.sync_all()))
		.map_err(|error| file_error("save", &partial, &error))
		.and_then(|()| {
			std::fs::rename(&partial, path).map_err(|error| file_error("save", path, &error))
		});
	if written.is_err() {
		let _ = std::fs::remove_file(&partial);
	}
	written?;
	sync_parent(path);
	Ok(())
}

/// Makes the rename durable. Some filesystems refuse to fsync a directory,
/// and by then the rename has already happened, so a refusal isn't a failure.
fn sync_parent(path: &Path) {
	if let Some(handle) = path.parent().and_then(|dir| std::fs::File::open(dir).ok()) {
		let _ = handle.sync_all();
	}
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used)]

	use super::*;

	fn day(text: &str) -> CivilDate {
		let parts: Vec<u32> = text.split('-').map(|part| part.parse().unwrap()).collect();
		CivilDate::new(parts[0] as i32, parts[1], parts[2]).unwrap()
	}

	#[test]
	fn the_run_day_is_set_in_place_appended_and_cleared_like_save_prefs() {
		let dir = std::env::temp_dir().join(format!("veritas-metadata-{}", std::process::id()));
		std::fs::create_dir_all(&dir).unwrap();
		let path = dir.join("metadata.json");
		std::fs::write(
			&path,
			r#"{"id":"b","budgetName":"Home","resetClock":false}"#,
		)
		.unwrap();

		assert_eq!(last_schedule_run(&path).unwrap(), None);
		set_last_schedule_run(&path, Some(day("2026-11-13"))).unwrap();
		assert_eq!(
			std::fs::read_to_string(&path).unwrap(),
			r#"{"id":"b","budgetName":"Home","resetClock":false,"lastScheduleRun":"2026-11-13"}"#
		);
		std::fs::write(
			&path,
			r#"{"id":"b","lastScheduleRun":"2026-11-01","budgetName":"Home"}"#,
		)
		.unwrap();
		set_last_schedule_run(&path, Some(day("2026-11-13"))).unwrap();
		assert_eq!(
			std::fs::read_to_string(&path).unwrap(),
			r#"{"id":"b","lastScheduleRun":"2026-11-13","budgetName":"Home"}"#
		);
		assert_eq!(
			last_schedule_run(&path).unwrap().as_deref(),
			Some("2026-11-13")
		);
		set_last_schedule_run(&path, None).unwrap();
		assert_eq!(
			std::fs::read_to_string(&path).unwrap(),
			r#"{"id":"b","budgetName":"Home"}"#
		);
		assert_eq!(
			std::fs::read_dir(&dir).unwrap().count(),
			1,
			"no temp file is left beside metadata.json"
		);
		std::fs::remove_dir_all(&dir).unwrap();
	}
}
