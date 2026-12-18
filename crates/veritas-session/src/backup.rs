use std::fs::{self, File};
use std::io::{ErrorKind, Write};
use std::path::{Path, PathBuf};

use chrono::{DateTime, Datelike, NaiveDate, Utc};
use veritas_actual::DocumentExport;
use veritas_domain::{CoreError, ReadOnlyReason};
use veritas_store::WorkingCopy;

use crate::fsio::{io_error, is_stale, reserve_partial, sweep_stale_partials, sync_dir};
use crate::retention::{Tier, newest_of_each_period};

/// Which backups a budget's folder keeps (D85 decisions, 2026-12-14): the
/// newest of each of the last 7 days, 4 weeks and 12 months that have one,
/// the same rule snapshots follow.
const BACKUP_TIERS: [(Tier, usize); 3] = [(Tier::Day, 7), (Tier::Week, 4), (Tier::Month, 12)];

/// Names the budget's id, so a second budget with the same name gets a folder
/// of its own. Hidden, and never matched by the pruning pattern.
const ID_MARKER: &str = ".veritas-budget-id";

/// The two files a run writes.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum BackupKind {
	/// The Actual zip.
	Actual,
	/// A copy of the `.veritas` file.
	Document,
}

impl BackupKind {
	pub const ALL: [BackupKind; 2] = [BackupKind::Actual, BackupKind::Document];

	fn extension(self) -> &'static str {
		match self {
			BackupKind::Actual => "zip",
			BackupKind::Document => "veritas",
		}
	}
}

/// The budget's name as it goes into folder and file names: characters a
/// file name can't hold become dashes, as Actual's export name does
/// (desktop-client/src/components/settings/Export.tsx:41).
pub fn clean_name(budget_name: Option<&str>) -> String {
	let cleaned: String = budget_name
		.unwrap_or_default()
		.chars()
		.map(|c| {
			if matches!(c, '/' | '\\' | ':') || c.is_control() {
				'-'
			} else {
				c
			}
		})
		.collect();
	let cleaned = cleaned.trim().trim_start_matches('.');
	if cleaned.is_empty() {
		"Budget".to_owned()
	} else {
		cleaned.to_owned()
	}
}

/// `YYYY-MM-DD-<name>.zip` or `.veritas`.
pub fn backup_file_name(name: &str, day: NaiveDate, kind: BackupKind) -> String {
	format!("{}-{name}.{}", day.format("%Y-%m-%d"), kind.extension())
}

/// The day and kind of a file Veritas wrote for the budget `name`, and
/// nothing else: a date, a dash, exactly that name and one of the two
/// extensions. Everything else in a backup folder is the user's.
pub fn parse_backup_file_name(file_name: &str, name: &str) -> Option<(NaiveDate, BackupKind)> {
	let date = file_name.get(..10)?;
	let rest = file_name.get(10..)?.strip_prefix('-')?;
	let stem = rest.strip_prefix(name)?;
	let kind = BackupKind::ALL
		.into_iter()
		.find(|kind| stem.strip_prefix('.') == Some(kind.extension()))?;
	let well_formed = date.len() == 10
		&& date.bytes().enumerate().all(|(i, b)| {
			if matches!(i, 4 | 7) {
				b == b'-'
			} else {
				b.is_ascii_digit()
			}
		});
	if !well_formed {
		return None;
	}
	NaiveDate::parse_from_str(date, "%Y-%m-%d")
		.ok()
		.map(|day| (day, kind))
}

fn midnight(day: NaiveDate) -> DateTime<Utc> {
	day.and_time(chrono::NaiveTime::MIN).and_utc()
}

/// The files of one kind that a prune should delete, from `files`, the names
/// in the budget's folder. Names that aren't Veritas's own are never
/// returned.
pub fn expired_backups(files: &[String], name: &str) -> Vec<String> {
	let mut doomed = Vec::new();
	for kind in BackupKind::ALL {
		let mut ours: Vec<(NaiveDate, &String)> = files
			.iter()
			.filter_map(|file| match parse_backup_file_name(file, name) {
				Some((day, found)) if found == kind => Some((day, file)),
				_ => None,
			})
			.collect();
		ours.sort_by(|a, b| b.cmp(a));
		let moments: Vec<DateTime<Utc>> = ours.iter().map(|(day, _)| midnight(*day)).collect();
		let keep = newest_of_each_period(&moments, &BACKUP_TIERS);
		doomed.extend(
			ours.iter()
				.enumerate()
				.filter(|(index, _)| !keep.contains(index))
				.map(|(_, (_, file))| (*file).clone()),
		);
	}
	doomed
}

/// Deletes the backups of `kinds` in `folder` that the tiers no longer keep,
/// returning their names. Only files matching Veritas's own pattern for
/// `name` are ever removed.
pub fn prune_backups(folder: &Path, name: &str, kinds: &[BackupKind]) -> Vec<String> {
	let files: Vec<String> = fs::read_dir(folder)
		.into_iter()
		.flatten()
		.flatten()
		.filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_file()))
		.map(|entry| entry.file_name().to_string_lossy().into_owned())
		.filter(|file| {
			parse_backup_file_name(file, name).is_some_and(|(_, kind)| kinds.contains(&kind))
		})
		.collect();
	let mut removed = Vec::new();
	for file in expired_backups(&files, name) {
		if fs::remove_file(folder.join(&file)).is_ok() {
			removed.push(file);
		}
	}
	removed
}

fn check_folder(folder: &Path) -> Result<(), CoreError> {
	match fs::metadata(folder) {
		Ok(metadata) if metadata.is_dir() => Ok(()),
		Ok(_) => Err(CoreError::Io(format!(
			"the backup location {} isn't a folder. Choose a folder for backups",
			folder.display()
		))),
		Err(error) if error.kind() == ErrorKind::NotFound => Err(CoreError::Io(format!(
			"the backup folder {} isn't available. Check that it's connected, or choose another folder",
			folder.display()
		))),
		Err(error) => Err(io_error("open the backup folder", folder)(error)),
	}
}

fn check_file_name(file_name: &str) -> Result<(), CoreError> {
	if file_name.is_empty() || file_name.starts_with('.') || file_name.contains(['/', '\\']) {
		return Err(CoreError::Invalid(format!(
			"{file_name:?} can't be used as a backup file name"
		)));
	}
	Ok(())
}

/// Writes an exported budget into `folder` so that `file_name` is either the
/// previous complete file or the new complete file, never a partial one. A
/// failure leaves nothing behind and is reported, so editing can carry on.
pub fn write_backup(folder: &Path, file_name: &str, bytes: &[u8]) -> Result<PathBuf, CoreError> {
	write_backup_with(folder, file_name, |partial| {
		let mut file = File::create(partial).map_err(io_error("write", partial))?;
		file.write_all(bytes)
			.and_then(|()| file.sync_all())
			.map_err(io_error("write", partial))
	})
}

/// [`write_backup`] for a file `fill` makes: it gets the path of a fresh,
/// empty file beside the target, writes the whole backup there (by
/// replacing it if it likes), and the file is flushed and renamed into
/// place.
pub fn write_backup_with(
	folder: &Path,
	file_name: &str,
	fill: impl FnOnce(&Path) -> Result<(), CoreError>,
) -> Result<PathBuf, CoreError> {
	write_into(folder, file_name, true, fill)
}

