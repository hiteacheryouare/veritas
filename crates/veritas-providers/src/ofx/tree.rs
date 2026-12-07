//! A minimal reader for the two shapes of OFX: SGML 1.x, where leaf elements
//! have no closing tag, and XML 2.x. Both become the same tree. Elements and
//! text only: attributes are ignored, the five predefined entities and numeric
//! character references are decoded, CDATA is text, and DTDs are refused, so
//! no entity can ever expand into more than it is.

use crate::ImportError;

const MAX_DEPTH: usize = 64;

#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct Node {
	pub name: String,
	pub text: String,
	has_text: bool,
	pub children: Vec<Node>,
}

impl Node {
	fn named(name: &str) -> Node {
		Node {
			name: name.to_ascii_uppercase(),
			..Node::default()
		}
	}

	pub fn child(&self, name: &str) -> Option<&Node> {
		self.children.iter().find(|child| child.name == name)
	}

	/// The trimmed text of the first child called `name`, if it has any.
	pub fn value(&self, name: &str) -> Option<&str> {
		self.child(name)
			.map(|child| child.text.trim())
			.filter(|text| !text.is_empty())
	}
}

struct Builder {
	stack: Vec<Node>,
	sgml: bool,
}

impl Builder {
	fn new(sgml: bool) -> Builder {
		Builder {
			stack: vec![Node::named("#ROOT")],
			sgml,
		}
	}

	fn top_is_leaf_with_text(&self) -> bool {
		self.stack
			.last()
			.is_some_and(|top| top.children.is_empty() && top.has_text)
			&& self.stack.len() > 1
	}

	fn pop(&mut self) {
		if self.stack.len() > 1
			&& let Some(done) = self.stack.pop()
			&& let Some(parent) = self.stack.last_mut()
		{
			parent.children.push(done);
		}
	}

	fn open(&mut self, name: &str) -> Result<(), ImportError> {
		if self.sgml && self.top_is_leaf_with_text() {
			self.pop();
		}
		if self.stack.len() > MAX_DEPTH {
			return Err(ImportError::Malformed(
				"The file nests its tags too deeply to be an OFX file.".to_owned(),
			));
		}
		self.stack.push(Node::named(name));
		Ok(())
	}

	fn text(&mut self, text: &str) {
		if let Some(top) = self.stack.last_mut() {
			top.has_text |= !text.trim().is_empty();
			top.text.push_str(text);
		}
	}

	fn close(&mut self, name: &str) -> Result<(), ImportError> {
		let name = name.to_ascii_uppercase();
		if self.sgml {
			let top_is_other = self.stack.last().is_some_and(|top| top.name != name);
			if top_is_other && self.top_is_leaf_with_text() {
				self.pop();
			}
			let Some(index) = self.stack.iter().rposition(|node| node.name == name) else {
				return Ok(());
			};
			if index == 0 {
				return Ok(());
			}
			while self.stack.len() > index {
				self.pop();
			}
			return Ok(());
		}
		match self.stack.last() {
			Some(top) if top.name == name && self.stack.len() > 1 => {
				self.pop();
				Ok(())
			}
			_ => Err(ImportError::Malformed(format!(
				"The closing tag </{name}> doesn't match an open tag."
			))),
		}
	}

	fn finish(mut self) -> Result<Node, ImportError> {
		if !self.sgml && self.stack.len() > 1 {
			return Err(ImportError::Malformed(
				"The file ends before its tags are closed.".to_owned(),
			));
		}
		while self.stack.len() > 1 {
			self.pop();
		}
		self.stack
			.pop()
			.ok_or_else(|| ImportError::Malformed("The file has no content.".to_owned()))
	}
}

/// The document as a node called `#ROOT` whose children are its top-level elements.
pub(crate) fn parse(text: &str) -> Result<Node, ImportError> {
	let trimmed = text.trim_start();
	let xml = trimmed.starts_with("<?xml") || trimmed.starts_with("<?XML");
	let mut builder = Builder::new(!xml);
	scan(text, &mut builder, xml)?;
	builder.finish()
}

