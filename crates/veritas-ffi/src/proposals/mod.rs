//! D87 phase 2: Veritas Proposals an outside AI wrote, imported by paste or
//! file, reviewed change by change, and applied only on a click.

/// v62. The prompt that teaches an AI the Veritas Proposal format, the text
/// of docs/ai/veritas-proposal.md.
#[uniffi::export]
pub fn proposal_instructions() -> String {
	veritas_bridge::proposal::instructions()
}
