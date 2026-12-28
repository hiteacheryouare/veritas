use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};

/// A hash that takes an id eight bytes at a time and mixes each word in with
/// a folded 64-by-64-bit multiply, so every input bit reaches every output
/// bit. An [`IdMap`] is keyed by ids from the budget itself, and std's
/// SipHash costs more than the lookups it saves. Ids that share a prefix
/// and suffix around a counter still hash apart.
pub struct IdHasher(u64);

impl Default for IdHasher {
	fn default() -> Self {
		IdHasher(0x243f_6a88_85a3_08d3)
	}
}

impl Hasher for IdHasher {
	fn finish(&self) -> u64 {
		self.0
	}

	fn write(&mut self, bytes: &[u8]) {
		let (words, tail) = bytes.as_chunks::<8>();
		for &word in words {
			self.add(u64::from_le_bytes(word));
		}
		self.add(
			tail.iter()
				.fold(0, |word, &byte| (word << 8) | u64::from(byte)),
		);
	}

	fn write_u8(&mut self, byte: u8) {
		self.add(u64::from(byte));
	}
}

impl IdHasher {
	fn add(&mut self, word: u64) {
		let product = u128::from(self.0 ^ word) * u128::from(0x9e37_79b9_7f4a_7c15_u64);
		self.0 = (product as u64) ^ ((product >> 64) as u64);
	}
}

pub type IdMap<K, V> = HashMap<K, V, BuildHasherDefault<IdHasher>>;

#[cfg(test)]
mod tests {
	use std::collections::BTreeSet;
	use std::hash::BuildHasher;

	use super::*;
	use crate::TransactionId;

	#[test]
	fn ids_that_share_a_prefix_and_suffix_hash_apart() {
		let ids: Vec<TransactionId> = (0..5_000)
			.map(|n| TransactionId::new(format!("acme-bank-import-{n:08}-transfer")))
			.collect();
		let hashes: BTreeSet<u64> = ids
			.iter()
			.map(|id| BuildHasherDefault::<IdHasher>::default().hash_one(id))
			.collect();
		assert_eq!(hashes.len(), ids.len());
	}
}