/// `sweeps` false leaves another run's stale temp files where they are, in
/// a folder that may not be the budget's.
fn write_into(
	folder: &Path,
	file_name: &str,
	sweeps: bool,
	fill: impl FnOnce(&Path) -> Result<(), CoreError>,
) -> Result<PathBuf, CoreError> {
	check_file_name(file_name)?;
	check_folder(folder)?;
	let target = folder.join(file_name);
	let (partial, file) = reserve_partial(folder, file_name)?;
	drop(file);
	let written = fill(&partial)
		.and_then(|()| {
			File::open(&partial)
				.and_then(|file| file.sync_all())
				.map_err(io_error("flush", &partial))
		})
		.and_then(|()| {
			fs::rename(&partial, &target).map_err(io_error("save the backup as", &target))
		});
	if let Err(error) = written {
		let _ = fs::remove_file(&partial);
		return Err(error);
	}
	sync_dir(folder);
	if sweeps {
		sweep_stale_partials(folder, Some(file_name));
	}
	Ok(target)
}

/// Who a backup folder belongs to: the budget's id, and the name its files
/// carry now, so a renamed budget's folder and files can follow the rename.
#[derive(Clone)]
struct Marker {
	id: String,
	name: String,
}

impl Marker {
	fn read(folder: &Path) -> Option<Marker> {
		let path = folder.join(ID_MARKER);
		if !fs::symlink_metadata(&path).ok()?.is_file() {
			return None;
		}
		let text = fs::read_to_string(path).ok()?;
		let mut lines = text.lines();
		let id = lines.next()?.trim().to_owned();
		let name = lines.next()?.to_owned();
		(!id.is_empty()).then_some(Marker { id, name })
	}

	fn text(&self) -> String {
		format!("{}\n{}\n", self.id, self.name)
	}

	fn create_new(&self, folder: &Path) -> Result<(), CoreError> {
		let marker = folder.join(ID_MARKER);
		File::options()
			.write(true)
			.create_new(true)
			.open(&marker)
			.and_then(|mut file| {
				file.write_all(self.text().as_bytes())
					.and_then(|()| file.sync_all())
			})
			.map_err(io_error("write", &marker))
	}

	fn replace(&self, folder: &Path) -> Result<(), CoreError> {
		let marker = folder.join(ID_MARKER);
		let (partial, file) = reserve_partial(folder, "veritas-budget-id")?;
		drop(file);
		let written = fs::write(&partial, self.text())
			.and_then(|()| fs::rename(&partial, &marker))
			.map_err(io_error("write", &marker));
		if written.is_err() {
			let _ = fs::remove_file(&partial);
		}
		written
	}
}

/// A folder, not a link to one: Veritas never follows a link out of the
/// backup folder.
fn is_real_folder(path: &Path) -> bool {
	fs::symlink_metadata(path).is_ok_and(|metadata| metadata.is_dir())
}

/// The file in a working copy's folder that holds this Mac's
/// [`FolderRecord`] for the budget.
pub const BACKUP_FOLDER_ID_FILE: &str = "backup-folder-id";

/// The folder a run was sure is the budget's, and where it was. A rename
/// keeps a folder's inode and a copy never has it, but inode numbers repeat
/// across drives: a new APFS volume counts from the same small numbers, and
/// FAT and exFAT make theirs up. So the inode counts only on the device and
/// under the backup folder it was read from. `file` is the backup the run
/// wrote there, which lets a folder carried somewhere else be recognised.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FolderRecord {
	pub device: u64,
	pub inode: u64,
	/// The backup folder, canonical.
	pub root: PathBuf,
	pub file: Option<WrittenFile>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WrittenFile {
	pub name: String,
	pub size: u64,
	pub hash: u64,
}

impl FolderRecord {
	pub fn to_text(&self) -> String {
		let mut text = format!("device {}\ninode {}\n", self.device, self.inode);
		if let Some(file) = &self.file {
			text.push_str(&format!(
				"file {}\nsize {}\nhash {:016x}\n",
				file.name, file.size, file.hash
			));
		}
		text.push_str(&format!("root {}\n", self.root.display()));
		text
	}

	/// `None` for anything [`Self::to_text`] didn't write.
	pub fn parse(text: &str) -> Option<FolderRecord> {
		let (fields, root) = text.split_once("root ")?;
		let mut values = std::collections::BTreeMap::new();
		for line in fields.lines() {
			let (key, value) = line.split_once(' ')?;
			values.insert(key, value);
		}
		let file = match (values.get("file"), values.get("size"), values.get("hash")) {
			(Some(name), Some(size), Some(hash)) => Some(WrittenFile {
				name: (*name).to_owned(),
				size: size.parse().ok()?,
				hash: u64::from_str_radix(hash, 16).ok()?,
			}),
			(None, None, None) => None,
			_ => return None,
		};
		let root = root.strip_suffix('\n').unwrap_or(root);
		(!root.is_empty()).then_some(())?;
		Some(FolderRecord {
			device: values.get("device")?.parse().ok()?,
			inode: values.get("inode")?.parse().ok()?,
			root: PathBuf::from(root),
			file,
		})
	}
}

/// `folder`'s record under `root`, when both are on one device.
pub fn folder_record(root: &Path, folder: &Path) -> Option<FolderRecord> {
	use std::os::unix::fs::MetadataExt;
	let (device, root) = place(root)?;
	let metadata = fs::symlink_metadata(folder).ok()?;
	(metadata.is_dir() && metadata.dev() == device).then(|| FolderRecord {
		device,
		inode: metadata.ino(),
		root,
		file: None,
	})
}

/// The backup folder's device and canonical path.
fn place(root: &Path) -> Option<(u64, PathBuf)> {
	use std::os::unix::fs::MetadataExt;
	let canonical = fs::canonicalize(root).ok()?;
	let device = fs::metadata(&canonical).ok()?.dev();
	Some((device, canonical))
}

fn written_file(path: &Path) -> Option<WrittenFile> {
	Some(WrittenFile {
		name: path.file_name()?.to_str()?.to_owned(),
		size: fs::symlink_metadata(path).ok()?.len(),
		hash: content_hash(path)?,
	})
}

/// FNV-1a: enough to tell a file from another of the same name and size.
fn content_hash(path: &Path) -> Option<u64> {
	use std::io::Read;
	let mut file = File::open(path).ok()?;
	let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
	let mut buffer = vec![0u8; 1 << 16];
	loop {
		let read = file.read(&mut buffer).ok()?;
		if read == 0 {
			return Some(hash);
		}
		for byte in &buffer[..read] {
			hash = (hash ^ u64::from(*byte)).wrapping_mul(0x0100_0000_01b3);
		}
	}
}

/// Whether `folder` holds exactly the file a recorded run wrote.
fn holds(folder: &Path, file: &WrittenFile) -> bool {
	let path = folder.join(&file.name);
	fs::symlink_metadata(&path)
		.is_ok_and(|metadata| metadata.is_file() && metadata.len() == file.size)
		&& content_hash(&path) == Some(file.hash)
}

struct Marked {
	folder: PathBuf,
	marker: Marker,
}

fn marked_folders(root: &Path, budget_id: &str) -> Result<Vec<Marked>, CoreError> {
	let mut found = Vec::new();
	for entry in fs::read_dir(root).map_err(io_error("read", root))? {
		let path = entry.map_err(io_error("read", root))?.path();
		if !is_real_folder(&path) {
			continue;
		}
		if let Some(marker) = Marker::read(&path).filter(|marker| marker.id == budget_id) {
			found.push(Marked {
				folder: path,
				marker,
			});
		}
	}
	found.sort_by(|a, b| a.folder.cmp(&b.folder));
	Ok(found)
}

