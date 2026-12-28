//! How long one password check takes on this machine, for choosing
//! `Cost::STANDARD`: `cargo run --release -p veritas-vault --example unlock_time`

use std::time::{Duration, Instant};

use veritas_vault::{Cost, Secret, VaultError, create};

fn main() -> Result<(), VaultError> {
	for (mib, passes) in [(64, 3), (128, 3), (192, 3), (256, 2), (256, 3)] {
		let cost = Cost {
			memory_kib: mib * 1024,
			passes,
			lanes: 1,
		};
		let password = Secret::new("a made-up password".to_owned());
		let (header, _) = create(&password, cost)?;
		let mut times: Vec<Duration> = (0..7)
			.map(|_| {
				let start = Instant::now();
				header.open(&password).map(|_| start.elapsed())
			})
			.collect::<Result<_, _>>()?;
		times.sort();
		println!(
			"{mib} MiB, {passes} passes: median {:?}, slowest {:?}",
			times[times.len() / 2],
			times[times.len() - 1]
		);
	}
	Ok(())
}
