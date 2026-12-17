#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

//! D87: rmcp is approved for the veritas-mcp helper only.

use std::path::Path;

#[test]
fn only_the_helper_depends_on_rmcp() {
	let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
	let mut manifests = vec![root.join("Cargo.toml"), root.join("xtask/Cargo.toml")];
	for folder in ["crates", "tools"] {
		for entry in std::fs::read_dir(root.join(folder)).unwrap().flatten() {
			let manifest = entry.path().join("Cargo.toml");
			if manifest.is_file() {
				manifests.push(manifest);
			}
		}
	}
	let users: Vec<String> = manifests
		.iter()
		.filter(|manifest| {
			std::fs::read_to_string(manifest)
				.unwrap()
				.lines()
				.any(|line| line.trim_start().starts_with("rmcp"))
		})
		.map(|manifest| manifest.strip_prefix(&root).unwrap().display().to_string())
		.collect();
	assert_eq!(users, ["crates/veritas-mcp/Cargo.toml"]);
}
