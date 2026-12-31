use veritas_domain::CoreError;

/// Why a file couldn't become an import plan. Every message is shown to the
/// user as written.
#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum ImportError {
	#[error("The file is empty.")]
	Empty,

	#[error("The file is {megabytes} MB, which is more than we can read.")]
	TooLarge { megabytes: u64 },

	#[error("The file isn't text.")]
	NotText,

	#[error(
		"The file uses the {0} text encoding, which we can't read, so save it as UTF-8 or Windows-1252 and try again."
	)]
	UnsupportedEncoding(String),

	#[error(
		"The file says it's UTF-8, but some of its text isn't, so save it as UTF-8 again and try once more."
	)]
	InvalidUtf8,

	#[error("The file isn't {expected}.")]
	Unrecognized { expected: &'static str },

	#[error("{0}")]
	Unsupported(String),

	#[error("{0}")]
	Malformed(String),
}

impl From<ImportError> for CoreError {
	fn from(error: ImportError) -> Self {
		CoreError::Invalid(error.to_string())
	}
}
