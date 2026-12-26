use veritas_ffi::{BudgetPlace, Command, Session, SplitRow};

/// Closing a goal with the whole leftover, or shortfall, in one place.
pub fn close_goal(
	session: &Session,
	today: &str,
	goal_id: &str,
	to: Option<String>,
	move_later: bool,
) -> Command {
	let place = BudgetPlace { category_id: to };
	let balance = session
		.goals(today.to_owned())
		.unwrap()
		.goals
		.into_iter()
		.find(|goal| goal.id == goal_id)
		.unwrap()
		.available;
	let amount = balance.abs();
	let rows = (amount != 0).then(|| SplitRow {
		place: place.clone(),
		amount,
	});
	Command::CloseGoal {
		goal_id: goal_id.to_owned(),
		balance,
		rows: rows.into_iter().collect(),
		move_later_to: move_later.then_some(place),
	}
}