/// The name an opening tag starts with, found without looking past the name,
/// so a file full of `<` that never closes costs one step per `<`.
fn tag_name(body: &str) -> Option<&str> {
	let end = body
		.find(|c: char| !(c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | ':' | '-')))
		.unwrap_or(body.len());
	let name = body.get(..end)?;
	if !valid_name(name) {
		return None;
	}
	let after = body.get(end..).unwrap_or_default();
	let ends_here = after.is_empty()
		|| after.starts_with(|c: char| c.is_whitespace() || c == '>')
		|| after.starts_with("/>");
	ends_here.then_some(name)
}

fn valid_name(name: &str) -> bool {
	let mut chars = name.chars();
	chars
		.next()
		.is_some_and(|c| c.is_ascii_alphabetic() || c == '_')
		&& chars.all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | ':' | '-'))
}

fn scan(input: &str, builder: &mut Builder, xml: bool) -> Result<(), ImportError> {
	let truncated = || ImportError::Malformed("The file ends in the middle of a tag.".to_owned());
	let mut position = 0;
	while position < input.len() {
		let rest = input.get(position..).unwrap_or_default();
		let Some(offset) = rest.find('<') else {
			builder.text(&unescape(rest));
			break;
		};
		if offset > 0 {
			builder.text(&unescape(rest.get(..offset).unwrap_or_default()));
		}
		let tag = rest.get(offset..).unwrap_or_default();
		position += offset;
		if let Some(after) = tag.strip_prefix("<!--") {
			let end = after.find("-->").ok_or_else(truncated)?;
			position += 4 + end + 3;
		} else if let Some(after) = tag.strip_prefix("<![CDATA[") {
			let end = after.find("]]>").ok_or_else(truncated)?;
			builder.text(after.get(..end).unwrap_or_default());
			position += 9 + end + 3;
		} else if let Some(after) = tag.strip_prefix("<?") {
			let end = after.find("?>").ok_or_else(truncated)?;
			position += 2 + end + 2;
		} else if tag.starts_with("<!") {
			if xml {
				return Err(ImportError::Malformed(
					"The file declares a DTD, which Veritas doesn't read.".to_owned(),
				));
			}
			let end = tag.find('>').ok_or_else(truncated)?;
			position += end + 1;
		} else if let Some(after) = tag.strip_prefix("</") {
			let end = after.find('>').ok_or_else(truncated)?;
			let name = after.get(..end).unwrap_or_default().trim();
			if valid_name(name) {
				builder.close(name)?;
			} else if xml {
				return Err(ImportError::Malformed(
					"The file has a closing tag with no name.".to_owned(),
				));
			}
			position += 2 + end + 1;
		} else {
			let body = tag.get(1..).unwrap_or_default();
			let Some(name) = tag_name(body) else {
				if xml {
					return Err(ImportError::Malformed(
						"The file has a tag with no name.".to_owned(),
					));
				}
				builder.text("<");
				position += 1;
				continue;
			};
			let end = tag_end(body, xml).ok_or_else(truncated)?;
			let self_closing = body.get(..end).is_some_and(|inner| inner.ends_with('/'));
			builder.open(name)?;
			if self_closing {
				builder.close(name)?;
			}
			position += 1 + end + 1;
		}
	}
	Ok(())
}

/// Where the tag's `>` is, skipping a `>` inside a quoted attribute in XML.
fn tag_end(body: &str, xml: bool) -> Option<usize> {
	if !xml {
		return body.find('>');
	}
	let mut quote: Option<char> = None;
	for (index, c) in body.char_indices() {
		match (quote, c) {
			(None, '>') => return Some(index),
			(None, '"' | '\'') => quote = Some(c),
			(Some(open), c) if c == open => quote = None,
			_ => {}
		}
	}
	None
}

