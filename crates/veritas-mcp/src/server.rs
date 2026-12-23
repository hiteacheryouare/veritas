//! The MCP side: rmcp calls these for both protocol eras (2026-07-28
//! `server/discover` and legacy `initialize`).

use std::borrow::Cow;
use std::path::PathBuf;
use std::sync::Arc;

use rmcp::model::{
	CallToolRequestParams, CallToolResponse, CallToolResult, ContentBlock, GetPromptRequestParams,
	GetPromptResponse, GetPromptResult, Implementation, ListPromptsResult, ListResourcesResult,
	ListToolsResult, PaginatedRequestParams, Prompt, PromptMessage, ProtocolVersion,
	ReadResourceRequestParams, ReadResourceResponse, ReadResourceResult, Resource,
	ResourceContents, Role, ServerCapabilities, ServerConfig, Tool, ToolAnnotations,
};
use rmcp::service::RequestContext;
use rmcp::{ErrorData, RoleServer, ServerHandler};
use serde_json::{Map, Value};
use veritas_bridge::access::{self, Entry};

use crate::tools;

pub const SNAPSHOT_URI: &str = "veritas://snapshot";
pub const PROMPT: &str = "veritas_proposal";

const INSTRUCTIONS: &str = "Reads one Veritas budget that its owner chose to share. Every answer has asOf. Answers with figures carry redaction and notices: read the notices before the figures, because they say when amounts are rounded, percents or leave items out. To suggest changes, write them as Suggestions (proposal_format) and send them with propose; the person approves or dismisses each change in Veritas. Nothing here changes the budget.";

pub struct Helper {
	pub folder: PathBuf,
	pub budget_id: String,
}

impl Helper {
	fn log(&self, tool: &str, rows: u32) {
		let _ = access::append(
			&self.folder,
			&Entry {
				at: access::now(),
				tool: tool.to_owned(),
				rows,
			},
		);
	}
}

fn tool(definition: tools::Tool) -> Tool {
	let schema = match definition.input {
		Value::Object(map) => map,
		_ => Map::new(),
	};
	let mut tool = Tool::new(definition.name, definition.description, Arc::new(schema));
	tool.annotations = Some(
		ToolAnnotations::new()
			.read_only(definition.read_only)
			.destructive(false)
			.idempotent(definition.read_only)
			.open_world(false),
	);
	tool
}

impl ServerHandler for Helper {
	fn get_info(&self) -> ServerConfig {
		ServerConfig::new(
			ServerCapabilities::builder()
				.enable_tools()
				.enable_resources()
				.enable_prompts()
				.build(),
		)
		.with_server_info(Implementation::new(
			"veritas-mcp",
			env!("CARGO_PKG_VERSION"),
		))
		.with_instructions(INSTRUCTIONS)
	}

	fn supported_protocol_versions(&self) -> Cow<'static, [ProtocolVersion]> {
		Cow::Owned(vec![
			ProtocolVersion::V_2025_11_25,
			ProtocolVersion::V_2026_07_28,
		])
	}

	async fn list_tools(
		&self,
		_request: Option<PaginatedRequestParams>,
		_context: RequestContext<RoleServer>,
	) -> Result<ListToolsResult, ErrorData> {
		Ok(ListToolsResult::with_all_items(
			tools::list().into_iter().map(tool).collect(),
		))
	}

	async fn call_tool(
		&self,
		request: CallToolRequestParams,
		_context: RequestContext<RoleServer>,
	) -> Result<CallToolResponse, ErrorData> {
		if !tools::list().iter().any(|tool| tool.name == request.name) {
			return Err(ErrorData::invalid_params(
				format!("There is no \"{}\" tool.", request.name),
				None,
			));
		}
		let arguments = request.arguments.unwrap_or_default();
		let result = match tools::call(&self.folder, &self.budget_id, &request.name, &arguments) {
			Ok(answer) => {
				self.log(&request.name, answer.rows);
				CallToolResult::structured(answer.value)
			}
			Err(message) => {
				self.log(&request.name, 0);
				CallToolResult::error(vec![ContentBlock::text(message)])
			}
		};
		Ok(result.into())
	}

	async fn list_resources(
		&self,
		_request: Option<PaginatedRequestParams>,
		_context: RequestContext<RoleServer>,
	) -> Result<ListResourcesResult, ErrorData> {
		let mut resource = Resource::new(SNAPSHOT_URI, "snapshot")
			.with_title("Budget snapshot")
			.with_description(
				"The shared budget as a veritas.snapshot JSON, without transaction rows. The transactions tool lists those.",
			);
		resource.mime_type = Some("application/json".to_owned());
		Ok(ListResourcesResult::with_all_items(vec![resource]))
	}

	async fn read_resource(
		&self,
		request: ReadResourceRequestParams,
		_context: RequestContext<RoleServer>,
	) -> Result<ReadResourceResponse, ErrorData> {
		if request.uri != SNAPSHOT_URI {
			return Err(ErrorData::resource_not_found(
				format!("There is no resource at {}.", request.uri),
				None,
			));
		}
		let text = tools::snapshot_text(&self.folder, &self.budget_id)
			.map_err(|message| ErrorData::internal_error(message, None))?;
		self.log("snapshot", 1);
		Ok(ReadResourceResult::new(vec![
			ResourceContents::text(text, SNAPSHOT_URI).with_mime_type("application/json"),
		])
		.into())
	}

	async fn list_prompts(
		&self,
		_request: Option<PaginatedRequestParams>,
		_context: RequestContext<RoleServer>,
	) -> Result<ListPromptsResult, ErrorData> {
		Ok(ListPromptsResult::with_all_items(vec![
			Prompt::new(
				PROMPT,
				Some("How to write Suggestions for this budget."),
				None,
			)
			.with_title("Suggesting changes to a Veritas budget"),
		]))
	}

	async fn get_prompt(
		&self,
		request: GetPromptRequestParams,
		_context: RequestContext<RoleServer>,
	) -> Result<GetPromptResponse, ErrorData> {
		if request.name != PROMPT {
			return Err(ErrorData::invalid_params(
				format!("There is no \"{}\" prompt.", request.name),
				None,
			));
		}
		self.log("proposal_prompt", 1);
		let text = format!(
			"{}\n\nThis budget's id is {}.",
			veritas_bridge::proposal::instructions(),
			self.budget_id
		);
		Ok(GetPromptResult::new(vec![PromptMessage::new_text(Role::User, text)]).into())
	}
}