/// Which marked folder is the budget's. A Finder "Keep Both", iCloud or
/// hand-made copy carries the same marker under any name, so a name never
/// decides it.
enum Choice {
	/// The recorded folder; with no record, the only marked folder; or, in a
	/// backup folder other than the recorded one, the only marked folder
	/// holding the file the recorded run wrote.
	Sure(Marked),
	/// No record and several marked folders: the one holding the newest
	/// backup is written into, and nothing is renamed, pruned, swept or
	/// recorded.
	Unsure {
		chosen: Marked,
		of: usize,
	},
	/// A record that none of these marked folders matches: any of them may be
	/// a copy, so none is touched and a new folder is made beside them.
	Beside(Vec<PathBuf>),
	Nothing,
}

fn choose(
	root: &Path,
	budget_id: &str,
	name: &str,
	record: Option<&FolderRecord>,
) -> Result<Choice, CoreError> {
	let mut found = marked_folders(root, budget_id)?;
	let sure = match record {
		None => (found.len() == 1).then_some(0),
		Some(record)
			if place(root).is_some_and(|(device, root)| {
				(device, root) == (record.device, record.root.clone())
			}) =>
		{
			found.iter().position(|marked| {
				folder_record(root, &marked.folder).is_some_and(|here| here.inode == record.inode)
			})
		}
		Some(record) => {
			let holding: Vec<usize> = match &record.file {
				Some(file) => (0..found.len())
					.filter(|&i| holds(&found[i].folder, file))
					.collect(),
				None => Vec::new(),
			};
			match holding[..] {
				[only] => Some(only),
				_ => None,
			}
		}
	};
	if let Some(index) = sure {
		return Ok(Choice::Sure(found.swap_remove(index)));
	}
	let of = found.len();
	if of == 0 {
		return Ok(Choice::Nothing);
	}
	if record.is_some() {
		return Ok(Choice::Beside(
			found.into_iter().map(|marked| marked.folder).collect(),
		));
	}
	let newest: Vec<Option<NaiveDate>> = found
		.iter()
		.map(|marked| newest_backup(&marked.folder, &[&marked.marker.name, name]))
		.collect();
	let index = (0..of)
		.max_by(|&a, &b| newest[a].cmp(&newest[b]).then(b.cmp(&a)))
		.unwrap_or(0);
	Ok(Choice::Unsure {
		chosen: found.swap_remove(index),
		of,
	})
}

fn newest_backup(folder: &Path, names: &[&str]) -> Option<NaiveDate> {
	fs::read_dir(folder)
		.ok()?
		.flatten()
		.filter_map(|entry| {
			let file = entry.file_name();
			let file = file.to_string_lossy();
			names
				.iter()
				.find_map(|name| parse_backup_file_name(&file, name))
				.map(|(day, _)| day)
		})
		.max()
}

fn display_name(path: &Path) -> String {
	path.file_name().map_or_else(
		|| path.display().to_string(),
		|name| name.to_string_lossy().into_owned(),
	)
}

/// The backup status when [`Choice::Unsure`] chose.
fn unsure_note(root: &Path, of: usize, chosen: &Path) -> String {
	let (root, chosen) = (display_name(root), display_name(chosen));
	format!(
		"{of} folders in {root} hold this budget's backups, so this backup went into {chosen} and no old backups were deleted. Move the ones you don't need out of {root}."
	)
}

/// The backup status when [`Choice::Beside`] made `made`.
fn beside_note(root: &Path, others: &[PathBuf], made: &Path) -> String {
	let (root, made) = (display_name(root), display_name(made));
	match others {
		[other] => {
			let other = display_name(other);
			format!(
				"{other} in {root} holds this budget's backups, but Veritas can't tell whether it's the folder it last backed up into or a copy, so this backup went into a new folder, {made}. Nothing in {other} was deleted."
			)
		}
		_ => format!(
			"{} folders in {root} hold this budget's backups, but Veritas can't tell which is the folder it last backed up into, so this backup went into a new folder, {made}. Nothing in them was deleted.",
			others.len()
		),
	}
}

/// `name`, then `name 2`, `name 3`… up to 999.
fn folder_candidates(name: &str) -> impl Iterator<Item = String> + '_ {
	std::iter::once(name.to_owned()).chain((2..=999).map(move |n| format!("{name} {n}")))
}

/// Two names for one file or folder, as `Home` and `HOME` are on a
/// case-insensitive volume.
fn same_entry(first: &Path, second: &Path) -> bool {
	use std::os::unix::fs::MetadataExt;
	match (fs::symlink_metadata(first), fs::symlink_metadata(second)) {
		(Ok(one), Ok(other)) => one.dev() == other.dev() && one.ino() == other.ino(),
		_ => false,
	}
}

/// The folder inside `root` that holds this budget's backups: the one marked
/// with the budget's id, wherever it is and whatever it's called, when there
/// is only one; [`find_budget_folder`] tells copies apart. Veritas
/// only ever uses a folder it made itself: a folder or link that's already
/// there, such as one of the user's own, is stepped around by taking the next
/// free name (`Home 2`), because Actual names its exports the way backups
/// are named and pruning would otherwise delete them. `create` makes the
/// folder, and renames a marked one whose budget has been renamed; without
/// it, `None` means the budget has no folder yet.
pub fn budget_folder(
	root: &Path,
	name: &str,
	budget_id: &str,
	create: bool,
) -> Result<Option<PathBuf>, CoreError> {
	find_budget_folder(root, name, budget_id, None, create)
		.map(|found| found.map(|found| found.folder))
}

/// The budget's folder, and where it was when finding it followed a rename.
struct FoundFolder {
	folder: PathBuf,
	renamed_from: Option<PathBuf>,
	/// Whether `folder` is surely the budget's, so the run may prune and
	/// sweep it and record it. Otherwise the run only writes into it.
	sure: bool,
	note: Option<String>,
}

/// `record` is the folder this Mac last recorded for the budget.
fn find_budget_folder(
	root: &Path,
	name: &str,
	budget_id: &str,
	record: Option<&FolderRecord>,
	create: bool,
) -> Result<Option<FoundFolder>, CoreError> {
	check_folder(root)?;
	let others = match choose(root, budget_id, name, record)? {
		Choice::Sure(Marked { folder, marker }) => {
			if create && marker.name != name {
				let renamed = follow_rename(root, folder.clone(), &marker, name)?;
				return Ok(Some(FoundFolder {
					renamed_from: (renamed != folder).then_some(folder),
					folder: renamed,
					sure: true,
					note: None,
				}));
			}
			return Ok(Some(FoundFolder {
				folder,
				renamed_from: None,
				sure: true,
				note: None,
			}));
		}
		Choice::Unsure { chosen, of } => {
			return Ok(Some(FoundFolder {
				note: Some(unsure_note(root, of, &chosen.folder)),
				folder: chosen.folder,
				renamed_from: None,
				sure: false,
			}));
		}
		Choice::Nothing | Choice::Beside(_) if !create => return Ok(None),
		Choice::Nothing => Vec::new(),
		Choice::Beside(others) => others,
	};
	let folder = new_budget_folder(root, name, budget_id)?;
	Ok(Some(FoundFolder {
		note: (!others.is_empty()).then(|| beside_note(root, &others, &folder)),
		folder,
		renamed_from: None,
		sure: true,
	}))
}

