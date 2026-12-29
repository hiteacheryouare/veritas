use std::io::{self, ErrorKind};
use std::path::Path;

use crate::CoreError;

/// Files only Veritas names. To the person each one is the budget itself.
const INTERNAL: [&str; 6] = [
	"db.sqlite",
	"metadata.json",
	"origin.sqlite",
	"veritas.lock",
	"backup-folder-id",
	"backup.veritas",
];

/// A file operation that failed, as the person sees it. `action` follows
/// "couldn't", as in "save" or "save files in".
pub fn file_error(action: &str, path: &Path, error: &io::Error) -> CoreError {
	failed(action, &shown_name(path), error)
}

/// [`file_error`] for a folder or temp file whose own name means nothing to
/// the person.
pub fn budget_file_error(action: &str, error: &io::Error) -> CoreError {
	failed(action, "this budget", error)
}

fn failed(action: &str, name: &str, error: &io::Error) -> CoreError {
	CoreError::Io(format!(
		"we couldn't {action} {name}, because {}",
		file_reason(error)
	))
}

/// The name of the file a path will end up as: a temp file is named
/// `.<name>.<numbers>.partial`, and one can stand beside another.
pub fn shown_name(path: &Path) -> String {
	let Some(name) = path.file_name() else {
		return path.display().to_string();
	};
	let name = name.to_string_lossy();
	let mut shown = name.as_ref();
	while let Some(inner) = shown
		.strip_prefix('.')
		.and_then(|rest| rest.strip_suffix(".partial"))
		.and_then(|rest| rest.rsplit_once('.'))
		.filter(|(_, tail)| tail.chars().all(|c| c.is_ascii_digit() || c == '-'))
		.map(|(inner, _)| inner)
	{
		shown = inner;
	}
	if INTERNAL.contains(&shown) {
		"this budget".to_owned()
	} else {
		shown.to_owned()
	}
}

/// Why a file operation failed, as the end of a sentence.
pub fn file_reason(error: &io::Error) -> String {
	match error.kind() {
		ErrorKind::StorageFull => "the drive is full".to_owned(),
		ErrorKind::PermissionDenied => "we don't have permission to use it".to_owned(),
		ErrorKind::NotFound => "it isn't there anymore".to_owned(),
		ErrorKind::ReadOnlyFilesystem => "the drive is read-only".to_owned(),
		_ => {
			let text = error.to_string();
			let text = text.split(" (os error ").next().unwrap_or_default();
			let mut chars = text.chars();
			chars
				.next()
				.map(|first| first.to_lowercase().chain(chars).collect())
				.unwrap_or_default()
		}
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn said(action: &str, path: &str, error: &io::Error) -> String {
		file_error(action, Path::new(path), error).plain()
	}

	#[test]
	fn a_full_drive_names_the_backup_and_not_its_temp_file() {
		let full = io::Error::from_raw_os_error(28);
		assert_eq!(
			said(
				"save",
				"/Volumes/Backup/Household/.2026-12-14-Household.veritas.812-0.partial",
				&full
			),
			"we couldn't save 2026-12-14-Household.veritas, because the drive is full"
		);
		assert_eq!(
			said(
				"save",
				"/tmp/..Household.zip.812-0.partial.812-17-3.partial",
				&full
			),
			"we couldn't save Household.zip, because the drive is full"
		);
	}

	#[test]
	fn a_name_that_only_looks_like_a_temp_file_is_kept() {
		assert_eq!(shown_name(Path::new("/a/.notes.partial")), ".notes.partial");
		assert_eq!(
			shown_name(Path::new("/a/.Trip.2026 plan.partial")),
			".Trip.2026 plan.partial"
		);
	}

	#[test]
	fn a_file_the_person_never_named_is_the_budget() {
		let denied = io::Error::from(ErrorKind::PermissionDenied);
		assert_eq!(
			said("read", "/Users/a/Library/x/db.sqlite", &denied),
			"we couldn't read this budget, because we don't have permission to use it"
		);
	}

	#[test]
	fn any_other_reason_is_the_systems_without_its_number() {
		let busy = io::Error::from_raw_os_error(5);
		let reason = file_reason(&busy);
		assert!(!reason.contains("os error"), "{reason}");
		assert!(reason.starts_with(char::is_lowercase), "{reason}");
	}
}
