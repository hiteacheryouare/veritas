#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

//! D87 section 3 and the threat model: the app and the helper share one
//! folder and nothing else beyond the sandbox. No network, no `inherit`.

use std::path::Path;

const SHARED: &str = "/Library/Application Support/Veritas Bridge/";
const SHARED_KEY: &str =
	"com.apple.security.temporary-exception.files.home-relative-path.read-write";
const NO_LIBRARY_VALIDATION: &str = "com.apple.security.cs.disable-library-validation";

fn read(file: &str) -> String {
	std::fs::read_to_string(
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../apps/macos")
			.join(file),
	)
	.unwrap()
}

fn keys(file: &str) -> Vec<String> {
	read(file)
		.lines()
		.filter_map(|line| {
			let line = line.trim();
			line.strip_prefix("<key>")
				.and_then(|rest| rest.strip_suffix("</key>"))
				.map(str::to_owned)
		})
		.collect()
}

fn strings(file: &str) -> Vec<String> {
	read(file)
		.lines()
		.filter_map(|line| {
			line.trim()
				.strip_prefix("<string>")
				.and_then(|rest| rest.strip_suffix("</string>"))
				.map(str::to_owned)
		})
		.collect()
}

#[test]
fn the_app_has_the_sandbox_files_bookmarks_the_shared_folder_and_loads_its_plug_in() {
	assert_eq!(
		keys("Veritas.entitlements"),
		[
			"com.apple.security.app-sandbox",
			"com.apple.security.files.user-selected.read-write",
			"com.apple.security.files.bookmarks.app-scope",
			SHARED_KEY,
			NO_LIBRARY_VALIDATION,
		]
	);
	assert_eq!(strings("Veritas.entitlements"), [SHARED]);
}

#[test]
fn the_helper_has_its_own_sandbox_and_the_shared_folder_only() {
	assert_eq!(
		keys("veritas-mcp.entitlements"),
		["com.apple.security.app-sandbox", SHARED_KEY]
	);
	assert_eq!(strings("veritas-mcp.entitlements"), [SHARED]);
	let folder = SHARED.trim_matches('/');
	let location = include_str!("../src/location.rs");
	assert!(location.contains(&format!("SHARED_FOLDER: &str = \"{folder}\"")));
	let app = include_str!(
		"../../../apps/macos/Packages/VeritasKit/Sources/VeritasKit/Bridge/BridgeModel.swift"
	);
	assert!(app.contains(&format!("sharedFolder = \"{folder}\"")));
}

/// An App Group needs a Team ID, which an ad-hoc build doesn't have, so
/// containermanagerd refuses it and the bridge can't start.
#[test]
fn no_entitlements_file_claims_an_app_group() {
	for file in ["Veritas.entitlements", "veritas-mcp.entitlements"] {
		assert!(
			!keys(file).contains(&"com.apple.security.application-groups".to_owned()),
			"{file}"
		);
	}
}

/// Library validation lets a hardened-runtime process load only code signed
/// with its own Team ID. An ad-hoc build has none, so without the exception
/// PlugIns/VeritasAI.bundle never loads and Apple Intelligence reads as
/// unavailable.
#[test]
fn an_ad_hoc_hardened_app_may_load_its_own_plug_in() {
	let project = read("Veritas.xcodeproj/project.pbxproj");
	let app_configs: Vec<&str> = project
		.split("isa = XCBuildConfiguration;")
		.filter(|config| config.contains("CODE_SIGN_ENTITLEMENTS = Veritas.entitlements;"))
		.collect();
	assert_eq!(app_configs.len(), 2, "Debug and Release");
	for config in app_configs {
		let ad_hoc = config.contains("CODE_SIGN_IDENTITY = \"-\";");
		let hardened = config.contains("ENABLE_HARDENED_RUNTIME = YES;");
		if ad_hoc && hardened {
			assert!(keys("Veritas.entitlements").contains(&NO_LIBRARY_VALIDATION.to_owned()));
		}
	}
	assert!(project.contains("VeritasAI.bundle in Embed PlugIns"));
}
