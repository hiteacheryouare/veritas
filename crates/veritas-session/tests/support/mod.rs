#![allow(
	dead_code,
	clippy::unwrap_used,
	reason = "each test crate uses a part of these helpers, and they fail by panicking"
)]

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, SystemTime};

/// A fresh directory under Cargo's per-target temp folder, removed on drop.
pub struct TempDir(PathBuf);

impl TempDir {
	pub fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"session-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = fs::remove_dir_all(&path);
		fs::create_dir_all(&path).unwrap();
		TempDir(path)
	}

	pub fn path(&self) -> &Path {
		&self.0
	}

	pub fn entries(&self) -> Vec<String> {
		entries(&self.0)
	}
}

impl Drop for TempDir {
	fn drop(&mut self) {
		let _ = fs::remove_dir_all(&self.0);
	}
}

pub fn entries(dir: &Path) -> Vec<String> {
	let mut names: Vec<String> = fs::read_dir(dir)
		.unwrap()
		.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
		.collect();
	names.sort();
	names
}

/// Backdates a file, so it reads as left behind `by` ago.
pub fn age_file(path: &Path, by: Duration) {
	fs::File::options()
		.write(true)
		.open(path)
		.unwrap()
		.set_modified(SystemTime::now() - by)
		.unwrap();
}

/// Names each volume by its device number, standing in for the UUID the
/// shell reads, in tests that never change drives and back up only to APFS.
pub struct ByDevice;

impl veritas_session::VolumeIds for ByDevice {
	fn volume_id(&self, root: &Path) -> Option<String> {
		use std::os::unix::fs::MetadataExt;
		Some(format!("device {}", fs::metadata(root).ok()?.dev()))
	}

	fn supports_persistent_ids(&self, _root: &Path) -> Option<bool> {
		Some(true)
	}
}

/// The volume's own UUID, as `diskutil` reports it for the mount point
/// `root` is under, so two disk images at one mount point differ, and
/// whether it supports persistent IDs, read from Foundation as the shell
/// reads it.
pub struct ByUuid;

impl veritas_session::VolumeIds for ByUuid {
	fn volume_id(&self, root: &Path) -> Option<String> {
		use std::os::unix::fs::MetadataExt;
		let root = fs::canonicalize(root).ok()?;
		let device = fs::metadata(&root).ok()?.dev();
		let mount = root
			.ancestors()
			.take_while(|path| fs::metadata(path).is_ok_and(|m| m.dev() == device))
			.last()?;
		let info = std::process::Command::new("diskutil")
			.args(["info", "-plist"])
			.arg(mount)
			.output()
			.ok()?;
		let plist = String::from_utf8(info.stdout).ok()?;
		let after = plist.split_once("<key>VolumeUUID</key>")?.1;
		let uuid = after.split_once("<string>")?.1.split_once("</string>")?.0;
		Some(uuid.to_owned())
	}

	fn supports_persistent_ids(&self, root: &Path) -> Option<bool> {
		const READ: &str = "ObjC.import('Foundation'); function run(argv) { const value = Ref(); $.NSURL.fileURLWithPath(argv[0]).getResourceValueForKeyError(value, $.NSURLVolumeSupportsPersistentIDsKey, null); return ObjC.unwrap(value[0]); }";
		let output = std::process::Command::new("osascript")
			.args(["-l", "JavaScript", "-e", READ])
			.arg(root)
			.output()
			.ok()?;
		match String::from_utf8_lossy(&output.stdout).trim() {
			"true" => Some(true),
			"false" => Some(false),
			_ => None,
		}
	}
}
