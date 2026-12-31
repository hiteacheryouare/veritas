use proptest::test_runner::{Config, RngSeed};

/// The same cases on every run, so a change can't fail by chance. For new ones,
/// run with `PROPTEST_RNG_SEED=$RANDOM PROPTEST_CASES=10000`.
pub fn same_cases() -> Config {
	let config = Config::default();
	let rng_seed = match config.rng_seed {
		RngSeed::Random => RngSeed::Fixed(293),
		given => given,
	};
	Config { rng_seed, ..config }
}