/// The five predefined entities and numeric references. Anything else, such
/// as the bare `&` in "AT&T" that SGML files carry, stays as written.
fn unescape(text: &str) -> String {
	if !text.contains('&') {
		return text.to_owned();
	}
	let mut out = String::with_capacity(text.len());
	let mut rest = text;
	while let Some(at) = rest.find('&') {
		out.push_str(rest.get(..at).unwrap_or_default());
		let after = rest.get(at + 1..).unwrap_or_default();
		let decoded = after
			.as_bytes()
			.iter()
			.take(11)
			.position(|byte| *byte == b';')
			.and_then(|end| entity(after.get(..end)?).map(|c| (c, end)));
		match decoded {
			Some((c, end)) => {
				out.push(c);
				rest = after.get(end + 1..).unwrap_or_default();
			}
			None => {
				out.push('&');
				rest = after;
			}
		}
	}
	out.push_str(rest);
	out
}

fn entity(name: &str) -> Option<char> {
	match name {
		"amp" => Some('&'),
		"lt" => Some('<'),
		"gt" => Some('>'),
		"quot" => Some('"'),
		"apos" => Some('\''),
		_ => {
			let digits = name.strip_prefix('#')?;
			let code = match digits.strip_prefix(['x', 'X']) {
				Some(hex) => u32::from_str_radix(hex, 16).ok()?,
				None => digits.parse().ok()?,
			};
			Some(char::from_u32(code).unwrap_or('\u{FFFD}'))
		}
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn dump(node: &Node, out: &mut String) {
		for child in &node.children {
			out.push_str(&format!("({}", child.name));
			let text = child.text.trim();
			if !text.is_empty() {
				out.push_str(&format!(" {text:?}"));
			}
			dump(child, out);
			out.push(')');
		}
	}

	fn shape(text: &str) -> String {
		let mut out = String::new();
		dump(&parse(text).unwrap(), &mut out);
		out
	}

	#[test]
	fn sgml_leaves_close_themselves() {
		let text = "<OFX>\n<A>\n<B>one\n<C>two\n</A>\n<D>three\n</OFX>";
		assert_eq!(shape(text), r#"(OFX(A(B "one")(C "two"))(D "three"))"#);
	}

	#[test]
	fn sgml_tolerates_closed_leaves_and_stray_closers() {
		let text = "<OFX><A><B>one</B><C>two</C></A></Z></OFX>";
		assert_eq!(shape(text), r#"(OFX(A(B "one")(C "two")))"#);
	}

	#[test]
	fn xml_and_its_entities() {
		let text = "<?xml version=\"1.0\"?><?OFX OFXHEADER=\"200\"?><OFX><A id='x>y'><B>a &amp; b &lt;&#65;&#x42;&gt; &quot;&apos;</B><C/><D><![CDATA[<raw>]]></D></A><!-- note --></OFX>";
		assert_eq!(shape(text), r#"(OFX(A(B "a & b <AB> \"'")(C)(D "<raw>")))"#);
	}

	#[test]
	fn a_bare_ampersand_and_a_stray_less_than_survive_in_sgml() {
		let text = "<OFX><NAME>AT&T <3 you & me\n</OFX>";
		assert_eq!(shape(text), r#"(OFX(NAME "AT&T <3 you & me"))"#);
	}

	#[test]
	fn xml_must_be_well_formed_and_refuses_dtds() {
		assert!(parse("<?xml version=\"1.0\"?><OFX><A></B></OFX>").is_err());
		assert!(parse("<?xml version=\"1.0\"?><OFX><A>").is_err());
		assert!(parse("<?xml version=\"1.0\"?><!DOCTYPE x [<!ENTITY a \"b\">]><OFX/>").is_err());
		assert!(parse("<?xml version=\"1.0\"?><OFX><A").is_err());
	}

	#[test]
	fn deep_nesting_is_refused_instead_of_overflowing_the_stack() {
		let deep = "<A>".repeat(100_000);
		assert!(parse(&format!("<OFX>{deep}")).is_err());
		let xml = format!("<?xml version=\"1.0\"?>{}", "<A>".repeat(100_000));
		assert!(parse(&xml).is_err());
	}
}
