use veritas_session::UndoName;

use crate::{Command, FfiError, guard};

/// v28. What the Edit menu calls `command`'s undo step, "Set Budget" for
/// "Undo Set Budget". `SessionState.undoName` names the step on the stack;
/// this names one before it runs, for a shell without the core's stack.
#[uniffi::export]
pub fn undo_name(command: Command) -> Result<String, FfiError> {
	guard(|| Ok(command.undo_kind().title().to_owned()))
}

impl Command {
	#[deny(clippy::wildcard_enum_match_arm)]
	pub(crate) fn undo_kind(&self) -> UndoName {
		match self {
			Command::SetBudget { .. } => UndoName::SetBudget,
			Command::MoveBudget { .. } => UndoName::MoveBudget,
			Command::CoverOverspending { .. } => UndoName::CoverOverspending,
			Command::HoldForNextMonth { .. } => UndoName::HoldForNextMonth,
			Command::ResetHold { .. } => UndoName::ResetHold,
			Command::AssignToUnderfunded { .. } => UndoName::AssignToUnderfunded,
			Command::FundGoalsMonthly { .. } => UndoName::FundGoals,
			Command::SetCarryover { .. } => UndoName::RollOverOverspending,
			Command::SetCategoryNote { .. } | Command::SetAccountNote { .. } => UndoName::EditNote,
			Command::ApplySuggestions { .. } => UndoName::ApplySuggestions,

			Command::CreateCategory { .. } | Command::CreateKindCategory { .. } => {
				UndoName::AddEnvelope
			}
			Command::RenameCategory { .. } => UndoName::RenameEnvelope,
			Command::MoveCategory { .. } => UndoName::MoveEnvelope,
			Command::SetCategoryHidden { hidden: true, .. } => UndoName::HideEnvelope,
			Command::SetCategoryHidden { hidden: false, .. }
			| Command::ReviveKindCategory { .. } => UndoName::ShowEnvelope,
			Command::ArchiveCategory { .. } => UndoName::ArchiveEnvelope,
			Command::DeleteCategory { .. } => UndoName::DeleteEnvelope,
			Command::DeleteCategoryMovingHistory { .. } => UndoName::DeleteAndMoveHistory,
			Command::SetCategoryKind { .. } => UndoName::ChangeKind,
			Command::SetCategoryEmoji { .. } => UndoName::ChangeEmoji,
			Command::CreateCategoryGroup { .. } => UndoName::AddGroup,
			Command::RenameCategoryGroup { .. } => UndoName::RenameGroup,
			Command::MoveCategoryGroup { .. } => UndoName::MoveGroup,
			Command::SetCategoryGroupHidden { hidden: true, .. } => UndoName::HideGroup,
			Command::SetCategoryGroupHidden { hidden: false, .. } => UndoName::ShowGroup,

			Command::CreateGoal { .. } => UndoName::CreateGoal,
			Command::CloseGoal { .. } => UndoName::CloseGoal,
			Command::ReopenGoal { .. } => UndoName::ReopenGoal,
			Command::DismissGoalActivity { .. } => UndoName::DismissNotice,
			Command::RetargetGoal { .. } => UndoName::ChangeTarget,
			Command::SetGoalIcon { .. } => UndoName::ChangeIcon,

			Command::CreateAccount { .. } => UndoName::AddAccount,
			Command::RenameAccount { .. } => UndoName::RenameAccount,
			Command::MoveAccount { .. } => UndoName::MoveAccount,
			Command::SetAccountOffBudget {
				off_budget: true, ..
			} => UndoName::MoveOffBudget,
			Command::SetAccountOffBudget {
				off_budget: false, ..
			} => UndoName::MoveOnBudget,
			Command::SetAccountGroup { .. } => UndoName::ChangeAccountGroup,
			Command::CreateAccountGroup { .. } => UndoName::AddAccountGroup,
			Command::RenameAccountGroup { .. } => UndoName::RenameAccountGroup,
			Command::MoveAccountGroup { .. } => UndoName::MoveAccountGroup,
			Command::DeleteAccountGroup { .. } => UndoName::DeleteAccountGroup,
			Command::SetAccountIdentity { .. } => UndoName::ChangePicture,
			Command::CloseAccount { .. } => UndoName::CloseAccount,
			Command::ReopenAccount { .. } => UndoName::ReopenAccount,
			Command::SetLoanTerms { .. } => UndoName::EditLoanDetails,
			Command::RecordLoanPayment { .. } => UndoName::RecordLoanPayment,

			Command::AddTransaction { .. } => UndoName::AddTransaction,
			Command::EditTransaction { .. } => UndoName::EditTransaction,
			Command::SaveTransactionWithEnvelope {
				transaction_id: None,
				..
			} => UndoName::AddTransaction,
			Command::SaveTransactionWithEnvelope {
				transaction_id: Some(_),
				..
			} => UndoName::EditTransaction,
			Command::DeleteTransaction { .. } => UndoName::DeleteTransaction,
			Command::DuplicateTransaction { .. } => UndoName::DuplicateTransaction,
			Command::SetCleared { cleared: true, .. } => UndoName::MarkCleared,
			Command::SetCleared { cleared: false, .. } => UndoName::MarkUncleared,
			Command::UnlockReconciled { .. } => UndoName::UnlockTransaction,
			Command::AddReconcileAdjustment { .. } => UndoName::AddAdjustment,
			Command::FinishReconcile { .. } => UndoName::FinishReconciling,

			Command::RenamePayee { .. } => UndoName::RenamePayee,
			Command::MergePayees { .. } => UndoName::MergePayees,
			Command::SetPayeeFavorite { favorite: true, .. } => UndoName::FavoritePayee,
			Command::SetPayeeFavorite {
				favorite: false, ..
			} => UndoName::UnfavoritePayee,
			Command::SetPayeeLearnCategories { learn: true, .. } => UndoName::LearnEnvelope,
			Command::SetPayeeLearnCategories { learn: false, .. } => UndoName::StopLearningEnvelope,

			Command::CreateBill { .. } => UndoName::AddBill,
			Command::EditBill { .. } => UndoName::EditBill,
			Command::PauseBill { .. } => UndoName::PauseBill,
			Command::EndBill { .. } => UndoName::EndBill,
			Command::ResumeBill { .. } => UndoName::ResumeBill,
			Command::PayBill { .. } => UndoName::MarkPaid,
			Command::SkipBill { .. } => UndoName::SkipBill,
			Command::PostBillNow { .. } => UndoName::PostBill,

			Command::CreateRule { .. } => UndoName::AddRule,
			Command::EditRule { .. } => UndoName::EditRule,
			Command::DeleteRule { .. } => UndoName::DeleteRule,
			Command::ApplyRule { .. } => UndoName::ApplyRule,

			Command::CreateCustomReport { .. } => UndoName::CreateReport,
			Command::SaveCustomReport { .. } => UndoName::SaveReport,
			Command::AddWidget { .. } => UndoName::AddWidget,
			Command::PlaceWidget { .. } => UndoName::MoveWidget,
			Command::RemoveWidget { .. } => UndoName::RemoveWidget,
			Command::SetWidgetConfig { .. } => UndoName::ConfigureWidget,
			Command::CreateDashboard { .. } => UndoName::CreateDashboard,
			Command::RenameDashboard { .. } => UndoName::RenameDashboard,
			Command::DeleteDashboard { .. } => UndoName::DeleteDashboard,

			Command::SetEntityName { .. } => UndoName::ChangeStatementName,
			Command::SetCategoryTaxBucket { .. } => UndoName::ChangeTaxBucket,
			Command::SetTaxTag { .. } => UndoName::ChangeTaxTag,

			Command::CreateScenario { .. } => UndoName::AddWhatIf,
			Command::RenameScenario { .. } => UndoName::RenameWhatIf,
			Command::DeleteScenario { .. } => UndoName::DeleteWhatIf,
			Command::AddScenarioEvent { .. } => UndoName::AddEvent,
			Command::EditScenarioEvent { .. } => UndoName::EditEvent,
			Command::RemoveScenarioEvent { .. } => UndoName::RemoveEvent,
		}
	}
}

