//! D87 section 3: `veritas-mcp`, the stdio MCP server an AI app starts to
//! read one Veritas budget and leave proposals in its inbox.

mod location;
mod propose;
mod server;
mod tools;

use std::process::ExitCode;

use rmcp::ServiceExt;

fn main() -> ExitCode {
	let folder_and_id = location::parse(std::env::args().skip(1))
		.and_then(|args| location::folder(&args).map(|folder| (folder, args.budget_id)));
	let (folder, budget_id) = match folder_and_id {
		Ok(found) => found,
		Err(message) => {
			eprintln!("{message}");
			return ExitCode::FAILURE;
		}
	};
	let runtime = match tokio::runtime::Builder::new_current_thread()
		.enable_all()
		.build()
	{
		Ok(runtime) => runtime,
		Err(error) => {
			eprintln!("veritas-mcp couldn't start: {error}");
			return ExitCode::FAILURE;
		}
	};
	let helper = server::Helper { folder, budget_id };
	let served = runtime.block_on(async move {
		let running = match helper.serve(rmcp::transport::stdio()).await {
			Ok(running) => running,
			Err(rmcp::service::ServerInitializeError::ConnectionClosed(_)) => return Ok(()),
			Err(error) => return Err(error.into()),
		};
		running.waiting().await?;
		Ok::<(), Box<dyn std::error::Error>>(())
	});
	match served {
		Ok(()) => ExitCode::SUCCESS,
		Err(error) => {
			eprintln!("veritas-mcp stopped: {error}");
			ExitCode::FAILURE
		}
	}
}
