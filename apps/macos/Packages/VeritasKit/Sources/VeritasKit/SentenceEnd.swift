/// Text at the end of a sentence: with a closing period, unless it already ends in its own mark,
/// as "Acme Inc." or "Why not?" does.
public func endWithPeriod(_ text: String) -> String {
	if let last = text.last, ".?!…".contains(last) { return text }
	return text + "."
}