#[cfg(test)]
mod tests {
	use super::undo_name;
	use crate::test_support::imported;
	use crate::{Command, SessionState};

	fn names(state: &SessionState) -> (Option<&str>, Option<&str>) {
		(state.undo_name.as_deref(), state.redo_name.as_deref())
	}

	fn live_ids(core: &crate::session::Core<veritas_store::Store>) -> (String, String) {
		core.call(|session| {
			let data = session.data()?;
			let account = data.accounts.values().find(|account| !account.tombstone);
			let category = data
				.categories
				.values()
				.find(|category| !category.tombstone && !category.is_income);
			Ok((
				account
					.map(|account| account.id.to_string())
					.unwrap_or_default(),
				category
					.map(|category| category.id.to_string())
					.unwrap_or_default(),
			))
		})
		.unwrap()
	}

	#[test]
	fn the_shell_reads_what_undo_and_redo_will_do() {
		let (_scratch, core) = imported("small");
		let (account, category) = live_ids(&core);
		assert_eq!(names(&core.state().unwrap()), (None, None));

		core.perform(Command::RenameAccount {
			account_id: account,
			name: "Everyday".to_owned(),
		})
		.unwrap();
		core.perform(Command::SetCategoryNote {
			category_id: category,
			text: "Weekly shop".to_owned(),
		})
		.unwrap();
		assert_eq!(names(&core.state().unwrap()), (Some("Edit Note"), None));

		core.undo().unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(Some("Rename Account"), Some("Edit Note"))
		);
		core.undo().unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(None, Some("Rename Account"))
		);
		core.redo().unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(Some("Rename Account"), Some("Edit Note"))
		);
	}

	#[test]
	fn a_refused_command_names_nothing() {
		let (_scratch, core) = imported("small");
		assert!(
			core.perform(Command::RenameAccount {
				account_id: "no-such-account".to_owned(),
				name: "Anything".to_owned(),
			})
			.is_err()
		);
		assert_eq!(names(&core.state().unwrap()), (None, None));
	}

	#[test]
	fn a_toggle_is_named_for_the_way_it_went() {
		let name = |command| undo_name(command).unwrap();
		let hidden = |hidden| Command::SetCategoryHidden {
			category_id: "c".to_owned(),
			hidden,
		};
		assert_eq!(name(hidden(true)), "Hide Envelope");
		assert_eq!(name(hidden(false)), "Show Envelope");
		let cleared = |cleared| Command::SetCleared {
			transaction_ids: vec!["t".to_owned()],
			cleared,
		};
		assert_eq!(name(cleared(true)), "Mark Cleared");
		assert_eq!(name(cleared(false)), "Mark Uncleared");
		let off_budget = |off_budget| Command::SetAccountOffBudget {
			account_id: "a".to_owned(),
			off_budget,
		};
		assert_eq!(name(off_budget(true)), "Move Off Budget");
		assert_eq!(name(off_budget(false)), "Move On Budget");
	}

	#[test]
	fn the_budget_screens_actions_are_named_as_the_buttons_read() {
		let month = crate::Month {
			year: 2026,
			month: 11,
		};
		let cases = [
			(
				Command::SetBudget {
					month,
					category_id: "c".to_owned(),
					amount: 5_000,
				},
				"Set Budget",
			),
			(
				Command::MoveBudget {
					month,
					amount: 5_000,
					from_category_id: None,
					to_category_id: Some("c".to_owned()),
				},
				"Move Budget",
			),
			(
				Command::CoverOverspending {
					month,
					category_id: "c".to_owned(),
					from_category_id: None,
					amount: None,
				},
				"Cover Overspending",
			),
			(
				Command::HoldForNextMonth {
					month,
					amount: 5_000,
				},
				"Hold for Next Month",
			),
			(Command::ResetHold { month }, "Reset Hold"),
			(
				Command::AssignToUnderfunded { month },
				"Assign to Underfunded",
			),
			(Command::FundGoalsMonthly { month }, "Fund Goals"),
		];
		for (command, title) in cases {
			assert_eq!(undo_name(command).unwrap(), title);
		}
	}
}
