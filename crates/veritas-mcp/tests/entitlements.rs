#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

//! D87 section 3 and the threat model: the app and the helper share one App
//! Group and nothing else beyond the sandbox. No network, no `inherit`.

use std::path::Path;

const GROUP: &str = "app.veritas";

fn keys(file: &str) -> Vec<String> {
	let text = std::fs::read_to_string(
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../apps/macos")
			.join(file),
	)
	.unwrap();
	text.lines()
		.filter_map(|line| {
			let line = line.trim();
			line.strip_prefix("<key>")
				.and_then(|rest| rest.strip_suffix("</key>"))
				.map(str::to_owned)
		})
		.collect()
}

fn groups(file: &str) -> Vec<String> {
	let text = std::fs::read_to_string(
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../apps/macos")
			.join(file),
	)
	.unwrap();
	text.lines()
		.filter_map(|line| {
			line.trim()
				.strip_prefix("<string>")
				.and_then(|rest| rest.strip_suffix("</string>"))
				.map(str::to_owned)
		})
		.collect()
}

#[test]
fn the_app_has_the_sandbox_files_bookmarks_and_the_group() {
	assert_eq!(
		keys("Veritas.entitlements"),
		[
			"com.apple.security.app-sandbox",
			"com.apple.security.files.user-selected.read-write",
			"com.apple.security.files.bookmarks.app-scope",
			"com.apple.security.application-groups",
		]
	);
	assert_eq!(groups("Veritas.entitlements"), [GROUP]);
}

#[test]
fn the_helper_has_its_own_sandbox_and_the_group_only() {
	assert_eq!(
		keys("veritas-mcp.entitlements"),
		[
			"com.apple.security.app-sandbox",
			"com.apple.security.application-groups",
		]
	);
	assert_eq!(groups("veritas-mcp.entitlements"), [GROUP]);
	let location = include_str!("../src/location.rs");
	assert!(location.contains(&format!("\"{GROUP}\"")));
	let app = include_str!(
		"../../../apps/macos/Packages/VeritasKit/Sources/VeritasKit/Bridge/BridgeModel.swift"
	);
	assert!(app.contains(&format!("appGroup = \"{GROUP}\"")));
}