/// A folder Veritas makes now holds nothing but what it writes, so it is
/// surely the budget's.
fn new_budget_folder(root: &Path, name: &str, budget_id: &str) -> Result<PathBuf, CoreError> {
	for candidate in folder_candidates(name) {
		let folder = root.join(&candidate);
		match fs::create_dir(&folder) {
			Ok(()) => {
				let marker = Marker {
					id: budget_id.to_owned(),
					name: name.to_owned(),
				};
				if let Err(error) = marker.create_new(&folder) {
					let _ = fs::remove_dir(&folder);
					return Err(error);
				}
				return Ok(folder);
			}
			Err(error) if error.kind() == ErrorKind::AlreadyExists => {}
			Err(error) => return Err(io_error("create", &folder)(error)),
		}
	}
	Err(io_error("create", &root.join(name))(std::io::Error::new(
		ErrorKind::AlreadyExists,
		"every folder name is taken",
	)))
}

/// The budget was renamed: its folder takes the new name (or the next free
/// one), and its files in it do too, so pruning still sees its history. A
/// rename that only changes case finds the new name already "taken" by the
/// folder or file itself on a case-insensitive volume, and renames it anyway.
fn follow_rename(
	root: &Path,
	folder: PathBuf,
	marker: &Marker,
	name: &str,
) -> Result<PathBuf, CoreError> {
	let mut target = folder.clone();
	for candidate in folder_candidates(name) {
		let path = root.join(candidate);
		if path == folder {
			break;
		}
		if fs::symlink_metadata(&path).is_err() || same_entry(&path, &folder) {
			fs::rename(&folder, &path).map_err(io_error("rename", &folder))?;
			target = path;
			break;
		}
	}
	for entry in fs::read_dir(&target).map_err(io_error("read", &target))? {
		let file = entry.map_err(io_error("read", &target))?.file_name();
		let file = file.to_string_lossy();
		let Some((day, kind)) = parse_backup_file_name(&file, &marker.name) else {
			continue;
		};
		let current = target.join(file.as_ref());
		let renamed = target.join(backup_file_name(name, day, kind));
		if fs::symlink_metadata(&renamed).is_err() || same_entry(&renamed, &current) {
			let _ = fs::rename(current, renamed);
		}
	}
	Marker {
		id: marker.id.clone(),
		name: name.to_owned(),
	}
	.replace(&target)?;
	Ok(target)
}

/// How often a backup is due: once a day, or once in each ISO week.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cadence {
	Daily,
	Weekly,
}

/// What it takes to ask whether a backup is due, read out of the session so
/// the question, which reads the backup folder, is asked without it.
#[derive(Clone, Debug)]
pub struct BackupProbe {
	pub root: PathBuf,
	pub name: String,
	pub budget_id: String,
	/// The folder this Mac last recorded for the budget.
	pub record: Option<FolderRecord>,
}

impl BackupProbe {
	/// Whether the budget's folder lacks a `.veritas` copy for `day` (or, for
	/// a weekly cadence, for `day`'s ISO week), the file every run writes.
	pub fn is_due(&self, day: NaiveDate, cadence: Cadence) -> Result<bool, CoreError> {
		has_backup(
			&self.root,
			&self.name,
			&self.budget_id,
			self.record.as_ref(),
			day,
			cadence,
		)
		.map(|exists| !exists)
	}
}

/// Whether the budget's folder already holds the `.veritas` copy a run on
/// `day` would make.
pub fn has_backup(
	root: &Path,
	name: &str,
	budget_id: &str,
	record: Option<&FolderRecord>,
	day: NaiveDate,
	cadence: Cadence,
) -> Result<bool, CoreError> {
	let Some(FoundFolder { folder, .. }) =
		find_budget_folder(root, name, budget_id, record, false)?
	else {
		return Ok(false);
	};
	if cadence == Cadence::Daily {
		let file = backup_file_name(name, day, BackupKind::Document);
		return Ok(folder.join(file).is_file());
	}
	let week = day.iso_week();
	Ok(fs::read_dir(&folder)
		.map_err(io_error("read", &folder))?
		.flatten()
		.filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_file()))
		.filter_map(|entry| parse_backup_file_name(&entry.file_name().to_string_lossy(), name))
		.any(|(found, kind)| kind == BackupKind::Document && found.iso_week() == week))
}

/// Deletes hidden temp files that a crashed run left for this budget's own
/// backup names, whatever the day. Ones younger than an hour may still be
/// filling and stay.
fn sweep_backup_partials(folder: &Path, name: &str) {
	let Ok(entries) = fs::read_dir(folder) else {
		return;
	};
	for entry in entries.flatten() {
		let file_name = entry.file_name();
		let file_name = file_name.to_string_lossy();
		let backup = partial_of(&file_name).map(|inner| partial_of(inner).unwrap_or(inner));
		if backup.is_some_and(|backup| parse_backup_file_name(backup, name).is_some())
			&& is_stale(&entry)
		{
			let _ = fs::remove_file(entry.path());
		}
	}
}

/// The name a hidden temp file is being written for: `.{name}.{pid}-{n}.partial`
/// from the backup writer, or `.{name}.{pid}-{nanos}-{n}.partial` from the
/// Actual export, which writes beside the writer's own temp file. A run
/// killed during the zip leaves the export's, wrapped around the writer's.
fn partial_of(file_name: &str) -> Option<&str> {
	let rest = file_name.strip_prefix('.')?.strip_suffix(".partial")?;
	let (inner, tail) = rest.rsplit_once('.')?;
	let parts: Vec<&str> = tail.split('-').collect();
	let numbered = (2..=3).contains(&parts.len())
		&& parts
			.iter()
			.all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()));
	numbered.then_some(inner)
}

/// What one backup run needs once the committed budget has been copied out
/// of the session: nothing here touches the session, so the run can go on
/// while the budget is edited.
#[derive(Debug)]
pub struct BackupPlan {
	pub at: DateTime<Utc>,
	pub root: PathBuf,
	pub name: String,
	pub budget_id: String,
	pub day: NaiveDate,
	/// A complete `.veritas` file in the container, under a new generation.
	pub copy: PathBuf,
	pub generation: String,
	/// The folder this Mac last recorded for the budget.
	pub record: Option<FolderRecord>,
}

/// How a backup went. A failure is reported here and never blocks editing
/// (R-REL-4).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BackupResult {
	pub at: DateTime<Utc>,
	/// The Actual zip, when it was written.
	pub actual: Option<PathBuf>,
	/// The copy of the `.veritas` file, when it was written.
	pub document: Option<PathBuf>,
	/// The generation the copy carries, for the shell to remember it as
	/// one this Mac made.
	pub document_generation: Option<String>,
	/// The days of the `.veritas` copies this run's pruning deleted, so the
	/// shell can forget the generations they held.
	pub pruned_document_days: Vec<NaiveDate>,
	/// Where the budget's folder was before this run followed the budget's
	/// rename, so the shell moves the copies it remembers there along with it.
	pub renamed_from: Option<PathBuf>,
	/// The budget's folder this run used, when it found or made one.
	pub folder: Option<PathBuf>,
	/// `folder` and the file written there when it is surely the budget's,
	/// for the session to record.
	pub record: Option<FolderRecord>,
	/// What went wrong, in words for Ryan: the first thing that failed.
	pub problem: Option<String>,
	/// Something the person should know about a run that went through, such
	/// as several folders holding the budget's backups.
	pub note: Option<String>,
}

impl BackupResult {
	pub fn failed(at: DateTime<Utc>, problem: &CoreError) -> Self {
		BackupResult {
			at,
			actual: None,
			document: None,
			document_generation: None,
			pruned_document_days: Vec::new(),
			renamed_from: None,
			folder: None,
			record: None,
			problem: Some(problem.to_string()),
			note: None,
		}
	}

