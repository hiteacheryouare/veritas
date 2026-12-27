/// Something that must not outlive its use: a typed password, a key, or a
/// card's number or PIN. It has no `Debug`, `Clone` or serialization, so it
/// can't reach a log or a file by accident, and it is wiped when dropped.
pub struct Secret(Vec<u8>);

impl Secret {
	pub fn new(text: String) -> Self {
		Secret(text.into_bytes())
	}

	pub(crate) fn from_bytes(bytes: Vec<u8>) -> Self {
		Secret(bytes)
	}

	pub(crate) fn bytes(&self) -> &[u8] {
		&self.0
	}

	pub(crate) fn bytes_mut(&mut self) -> &mut [u8] {
		&mut self.0
	}

	pub fn is_empty(&self) -> bool {
		self.0.is_empty()
	}

	/// The text, for the one place that shows it.
	pub fn expose(&self) -> &str {
		std::str::from_utf8(&self.0).unwrap_or_default()
	}
}

impl Drop for Secret {
	fn drop(&mut self) {
		wipe(&mut self.0);
	}
}

/// Every wipe goes through here. `black_box` keeps the compiler from dropping
/// writes to memory that is about to be freed.
pub(crate) fn wipe<T: Default + Copy>(memory: &mut [T]) {
	memory.fill(T::default());
	std::hint::black_box(memory);
}
