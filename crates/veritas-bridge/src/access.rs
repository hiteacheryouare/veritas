//! `access.log` in the bridge folder: one line per tool call, with the time,
//! the tool and how many rows it returned. Never any data.

use std::fs::OpenOptions;
use std::io::Write;
use std::path::Path;

use crate::view::{ACCESS_LOG, ViewError};

/// Past this size the log starts over, keeping the previous file as
/// `access.log.1`.
const MAX_LOG_BYTES: u64 = 256 * 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
	/// A UTC time like `2026-12-05T14:02:11Z`.
	pub at: String,
	pub tool: String,
	pub rows: u32,
}

/// Now as a UTC time like `2026-12-05T14:02:11Z`.
pub fn now() -> String {
	let seconds = std::time::SystemTime::now()
		.duration_since(std::time::UNIX_EPOCH)
		.map_or(0, |since| since.as_secs());
	utc(seconds)
}

fn utc(seconds: u64) -> String {
	let days = i64::try_from(seconds / 86_400).unwrap_or(0);
	let rest = seconds % 86_400;
	// Howard Hinnant's days-from-civil, inverted.
	let z = days + 719_468;
	let era = z.div_euclid(146_097);
	let doe = z.rem_euclid(146_097);
	let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
	let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
	let mp = (5 * doy + 2) / 153;
	let day = doy - (153 * mp + 2) / 5 + 1;
	let month = if mp < 10 { mp + 3 } else { mp - 9 };
	let year = yoe + era * 400 + i64::from(month <= 2);
	format!(
		"{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
		rest / 3_600,
		rest % 3_600 / 60,
		rest % 60
	)
}

fn is_tool(text: &str) -> bool {
	(1..=64).contains(&text.len())
		&& text
			.bytes()
			.all(|byte| byte.is_ascii_lowercase() || byte == b'_')
}

pub fn append(folder: &Path, entry: &Entry) -> Result<(), ViewError> {
	if !is_tool(&entry.tool) {
		return Err(ViewError("That isn't a tool name.".to_owned()));
	}
	let path = folder.join(ACCESS_LOG);
	if std::fs::metadata(&path).is_ok_and(|meta| meta.len() > MAX_LOG_BYTES) {
		std::fs::rename(&path, folder.join(format!("{ACCESS_LOG}.1")))?;
	}
	let mut file = OpenOptions::new().create(true).append(true).open(path)?;
	writeln!(file, "{}\t{}\t{}", entry.at, entry.tool, entry.rows)?;
	Ok(())
}

fn parse(line: &str) -> Option<Entry> {
	let mut parts = line.split('\t');
	let at = parts.next()?;
	let tool = parts.next()?;
	let rows = parts.next()?.parse().ok()?;
	if parts.next().is_some() || at.len() != 20 || !is_tool(tool) {
		return None;
	}
	Some(Entry {
		at: at.to_owned(),
		tool: tool.to_owned(),
		rows,
	})
}

/// The newest `limit` entries, newest first. Lines that aren't the log's
/// own shape are skipped.
pub fn read(folder: &Path, limit: usize) -> Result<Vec<Entry>, ViewError> {
	let text = match std::fs::read_to_string(folder.join(ACCESS_LOG)) {
		Ok(text) => text,
		Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
		Err(error) => return Err(error.into()),
	};
	Ok(text.lines().rev().filter_map(parse).take(limit).collect())
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn utc_times_read_like_the_log_expects() {
		assert_eq!(utc(0), "1970-01-01T00:00:00Z");
		assert_eq!(utc(951_782_400), "2000-02-29T00:00:00Z");
		assert_eq!(utc(1_796_479_331), "2026-12-05T14:02:11Z");
		assert_eq!(now().len(), 20);
	}

	#[test]
	fn the_log_keeps_names_and_counts_and_nothing_else() {
		let folder = std::env::temp_dir().join(format!("veritas-access-{}", std::process::id()));
		let _ = std::fs::remove_dir_all(&folder);
		std::fs::create_dir_all(&folder).unwrap();
		for (n, tool) in ["accounts", "transactions"].into_iter().enumerate() {
			append(
				&folder,
				&Entry {
					at: format!("2026-12-05T14:0{n}:00Z"),
					tool: tool.to_owned(),
					rows: u32::try_from(n * 10).unwrap(),
				},
			)
			.unwrap();
		}
		assert!(
			append(
				&folder,
				&Entry {
					at: "2026-12-05T14:09:00Z".to_owned(),
					tool: "rm -rf\n".to_owned(),
					rows: 0,
				},
			)
			.is_err()
		);
		std::fs::OpenOptions::new()
			.append(true)
			.open(folder.join(ACCESS_LOG))
			.unwrap()
			.write_all(b"garbage line\n")
			.unwrap();
		let entries = read(&folder, 10).unwrap();
		assert_eq!(entries.len(), 2);
		assert_eq!(entries[0].tool, "transactions");
		assert_eq!(entries[0].rows, 10);
		let _ = std::fs::remove_dir_all(&folder);
	}
}