	pub fn wrote_anything(&self) -> bool {
		self.actual.is_some() || self.document.is_some()
	}
}

fn actual_zip(copy: &Path, to: &Path) -> Result<(), CoreError> {
	let working_copy = WorkingCopy::open_read_only(copy, ReadOnlyReason::OpenElsewhere)?;
	match veritas_actual::export_document_to_actual_zip(&working_copy, to)? {
		DocumentExport::Exported(_) => Ok(()),
		DocumentExport::Refused(report) => Err(CoreError::AuditFailed {
			violations: report.violations.len(),
		}),
		DocumentExport::Mismatch { entity } => Err(CoreError::Invalid(format!(
			"The export read back differently from the budget at {entity}, so nothing was written."
		))),
	}
}

/// Writes the plan's two files into the budget's folder, each beside its
/// name and renamed into place, then prunes what the tiers no longer keep.
/// A zip that fails its self-check isn't written, and the `.veritas` copy
/// still is. The container copy is removed when the run is over.
pub fn run_backup(plan: BackupPlan) -> BackupResult {
	let result = write_both(&plan);
	let _ = fs::remove_file(&plan.copy);
	result
}

fn write_both(plan: &BackupPlan) -> BackupResult {
	let found = match find_budget_folder(
		&plan.root,
		&plan.name,
		&plan.budget_id,
		plan.record.as_ref(),
		true,
	) {
		Ok(Some(found)) => found,
		Ok(None) => {
			return BackupResult::failed(plan.at, &CoreError::Io("no backup folder".into()));
		}
		Err(error) => return BackupResult::failed(plan.at, &error),
	};
	let folder = found.folder;
	let sure = found.sure;
	let mut result = BackupResult {
		at: plan.at,
		actual: None,
		document: None,
		document_generation: None,
		pruned_document_days: Vec::new(),
		renamed_from: found.renamed_from,
		record: None,
		folder: Some(folder.clone()),
		problem: None,
		note: found.note,
	};
	let mut written = Vec::new();

	let document_name = backup_file_name(&plan.name, plan.day, BackupKind::Document);
	match write_into(&folder, &document_name, sure, |partial| {
		fs::copy(&plan.copy, partial)
			.map(drop)
			.map_err(io_error("copy the budget to", partial))
	}) {
		Ok(path) => {
			result.document = Some(path);
			result.document_generation = Some(plan.generation.clone());
			written.push(BackupKind::Document);
		}
		Err(error) => result.problem = Some(error.to_string()),
	}

	let actual_name = backup_file_name(&plan.name, plan.day, BackupKind::Actual);
	match write_into(&folder, &actual_name, sure, |partial| {
		actual_zip(&plan.copy, partial)
	}) {
		Ok(path) => {
			result.actual = Some(path);
			written.push(BackupKind::Actual);
		}
		Err(error) => {
			result.problem.get_or_insert_with(|| error.to_string());
		}
	}

	if !sure {
		return result;
	}
	let last = result.document.as_ref().or(result.actual.as_ref());
	result.record = last.and_then(|last| {
		Some(FolderRecord {
			file: Some(written_file(last)?),
			..folder_record(&plan.root, &folder)?
		})
	});
	result.pruned_document_days = prune_backups(&folder, &plan.name, &written)
		.iter()
		.filter_map(|file| parse_backup_file_name(file, &plan.name))
		.filter(|(_, kind)| *kind == BackupKind::Document)
		.map(|(day, _)| day)
		.collect();
	sweep_backup_partials(&folder, &plan.name);
	result
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used, reason = "unit tests fail by panicking")]

	use std::collections::BTreeSet;

	use chrono::Days;

	use super::*;

	fn day(text: &str) -> NaiveDate {
		NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
	}

	fn names(
		days: impl IntoIterator<Item = NaiveDate>,
		name: &str,
		kind: BackupKind,
	) -> Vec<String> {
		days.into_iter()
			.map(|day| backup_file_name(name, day, kind))
			.collect()
	}

	fn every_day(from: &str, to: &str) -> Vec<NaiveDate> {
		let mut days = Vec::new();
		let mut current = day(from);
		while current <= day(to) {
			days.push(current);
			current = current.checked_add_days(Days::new(1)).unwrap();
		}
		days
	}

	#[test]
	fn the_pattern_is_a_date_the_budget_name_and_one_of_two_extensions() {
		// R-REL-4
		let name = "Household";
		assert_eq!(
			parse_backup_file_name("2026-12-14-Household.zip", name),
			Some((day("2026-12-14"), BackupKind::Actual))
		);
		assert_eq!(
			parse_backup_file_name("2026-12-14-Household.veritas", name),
			Some((day("2026-12-14"), BackupKind::Document))
		);
		for foreign in [
			"notes.txt",
			"2026-12-14-Household.zip.partial",
			"2026-12-14-Household.zip.bak",
			"2026-12-14-Household copy.zip",
			"2026-12-14-Other.zip",
			"2026-12-14-Household",
			"2026-13-40-Household.zip",
			"2026-12-14Household.zip",
			"26-12-14-Household.zip",
			"2026-1-14-Household.zip",
			"Household.veritas",
			".veritas-budget-id",
			".2026-12-14-Household.zip.1-0.partial",
			"",
			"é",
		] {
			assert_eq!(parse_backup_file_name(foreign, name), None, "{foreign}");
		}
	}

	#[test]
	fn a_name_with_dots_and_dashes_is_matched_whole() {
		assert_eq!(
			parse_backup_file_name("2026-12-14-House.v2-final.zip", "House.v2-final"),
			Some((day("2026-12-14"), BackupKind::Actual))
		);
		assert_eq!(
			parse_backup_file_name("2026-12-14-House.v2-final.zip", "House"),
			None
		);
	}

	#[test]
	fn the_tiers_keep_seven_days_four_weeks_and_twelve_months() {
		// R-REL-4: 2026-12-14 is a Monday.
		let files = names(
			every_day("2026-01-01", "2026-12-14"),
			"Home",
			BackupKind::Actual,
		);

		let doomed: BTreeSet<String> = expired_backups(&files, "Home").into_iter().collect();
		let kept: BTreeSet<String> = files
			.iter()
			.filter(|file| !doomed.contains(*file))
			.cloned()
			.collect();

		let expected: BTreeSet<String> = names(
			[
				// the last seven days
				"2026-12-14",
				"2026-12-13",
				"2026-12-12",
				"2026-12-11",
				"2026-12-10",
				"2026-12-09",
				"2026-12-08",
				// the newest of each of the last four weeks (Dec 6 and Nov 29 are new)
				"2026-12-06",
				"2026-11-29",
				// the newest of each of the last twelve months
				"2026-11-30",
				"2026-10-31",
				"2026-09-30",
				"2026-08-31",
				"2026-07-31",
				"2026-06-30",
				"2026-05-31",
				"2026-04-30",
				"2026-03-31",
				"2026-02-28",
				"2026-01-31",
			]
			.map(day),
			"Home",
			BackupKind::Actual,
		)
		.into_iter()
		.collect();
		assert_eq!(kept, expected);
	}

	#[test]
	fn a_budget_left_closed_for_weeks_keeps_its_history() {
		// Periods count the ones that have a backup, not calendar days.
		let files = names(
			["2026-10-01", "2026-10-02", "2026-06-15"].map(day),
			"Home",
			BackupKind::Document,
		);
		assert_eq!(expired_backups(&files, "Home"), Vec::<String>::new());
	}

	#[test]
	fn a_second_backup_on_a_day_loses_to_the_newer_name_only_within_its_period() {
		let files = names(
			[
				"2026-12-14",
				"2026-12-13",
				"2026-12-12",
				"2026-12-11",
				"2026-12-10",
				"2026-12-09",
				"2026-12-08",
				"2026-12-07",
				"2026-12-06",
			]
			.map(day),
			"Home",
			BackupKind::Actual,
		);
		// Dec 7 is a Monday: the week of Dec 7 keeps Dec 13, the week of Nov 30 keeps Dec 6.
		// Dec 7 is outside the seven days and isn't the newest of its week or month.
		assert_eq!(
			expired_backups(&files, "Home"),
			names(["2026-12-07"].map(day), "Home", BackupKind::Actual)
		);
	}

	#[test]
	fn zips_and_veritas_copies_are_kept_separately() {
		// A day whose zip failed its self-check has only the copy.
		let mut files = names(
			every_day("2026-11-01", "2026-12-14"),
			"Home",
			BackupKind::Document,
		);
		files.extend(names(["2026-12-14"].map(day), "Home", BackupKind::Actual));
		let doomed = expired_backups(&files, "Home");
		assert!(!doomed.contains(&"2026-12-14-Home.zip".to_owned()));
		assert!(doomed.iter().all(|file| file.ends_with(".veritas")));
		assert!(!doomed.is_empty());
	}

	#[test]
	fn nothing_but_veritass_own_pattern_is_ever_chosen_for_deletion() {
		// R-REL-4
		let mut files = names(
			every_day("2026-01-01", "2026-12-14"),
			"Home",
			BackupKind::Actual,
		);
		let foreign = [
			"my taxes 2025.zip",
			"2026-01-01-Home.zip.bak",
			"2026-01-01-Homework.zip",
			"2026-01-01-home.zip",
			"2026-01-01-Other.veritas",
			"README.txt",
			".veritas-budget-id",
			"2025-01-01.zip",
		];
		files.extend(foreign.iter().map(ToString::to_string));
		let doomed = expired_backups(&files, "Home");
		assert!(!doomed.is_empty());
		for file in &doomed {
			assert!(parse_backup_file_name(file, "Home").is_some(), "{file}");
		}
		for file in foreign {
			assert!(!doomed.contains(&file.to_owned()), "{file}");
		}
	}

	fn age(path: &Path) {
		fs::File::options()
			.write(true)
			.open(path)
			.unwrap()
			.set_modified(
				std::time::SystemTime::now() - std::time::Duration::from_secs(2 * 60 * 60),
			)
			.unwrap();
	}

	fn scratch(label: &str) -> PathBuf {
		static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
		let path = std::env::temp_dir().join(format!(
			"veritas-backup-unit-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
		));
		let _ = fs::remove_dir_all(&path);
		fs::create_dir_all(&path).unwrap();
		path
	}

	#[test]
	fn pruning_removes_expired_files_and_leaves_everything_else_alone() {
		// R-REL-4
		let folder = scratch("prune");
		for file in names(
			every_day("2026-01-01", "2026-12-14"),
			"Home",
			BackupKind::Actual,
		) {
			fs::write(folder.join(file), b"zip").unwrap();
		}
		fs::write(folder.join("2026-01-01-Home.veritas"), b"doc").unwrap();
		fs::write(folder.join("keep me.txt"), b"mine").unwrap();
		fs::write(folder.join("2026-01-02-Home.zip.bak"), b"mine").unwrap();
		fs::write(folder.join(ID_MARKER), b"id").unwrap();
		fs::create_dir(folder.join("2026-01-03-Home.zip.d")).unwrap();
		// A folder that happens to wear the pattern's name is not a backup.
		fs::create_dir(folder.join("2025-06-01-Home.zip")).unwrap();

		let removed = prune_backups(&folder, "Home", &[BackupKind::Actual]);

		assert_eq!(removed.len(), 348 - 20);
		assert!(
			folder.join("2026-01-01-Home.veritas").is_file(),
			"not a kind this run wrote"
		);
		assert!(folder.join("keep me.txt").is_file());
		assert!(folder.join("2026-01-02-Home.zip.bak").is_file());
		assert!(folder.join(ID_MARKER).is_file());
		assert!(folder.join("2026-01-03-Home.zip.d").is_dir());
		assert!(folder.join("2025-06-01-Home.zip").is_dir());
		assert!(folder.join("2026-12-14-Home.zip").is_file());
		assert!(folder.join("2026-01-31-Home.zip").is_file());
		let _ = fs::remove_dir_all(&folder);
	}

	#[test]
	fn pruning_never_deletes_another_budgets_files_or_links() {
		// R-REL-4
		let folder = scratch("prune-others");
		for file in names(
			every_day("2025-01-01", "2026-12-14"),
			"Home",
			BackupKind::Actual,
		) {
			fs::write(folder.join(file), b"zip").unwrap();
		}
		fs::write(folder.join("2020-01-01-My Home.zip"), b"another").unwrap();
		fs::write(folder.join("2020-01-01-Home Office.zip"), b"another").unwrap();
		fs::write(folder.join("precious.zip"), b"mine").unwrap();
		#[cfg(unix)]
		std::os::unix::fs::symlink(
			folder.join("precious.zip"),
			folder.join("2020-01-01-Home.zip"),
		)
		.unwrap();

		prune_backups(&folder, "Home", &[BackupKind::Actual]);

		assert!(folder.join("2020-01-01-My Home.zip").is_file());
		assert!(folder.join("2020-01-01-Home Office.zip").is_file());
		assert!(folder.join("precious.zip").is_file());
		#[cfg(unix)]
		assert!(
			fs::symlink_metadata(folder.join("2020-01-01-Home.zip")).is_ok(),
			"a link wearing the pattern's name isn't a backup"
		);
		let _ = fs::remove_dir_all(&folder);
	}

	#[test]
	fn two_budgets_with_one_name_get_two_folders() {
		let root = scratch("folders");
		let first = budget_folder(&root, "Home", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();
		let again = budget_folder(&root, "Home", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();
		let second = budget_folder(&root, "Home", "bbbbbbbb-2222", true)
			.unwrap()
			.unwrap();

		assert_eq!(first, root.join("Home"));
		assert_eq!(again, first);
		assert_eq!(second, root.join("Home 2"));
		assert_eq!(
			budget_folder(&root, "Home", "bbbbbbbb-2222", false).unwrap(),
			Some(second)
		);
		assert_eq!(
			budget_folder(&root, "Home", "cccccccc-3333", false).unwrap(),
			None
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_folder_the_user_made_is_never_claimed_or_pruned() {
		// R-REL-4: Actual names its own exports like backups, so a folder of
		// them that happens to be named after the budget must be left alone.
		let root = scratch("adopt");
		let theirs = root.join("Home");
		fs::create_dir(&theirs).unwrap();
		for day in every_day("2026-02-01", "2026-02-28") {
			fs::write(
				theirs.join(backup_file_name("Home", day, BackupKind::Actual)),
				b"mine",
			)
			.unwrap();
		}

		assert_eq!(
			budget_folder(&root, "Home", "aaaaaaaa-1111", false).unwrap(),
			None
		);
		let folder = budget_folder(&root, "Home", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();
		assert_eq!(folder, root.join("Home 2"));
		assert!(!theirs.join(ID_MARKER).exists());
		prune_backups(&folder, "Home", &BackupKind::ALL);
		assert_eq!(fs::read_dir(&theirs).unwrap().count(), 28);
		let _ = fs::remove_dir_all(&root);
	}

	#[cfg(unix)]
	#[test]
	fn a_link_to_a_folder_is_never_followed() {
		let root = scratch("link");
		let outside = scratch("link-outside");
		for day in every_day("2026-02-01", "2026-02-28") {
			fs::write(
				outside.join(backup_file_name("Home", day, BackupKind::Actual)),
				b"mine",
			)
			.unwrap();
		}
		std::os::unix::fs::symlink(&outside, root.join("Home")).unwrap();
		Marker {
			id: "aaaaaaaa-1111".to_owned(),
			name: "Home".to_owned(),
		}
		.create_new(&outside)
		.unwrap();

		let folder = budget_folder(&root, "Home", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();

		assert_eq!(
			folder,
			root.join("Home 2"),
			"the link, marked or not, isn't used"
		);
		assert!(folder.is_dir());
		assert_eq!(fs::read_dir(&outside).unwrap().count(), 29);
		let _ = fs::remove_dir_all(&root);
		let _ = fs::remove_dir_all(&outside);
	}

	#[test]
	fn a_file_where_the_folder_should_be_is_stepped_around() {
		let root = scratch("file");
		fs::write(root.join("Home"), b"a file").unwrap();
		let folder = budget_folder(&root, "Home", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();
		assert_eq!(folder, root.join("Home 2"));
		assert_eq!(fs::read(root.join("Home")).unwrap(), b"a file");
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_renamed_budgets_folder_and_files_follow_it_and_stay_prunable() {
		// R-REL-4
		let root = scratch("rename");
		let id = "aaaaaaaa-1111";
		let old = budget_folder(&root, "Home", id, true).unwrap().unwrap();
		for day in every_day("2026-01-01", "2026-12-14") {
			fs::write(
				old.join(backup_file_name("Home", day, BackupKind::Actual)),
				b"z",
			)
			.unwrap();
		}
		fs::create_dir(root.join("Family")).unwrap();

		let renamed = budget_folder(&root, "Family", id, true).unwrap().unwrap();

		assert_eq!(renamed, root.join("Family 2"), "Family is somebody else's");
		assert!(!old.exists());
		assert_eq!(Marker::read(&renamed).unwrap().name, "Family");
		assert!(renamed.join("2026-12-14-Family.zip").is_file());
		assert!(!renamed.join("2026-12-14-Home.zip").exists());
		let removed = prune_backups(&renamed, "Family", &[BackupKind::Actual]);
		assert_eq!(
			removed.len(),
			348 - 20,
			"its history is pruned under the new name"
		);
		assert_eq!(
			budget_folder(&root, "Family", id, false).unwrap(),
			Some(renamed)
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_finder_duplicate_of_the_marked_folder_never_takes_over() {
		// R-REL-4: the duplicate carries the marker, renamed so it sorts first.
		let root = scratch("duplicate");
		let id = "aaaaaaaa-1111";
		let home = budget_folder(&root, "Home", id, true).unwrap().unwrap();
		let archive = root.join("Archive");
		fs::create_dir(&archive).unwrap();
		fs::copy(home.join(ID_MARKER), archive.join(ID_MARKER)).unwrap();
		let days = every_day("2026-01-01", "2026-02-14");
		for day in &days {
			fs::write(
				archive.join(backup_file_name("Home", *day, BackupKind::Actual)),
				b"z",
			)
			.unwrap();
		}

		let recorded = folder_record(&root, &home);

		assert_eq!(
			find_budget_folder(&root, "Home", id, recorded.as_ref(), true)
				.unwrap()
				.map(|found| found.folder),
			Some(home.clone())
		);
		let renamed = find_budget_folder(&root, "Household", id, recorded.as_ref(), true)
			.unwrap()
			.unwrap();

		assert_eq!(renamed.folder, root.join("Household"));
		assert_eq!(renamed.renamed_from, Some(home));
		assert!(renamed.sure);
		assert!(archive.is_dir(), "the duplicate keeps its name");
		assert_eq!(Marker::read(&archive).unwrap().name, "Home");
		assert_eq!(
			fs::read_dir(&archive).unwrap().count(),
			days.len() + 1,
			"nothing in the duplicate is renamed or pruned"
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn without_a_recorded_folder_two_copies_are_written_into_by_newest_and_never_renamed() {
		// The reviewer's case: `Home 2` and `Home 3`, both marked Home, no
		// `Home`, and the budget renamed since. Neither is recorded.
		let root = scratch("tie-after-rename");
		let id = "aaaaaaaa-1111";
		let home = budget_folder(&root, "Home", id, true).unwrap().unwrap();
		for day in every_day("2026-01-01", "2026-02-14") {
			fs::write(
				home.join(backup_file_name("Home", day, BackupKind::Actual)),
				b"z",
			)
			.unwrap();
		}
		let older = root.join("Home 2");
		let newer = root.join("Home 3");
		fs::create_dir(&older).unwrap();
		for entry in fs::read_dir(&home).unwrap() {
			let entry = entry.unwrap();
			fs::copy(entry.path(), older.join(entry.file_name())).unwrap();
		}
		fs::rename(&home, &newer).unwrap();
		fs::write(
			newer.join(backup_file_name(
				"Home",
				day("2026-02-15"),
				BackupKind::Actual,
			)),
			b"z",
		)
		.unwrap();
		let count = |folder: &Path| fs::read_dir(folder).unwrap().count();
		let (older_files, newer_files) = (count(&older), count(&newer));

		let found = find_budget_folder(&root, "Household", id, None, true)
			.unwrap()
			.unwrap();

		assert_eq!(found.folder, newer, "the one holding the newest backup");
		assert!(!found.sure);
		assert_eq!(found.renamed_from, None);
		assert_eq!(
			Marker::read(&newer).unwrap().name,
			"Home",
			"nothing renamed"
		);
		assert_eq!(Marker::read(&older).unwrap().name, "Home");
		assert!(!root.join("Household").exists());
		assert_eq!((count(&older), count(&newer)), (older_files, newer_files));
		let recorded = find_budget_folder(
			&root,
			"Household",
			id,
			folder_record(&root, &older).as_ref(),
			true,
		)
		.unwrap()
		.unwrap();
		assert_eq!(
			(recorded.folder, recorded.renamed_from),
			(root.join("Household"), Some(older)),
			"once one is recorded, that one is followed, whatever it holds"
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_marked_folder_the_person_renamed_is_still_found_when_it_is_the_only_one() {
		let root = scratch("renamed-by-hand");
		let id = "aaaaaaaa-1111";
		let home = budget_folder(&root, "Home", id, true).unwrap().unwrap();
		let moved = root.join("Old backups");
		fs::rename(&home, &moved).unwrap();

		assert_eq!(
			budget_folder(&root, "Home", id, false).unwrap(),
			Some(moved)
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_rename_that_only_changes_case_keeps_the_folder_and_its_history() {
		// R-REL-4, on a case-insensitive volume such as APFS's default.
		let root = scratch("case-only");
		let id = "aaaaaaaa-1111";
		let home = budget_folder(&root, "Home", id, true).unwrap().unwrap();
		for day in every_day("2026-01-01", "2026-12-14") {
			fs::write(
				home.join(backup_file_name("Home", day, BackupKind::Actual)),
				b"z",
			)
			.unwrap();
		}

		let renamed = find_budget_folder(
			&root,
			"HOME",
			id,
			folder_record(&root, &home).as_ref(),
			true,
		)
		.unwrap()
		.unwrap();

		assert_eq!(renamed.folder, root.join("HOME"));
		assert_eq!(renamed.renamed_from, Some(home));
		let names: BTreeSet<String> = fs::read_dir(&root)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		assert_eq!(
			names,
			BTreeSet::from(["HOME".to_owned()]),
			"no HOME 2 beside it"
		);
		let files: Vec<String> = fs::read_dir(&renamed.folder)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.filter(|name| name != ID_MARKER)
			.collect();
		assert_eq!(files.len(), 348);
		assert!(
			files
				.iter()
				.all(|file| parse_backup_file_name(file, "HOME").is_some()),
			"{files:?}"
		);
		assert_eq!(
			prune_backups(&renamed.folder, "HOME", &[BackupKind::Actual]).len(),
			348 - 20,
			"its history is pruned under the new name"
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_budget_backing_up_inside_another_budgets_folder_moves_with_it() {
		// R-REL-4: Cabin's own backup folder is Home's marked folder. Home's
		// rename moves Cabin's folder along; the shell's bookmark for Cabin's
		// folder follows the move, and Cabin's backups carry on there.
		let root = scratch("nested");
		let home = budget_folder(&root, "Home", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();
		let cabin = budget_folder(&home, "Cabin", "bbbbbbbb-2222", true)
			.unwrap()
			.unwrap();
		for day in every_day("2026-01-01", "2026-03-31") {
			fs::write(
				home.join(backup_file_name("Home", day, BackupKind::Actual)),
				b"h",
			)
			.unwrap();
			fs::write(
				cabin.join(backup_file_name("Cabin", day, BackupKind::Actual)),
				b"c",
			)
			.unwrap();
		}

		let household = budget_folder(&root, "Household", "aaaaaaaa-1111", true)
			.unwrap()
			.unwrap();
		prune_backups(&household, "Household", &[BackupKind::Actual]);

		assert!(!home.exists());
		let moved = budget_folder(&household, "Cabin", "bbbbbbbb-2222", true)
			.unwrap()
			.unwrap();
		assert_eq!(moved, household.join("Cabin"));
		assert_eq!(Marker::read(&moved).unwrap().id, "bbbbbbbb-2222");
		assert_eq!(
			fs::read_dir(&moved).unwrap().count(),
			90 + 1,
			"Household's pruning and rename leave Cabin's files alone"
		);
		let gone = budget_folder(&home, "Cabin", "bbbbbbbb-2222", true).unwrap_err();
		assert!(
			gone.to_string().contains("isn't available"),
			"the old path is gone, so the shell has to follow its bookmark: {gone}"
		);
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_weekly_backup_is_due_until_the_iso_week_has_one() {
		// R-REL-4
		let root = scratch("weekly");
		let id = "aaaaaaaa-1111";
		let folder = budget_folder(&root, "Home", id, true).unwrap().unwrap();
		let probe = BackupProbe {
			root: root.clone(),
			name: "Home".to_owned(),
			budget_id: id.to_owned(),
			record: None,
		};
		assert!(probe.is_due(day("2026-12-14"), Cadence::Weekly).unwrap());
		fs::write(folder.join("2026-12-14-Home.veritas"), b"d").unwrap();

		assert!(
			!probe.is_due(day("2026-12-20"), Cadence::Weekly).unwrap(),
			"Sunday, same week"
		);
		assert!(
			probe.is_due(day("2026-12-21"), Cadence::Weekly).unwrap(),
			"the next Monday"
		);
		assert!(probe.is_due(day("2026-12-20"), Cadence::Daily).unwrap());
		assert!(!probe.is_due(day("2026-12-14"), Cadence::Daily).unwrap());
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_stale_partial_for_this_budget_is_swept_whatever_its_day() {
		// R-REL-4
		let folder = scratch("sweep");
		let stale = [
			".2026-01-03-Home.zip.4242-0.partial",
			".2025-07-09-Home.veritas.4242-7.partial",
			"..2026-01-04-Home.zip.22192-6.partial.22192-1797491637311438000-1.partial",
		];
		let kept = [
			".2026-01-03-Home Office.zip.4242-1.partial",
			".2026-01-03-Home.zip.4242-2.partial",
			"2026-01-03-Home.zip.4242-3.partial",
			".mine.partial",
			"..2026-01-04-Home Office.zip.22192-6.partial.22192-1797491637311438000-1.partial",
			".2026-01-03-Home.zip.42x-1.partial",
		];
		for file in stale.iter().chain(&kept) {
			fs::write(folder.join(file), b"x").unwrap();
		}
		for file in stale.iter().chain(&kept[3..]) {
			age(&folder.join(file));
		}

		sweep_backup_partials(&folder, "Home");

		for file in stale {
			assert!(!folder.join(file).exists(), "{file}");
		}
		for file in kept {
			assert!(folder.join(file).exists(), "{file}");
		}
		let _ = fs::remove_dir_all(&folder);
	}

	#[test]
	fn a_missing_backup_folder_is_never_created() {
		let root = scratch("gone");
		let gone = root.join("Backups");
		assert!(budget_folder(&gone, "Home", "id", true).is_err());
		assert!(!gone.exists());
		let _ = fs::remove_dir_all(&root);
	}

	#[test]
	fn a_file_that_fails_halfway_leaves_neither_the_target_nor_a_partial() {
		// R-REL-4
		let folder = scratch("atomic");
		fs::write(
			folder.join("2026-12-14-Home.zip"),
			b"yesterday's whole file",
		)
		.unwrap();

		let result = write_backup_with(&folder, "2026-12-14-Home.zip", |partial| {
			fs::write(partial, b"half a fi").unwrap();
			Err(CoreError::Io("the disk filled up".to_owned()))
		});

		assert!(result.is_err());
		assert_eq!(
			fs::read(folder.join("2026-12-14-Home.zip")).unwrap(),
			b"yesterday's whole file"
		);
		let mut left: Vec<String> = fs::read_dir(&folder)
			.unwrap()
			.map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		left.sort();
		assert_eq!(left, ["2026-12-14-Home.zip"]);
		let _ = fs::remove_dir_all(&folder);
	}

	#[test]
	fn clean_names_keep_what_a_file_name_can_hold() {
		assert_eq!(clean_name(Some("Ryan's budget")), "Ryan's budget");
		assert_eq!(clean_name(Some("a/b:c\\d")), "a-b-c-d");
		assert_eq!(clean_name(Some("..hidden")), "hidden");
		assert_eq!(clean_name(Some("  ")), "Budget");
		assert_eq!(clean_name(None), "Budget");
	}

	#[test]
	fn a_folder_record_reads_back_as_written_and_anything_else_is_no_record() {
		let record = FolderRecord {
			device: 16_777_231,
			inode: 42,
			root: PathBuf::from("/Volumes/My Drive/Backups"),
			file: Some(WrittenFile {
				name: "2026-12-11-Home.veritas".to_owned(),
				size: 1024,
				hash: 0x00ab_cdef_0123_4567,
			}),
		};
		assert_eq!(FolderRecord::parse(&record.to_text()), Some(record.clone()));
		let bare = FolderRecord {
			file: None,
			..record.clone()
		};
		assert_eq!(FolderRecord::parse(&bare.to_text()), Some(bare));

		for text in [
			"42",
			"",
			"device 1\ninode 2\n",
			"device 1\ninode two\nroot /a\n",
			"device 1\ninode 2\nfile a\nroot /a\n",
			"device 1\ninode 2\nroot \n",
		] {
			assert_eq!(FolderRecord::parse(text), None, "{text:?}");
		}
	}
}
