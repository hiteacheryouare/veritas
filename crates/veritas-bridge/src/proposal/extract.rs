//! Finding the proposal in what a person pastes: the whole text when it is
//! bare JSON, else the one fenced code block that holds a proposal.

use super::Refusal;

const FENCE: &str = "```";

/// The JSON text of the one proposal in `text`.
pub(super) fn json_block(text: &str) -> Result<&str, Refusal> {
	let trimmed = text.trim();
	if trimmed.starts_with('{') {
		return Ok(trimmed);
	}
	let blocks = fenced_blocks(text);
	let objects: Vec<&str> = blocks
		.iter()
		.map(|block| block.trim())
		.filter(|block| block.starts_with('{'))
		.collect();
	match objects.as_slice() {
		[] => Err(Refusal::NoProposal),
		[one] => Ok(one),
		several => {
			let proposals: Vec<&&str> = several
				.iter()
				.filter(|block| block.contains("\"veritas.proposal\""))
				.collect();
			match proposals.as_slice() {
				[] => Err(Refusal::NoProposal),
				[one] => Ok(one),
				many => Err(Refusal::SeveralProposals(many.len())),
			}
		}
	}
}

/// The bodies of every fenced block. A fence is a line that starts with three
/// backticks, after up to three spaces; the opening one may carry an info
/// string such as `json`. An unclosed block runs to the end of the text.
fn fenced_blocks(text: &str) -> Vec<&str> {
	let mut blocks = Vec::new();
	let mut open: Option<usize> = None;
	let mut offset = 0;
	for line in text.split_inclusive('\n') {
		let start = offset;
		offset += line.len();
		let indent = line.len() - line.trim_start_matches(' ').len();
		let is_fence = indent <= 3 && line[indent..].starts_with(FENCE);
		if !is_fence {
			continue;
		}
		match open {
			None => open = Some(offset),
			Some(body) => {
				let closing_is_bare = line.trim().trim_start_matches('`').is_empty();
				if closing_is_bare {
					blocks.push(&text[body..start]);
					open = None;
				}
			}
		}
	}
	if let Some(body) = open {
		blocks.push(&text[body.min(text.len())..]);
	}
	blocks
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn bare_json_is_the_proposal() {
		assert_eq!(json_block("  {\"a\": 1}\n").unwrap(), "{\"a\": 1}");
	}

	#[test]
	fn one_fenced_block_is_found_in_prose() {
		let text =
			"Here you go:\n\n```json\n{\"format\": \"veritas.proposal\"}\n```\n\nLet me know.";
		assert_eq!(
			json_block(text).unwrap(),
			"{\"format\": \"veritas.proposal\"}"
		);
	}

	#[test]
	fn crlf_and_indented_fences_are_read() {
		let text = "Answer\r\n   ```json\r\n{\"x\": 1}\r\n   ```\r\n";
		assert_eq!(json_block(text).unwrap(), "{\"x\": 1}");
	}

	#[test]
	fn a_block_that_is_not_json_is_skipped() {
		let text = "```\nnot json\n```\n```json\n{\"y\": 2}\n```";
		assert_eq!(json_block(text).unwrap(), "{\"y\": 2}");
	}

	#[test]
	fn several_proposals_are_refused() {
		let block = "```json\n{\"format\": \"veritas.proposal\"}\n```\n";
		let text = format!("{block}{block}");
		assert_eq!(json_block(&text), Err(Refusal::SeveralProposals(2)));
	}

	#[test]
	fn among_several_json_blocks_the_proposal_wins() {
		let text = "```json\n{\"other\": 1}\n```\n```json\n{\"format\": \"veritas.proposal\"}\n```";
		assert_eq!(
			json_block(text).unwrap(),
			"{\"format\": \"veritas.proposal\"}"
		);
	}

	#[test]
	fn no_block_is_no_proposal() {
		assert_eq!(
			json_block("Sure, move 40 to dining."),
			Err(Refusal::NoProposal)
		);
		assert_eq!(json_block(""), Err(Refusal::NoProposal));
	}

	#[test]
	fn an_unclosed_block_runs_to_the_end() {
		assert_eq!(json_block("```json\n{\"z\": 3}\n").unwrap(), "{\"z\": 3}");
	}

	#[test]
	fn a_fence_with_more_backticks_inside_a_block_does_not_close_it_unless_bare() {
		let text = "```json\n{\"a\": \"```x\"}\n```";
		assert_eq!(json_block(text).unwrap(), "{\"a\": \"```x\"}");
	}
}
