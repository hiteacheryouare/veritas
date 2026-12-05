//! Every logo in the catalog has a bundled file, every bundled file is in the
//! catalog, and PROVENANCE.md names each one.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::collections::BTreeSet;
use std::path::Path;

use veritas_domain::bank_logos;

const FOLDER: &str =
	"../../apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Resources/BankLogos";

#[test]
fn the_catalog_and_the_bundled_files_match_one_to_one() {
	let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join(FOLDER);
	let provenance = std::fs::read_to_string(folder.join("PROVENANCE.md")).unwrap();
	let mut files = BTreeSet::new();
	for entry in std::fs::read_dir(&folder).unwrap() {
		let path = entry.unwrap().path();
		let extension = path.extension().and_then(|e| e.to_str()).unwrap_or("");
		if matches!(extension, "svg" | "png") {
			files.insert(path.file_stem().unwrap().to_str().unwrap().to_owned());
		}
	}
	let catalog: BTreeSet<String> = bank_logos().iter().map(|l| l.id.to_owned()).collect();
	assert_eq!(catalog.len(), bank_logos().len(), "duplicate ids");
	assert_eq!(files, catalog);
	for logo in bank_logos() {
		assert!(
			provenance.contains(&format!("`{}.", logo.id)),
			"{} isn't in PROVENANCE.md",
			logo.id
		);
	}
	assert!(catalog.len() >= 70, "{} logos", catalog.len());
}
