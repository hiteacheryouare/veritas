/// Whether a template line in an envelope's note asks for the schedule called
/// `name`. Reads more lines as templates than Actual does, so a doubt counts.
pub fn note_template_names(note: &str, name: &str) -> bool {
	note.lines().any(|line| {
		line.contains("#template")
			&& line.to_lowercase().contains("schedule")
			&& line.contains(name)
	})
}

/// The same for an envelope's stored templates, Actual's `goal_def` JSON.
pub fn stored_template_names(goal_def: &str, name: &str) -> bool {
	let escaped = name.replace('\\', "\\\\").replace('"', "\\\"");
	goal_def.contains("schedule") && (goal_def.contains(name) || goal_def.contains(&escaped))
}
