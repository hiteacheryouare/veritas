//! Which bridge folder this helper serves, from `--budget <id>` and, for
//! tests and the real-machine check, `--root <folder holding bridge/>`.

use std::path::{Path, PathBuf};

use veritas_bridge::view::{self, Reader};

/// The App Group the app and the helper share. Without a Team ID macOS asks
/// the person before either can use it (D87 Decision 2). With one, this
/// becomes `<TEAMID>.app.veritas` here and in both entitlements files.
pub const GROUP_ID: &str = "group.app.veritas";

#[derive(Debug, PartialEq, Eq)]
pub struct Args {
	pub budget_id: String,
	pub root: Option<PathBuf>,
}

const USAGE: &str = "Usage: veritas-mcp --budget <budget id>";

pub fn parse(args: impl IntoIterator<Item = String>) -> Result<Args, String> {
	let mut budget_id = None;
	let mut root = None;
	let mut args = args.into_iter();
	while let Some(arg) = args.next() {
		match arg.as_str() {
			"--budget" => budget_id = args.next(),
			"--root" => root = args.next().map(PathBuf::from),
			_ => return Err(USAGE.to_owned()),
		}
	}
	let budget_id = budget_id.ok_or_else(|| USAGE.to_owned())?;
	if !view::is_budget_id(&budget_id) {
		return Err(format!("\"{budget_id}\" isn't a Veritas budget id."));
	}
	Ok(Args { budget_id, root })
}

/// The person's home folder. Inside the sandbox `HOME` may be the helper's
/// own container, `<home>/Library/Containers/<id>/Data`.
fn home(home: &str) -> PathBuf {
	match home.find("/Library/Containers/") {
		Some(at) => PathBuf::from(&home[..at]),
		None => PathBuf::from(home),
	}
}

pub fn group_root(home_env: &str) -> PathBuf {
	home(home_env)
		.join("Library")
		.join("Group Containers")
		.join(GROUP_ID)
}

pub fn off_message(budget_id: &str) -> String {
	format!(
		"The bridge for budget {budget_id} is off. Turn it on in Veritas › Settings › AI › Other AI apps."
	)
}

/// The budget's bridge folder, when the app has turned the bridge on and
/// written a read model for that budget.
pub fn folder(args: &Args) -> Result<PathBuf, String> {
	let root = match &args.root {
		Some(root) => root.clone(),
		None => group_root(&std::env::var("HOME").unwrap_or_default()),
	};
	let folder = root.join("bridge").join(&args.budget_id);
	check(&folder, &args.budget_id)?;
	Ok(folder)
}

pub fn check(folder: &Path, budget_id: &str) -> Result<(), String> {
	let reader = Reader::open(folder).map_err(|_| off_message(budget_id))?;
	match reader.meta("budgetId") {
		Ok(Some(id)) if id == budget_id => Ok(()),
		_ => Err(off_message(budget_id)),
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn args(list: &[&str]) -> Result<Args, String> {
		parse(list.iter().map(|arg| (*arg).to_owned()))
	}

	#[test]
	fn the_budget_id_is_required_and_checked() {
		assert_eq!(args(&[]), Err(USAGE.to_owned()));
		assert_eq!(args(&["--budget"]), Err(USAGE.to_owned()));
		assert_eq!(args(&["--verbose"]), Err(USAGE.to_owned()));
		assert!(args(&["--budget", "../../etc"]).is_err());
		assert!(args(&["--budget", "a/b"]).is_err());
		assert_eq!(
			args(&["--budget", "2b9e-11"]),
			Ok(Args {
				budget_id: "2b9e-11".to_owned(),
				root: None
			})
		);
	}

	#[test]
	fn the_group_folder_is_found_from_inside_and_outside_the_sandbox() {
		let expected = PathBuf::from("/Users/you/Library/Group Containers/group.app.veritas");
		assert_eq!(group_root("/Users/you"), expected);
		assert_eq!(
			group_root("/Users/you/Library/Containers/app.veritas.Veritas.mcp/Data"),
			expected
		);
	}
}
