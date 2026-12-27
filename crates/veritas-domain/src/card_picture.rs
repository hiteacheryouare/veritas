//! A picture someone put on a card (design/components.md, Use a picture).
//! The shell crops it to a JPEG. The core checks the size and drops every
//! segment that isn't needed to draw it, so where and with what a photo was
//! taken never reaches the budget file or an export.

/// The design's crop, at most.
pub const MAX_CARD_PICTURE_WIDTH: u32 = 1284;
pub const MAX_CARD_PICTURE_HEIGHT: u32 = 810;
pub const MAX_CARD_PICTURE_BYTES: usize = 400 * 1024;

const START: u8 = 0xD8;
const END: u8 = 0xD9;
const SCAN: u8 = 0xDA;
const COMMENT: u8 = 0xFE;
/// JFIF, a color profile and Adobe's color transform change how the picture
/// is drawn. Every other application segment only describes it.
const DRAWING_SEGMENTS: [u8; 3] = [0xE0, 0xE2, 0xEE];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CardPictureProblem {
	NotAJpeg,
	TooManyBytes,
	TooManyPixels,
}

/// `bytes` with everything but the picture taken out.
pub fn clean_card_picture(bytes: &[u8]) -> Result<Vec<u8>, CardPictureProblem> {
	let cleaned = cleaned(bytes)?;
	if cleaned.len() > MAX_CARD_PICTURE_BYTES {
		return Err(CardPictureProblem::TooManyBytes);
	}
	Ok(cleaned)
}

fn cleaned(bytes: &[u8]) -> Result<Vec<u8>, CardPictureProblem> {
	const BROKEN: CardPictureProblem = CardPictureProblem::NotAJpeg;
	if bytes.get(..2) != Some(&[0xFF, START]) {
		return Err(BROKEN);
	}
	let mut out = vec![0xFF, START];
	let mut at = 2;
	let mut sized = false;
	loop {
		if bytes.get(at) != Some(&0xFF) {
			return Err(BROKEN);
		}
		while bytes.get(at + 1) == Some(&0xFF) {
			at += 1;
		}
		let marker = *bytes.get(at + 1).ok_or(BROKEN)?;
		if marker == END {
			out.extend([0xFF, END]);
			return if sized { Ok(out) } else { Err(BROKEN) };
		}
		let length = bytes
			.get(at + 2..at + 4)
			.map(|pair| usize::from(pair[0]) << 8 | usize::from(pair[1]))
			.filter(|length| *length >= 2)
			.ok_or(BROKEN)?;
		let segment = bytes.get(at..at + 2 + length).ok_or(BROKEN)?;
		at += segment.len();
		if is_frame(marker) {
			let side = |from: usize| {
				segment
					.get(from..from + 2)
					.map(|pair| u32::from(pair[0]) << 8 | u32::from(pair[1]))
					.filter(|side| *side > 0)
					.ok_or(BROKEN)
			};
			let (height, width) = (side(5)?, side(7)?);
			if width > MAX_CARD_PICTURE_WIDTH || height > MAX_CARD_PICTURE_HEIGHT {
				return Err(CardPictureProblem::TooManyPixels);
			}
			sized = true;
		}
		let describes = marker == COMMENT
			|| ((0xE0..=0xEF).contains(&marker) && !DRAWING_SEGMENTS.contains(&marker));
		if !describes {
			out.extend(segment);
		}
		if marker == SCAN {
			let data = bytes.get(at..).ok_or(BROKEN)?;
			let length = scan_length(data).ok_or(BROKEN)?;
			out.extend(&data[..length]);
			at += length;
		}
	}
}

/// Start of frame, baseline to progressive. C4, C8 and CC are tables.
fn is_frame(marker: u8) -> bool {
	(0xC0..=0xCF).contains(&marker) && !matches!(marker, 0xC4 | 0xC8 | 0xCC)
}

/// The compressed data up to the next marker. Inside it, `FF 00` is a data
/// byte and `FF D0` to `FF D7` are restart marks.
fn scan_length(data: &[u8]) -> Option<usize> {
	data.windows(2)
		.position(|pair| pair[0] == 0xFF && !matches!(pair[1], 0x00 | 0xD0..=0xD7 | 0xFF))
}

#[cfg(test)]
mod tests {
	use super::*;

	fn segment(marker: u8, body: &[u8]) -> Vec<u8> {
		let length = u16::try_from(body.len() + 2).unwrap().to_be_bytes();
		[&[0xFF, marker], &length[..], body].concat()
	}

	fn jpeg(width: u16, height: u16, extra: &[Vec<u8>]) -> Vec<u8> {
		let mut frame = vec![8];
		frame.extend(height.to_be_bytes());
		frame.extend(width.to_be_bytes());
		frame.extend([1, 1, 0x11, 0]);
		let mut out = vec![0xFF, START];
		out.extend(segment(0xE0, b"JFIF\0"));
		out.extend(extra.concat());
		out.extend(segment(0xC0, &frame));
		out.extend(segment(SCAN, &[1, 1, 0, 0, 63, 0]));
		out.extend([0x12, 0xFF, 0x00, 0x34, 0xFF, 0xD0, 0x56]);
		out.extend([0xFF, END]);
		out
	}

	#[test]
	fn a_plain_picture_is_kept_byte_for_byte() {
		let picture = jpeg(1284, 810, &[]);
		assert_eq!(clean_card_picture(&picture).unwrap(), picture);
	}

	#[test]
	fn where_and_how_it_was_taken_is_dropped() {
		let picture = jpeg(
			600,
			380,
			&[
				segment(0xE1, b"Exif\0\0GPS 41.5"),
				segment(COMMENT, b"taken at home"),
				segment(0xED, b"Photoshop"),
			],
		);
		let mut trailing = picture.clone();
		trailing.extend(b"appended video");
		for bytes in [picture, trailing] {
			assert_eq!(clean_card_picture(&bytes).unwrap(), jpeg(600, 380, &[]));
		}
	}

	#[test]
	fn too_large_or_not_a_jpeg_is_refused() {
		use CardPictureProblem::{NotAJpeg, TooManyBytes, TooManyPixels};
		assert_eq!(
			clean_card_picture(&jpeg(1285, 810, &[])),
			Err(TooManyPixels)
		);
		assert_eq!(
			clean_card_picture(&jpeg(1284, 811, &[])),
			Err(TooManyPixels)
		);
		assert_eq!(clean_card_picture(b"\x89PNG"), Err(NotAJpeg));
		assert_eq!(clean_card_picture(&[]), Err(NotAJpeg));
		let picture = jpeg(600, 380, &[]);
		for cut in 0..picture.len() {
			assert_eq!(
				clean_card_picture(&picture[..cut]),
				Err(NotAJpeg),
				"cut at {cut}"
			);
		}
		let profile = vec![segment(0xE2, &[0; 60_000]); 7];
		assert_eq!(
			clean_card_picture(&jpeg(600, 380, &profile)),
			Err(TooManyBytes)
		);
	}
}
