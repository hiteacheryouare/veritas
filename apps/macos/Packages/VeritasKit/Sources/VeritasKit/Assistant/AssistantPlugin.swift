import Foundation
import os
import Synchronization
import VeritasAIBridge
import VeritasCore

/// The AI plug-in, PlugIns/VeritasAI.bundle. It is the only code that links
/// FoundationModels, and it loads the first time `load()` is called, which is
/// only once the AI setting is on or the user turns it on (§10 D5).
public final class AssistantPlugin: Sendable {
	public static let shared = AssistantPlugin(url: Bundle.main.builtInPlugInsURL?.appending(path: "VeritasAI.bundle"))

	/// A bundle, or a dynamic library such as SwiftPM's `libVeritasAIPlugin.dylib`.
	public let url: URL?
	private let entry: Mutex<Loaded?>

	private struct Loaded: @unchecked Sendable {
		let entry: (any AIPluginEntry)?
	}

	public init(url: URL?) {
		self.url = url
		entry = Mutex(nil)
	}

	/// A plug-in already in this process, for tests.
	init(loaded: any AIPluginEntry) {
		url = nil
		entry = Mutex(Loaded(entry: loaded))
	}

	/// Nil when the app was built without the plug-in or it wouldn't load.
	public func load() -> (any AIPluginEntry)? {
		entry.withLock { loaded in
			if let loaded { return loaded.entry }
			let made = url.flatMap(Self.principal).flatMap { ($0 as? NSObject.Type)?.init() as? any AIPluginEntry }
			loaded = Loaded(entry: made)
			return made
		}
	}

	private static let log = Logger(subsystem: "app.veritas.Veritas", category: "assistant")

	private static func principal(at url: URL) -> AnyClass? {
		if url.pathExtension == "dylib" {
			guard dlopen(url.path(percentEncoded: false), RTLD_NOW | RTLD_LOCAL) != nil else {
				log.error("The AI plug-in didn't load: \(String(cString: dlerror()), privacy: .public)")
				return nil
			}
			return NSClassFromString("VeritasAIPlugin")
		}
		guard let bundle = Bundle(url: url) else {
			log.error("There's no AI plug-in at \(url.path(percentEncoded: false), privacy: .public)")
			return nil
		}
		do {
			try bundle.loadAndReturnError()
		} catch {
			log.error("The AI plug-in didn't load: \(error.localizedDescription, privacy: .public)")
			return nil
		}
		return bundle.principalClass
	}
}

/// Asks the on-device model through the plug-in, loading it the first time.
public struct PluginAvailability: AssistantAvailabilityChecking {
	private let plugin: AssistantPlugin

	public init(plugin: AssistantPlugin = .shared) {
		self.plugin = plugin
	}

	public var availability: AssistantAvailability {
		guard let entry = plugin.load() else { return .unavailable(.pluginDidNotLoad) }
		return switch AIPluginAvailability(rawValue: entry.availability) {
		case .available: .available
		case .deviceNotEligible: .unavailable(.deviceNotEligible)
		case .appleIntelligenceNotEnabled: .unavailable(.appleIntelligenceNotEnabled)
		case .modelNotReady: .unavailable(.modelNotReady)
		case .unknown, nil: .unavailable(.unknown)
		}
	}
}

/// The on-device model through the plug-in, reading the budget only with the
/// read-only tools. Nothing leaves the Mac.
@MainActor
public final class PluginAssistant: AssistantAnswering {
	private let context: AssistantContext
	private let plugin: AssistantPlugin
	private let asked = AskedQuestion()
	private let caveats = CaveatSwitch()
	private let calls = ToolLog()
	private let repeats = RepeatGuard()
	private var conversation: Conversation?

	private struct Conversation: @unchecked Sendable {
		let model: any AIPluginConversation
	}

	public init(context: AssistantContext, plugin: AssistantPlugin = .shared) {
		self.context = context
		self.plugin = plugin
	}

	public func reset() {
		conversation?.model.reset()
		repeats.forget()
	}

	public func answer(_ question: String) -> AsyncThrowingStream<String, any Error> {
		let conversation = conversation ?? makeConversation()
		self.conversation = conversation
		let asked = asked
		let context = context
		let calls = calls
		let repeats = repeats
		caveats.set(caveatIntent(question: question))
		return AsyncThrowingStream { continuation in
			guard let conversation else {
				continuation.finish(throwing: AssistantFailure(message: Self.unavailable))
				return
			}
			// AI-6.17: a refused question's answer is the hint itself. Ending
			// the stream also stops the model.
			asked.ask(question) { hint in
				continuation.yield(hint)
				continuation.finish()
			}
			let running = RunningAnswer()
			let task = Task {
				do {
					if let direct = try await AssistantDirect.answer(question, context: context) {
						try Task.checkCancellation()
						continuation.yield(repeats.shown(direct, for: question, grounded: true))
						continuation.finish()
						return
					}
					guard let prompt = try await Self.prompt(for: question, context: context) else {
						continuation.yield(AssistantOverflow.line)
						continuation.finish()
						return
					}
					try Task.checkCancellation()
					calls.clear()
					let hasBlock = prompt != question
					let latest = Latest()
					running.set(conversation.model.respond(to: prompt) { partial in
						latest.set(partial)
						continuation.yield(partial)
					} finished: { failure in
						if failure == nil, let answer = latest.text {
							let grounded = hasBlock || calls.names.contains { $0 != WhatMoNeeAnswersTool().name }
							let shown = repeats.shown(answer, for: question, grounded: grounded)
							if shown != answer { continuation.yield(shown) }
						}
						continuation.finish(throwing: failure.map { AssistantFailure(message: $0) })
					})
				} catch is CancellationError {
					continuation.finish()
				} catch {
					continuation.finish(throwing: AssistantFailure(message: ErrorPresentation.coreMessage(error)))
				}
			}
			continuation.onTermination = { _ in
				task.cancel()
				running.cancel()
			}
		}
	}

	/// AI-14.4: an advice question carries the figures block ahead of it, and
	/// so does one that asks how the figures are worked out (AI-11.7 item 4),
	/// which also gets the block's caveat lines. Nil when the figures
	/// overflow, so the answer is the AI-1.7 line and the model isn't called.
	static func prompt(for question: String, context: AssistantContext) async throws -> String? {
		let asksCaveats = caveatIntent(question: question)
		guard adviceIntent(question: question) || asksCaveats else { return question }
		do {
			let figures = try await context.queries.adviceFigures(today: context.today)
			return AdviceBlock.prompt(AdviceBlock.text(figures, format: context.format, withCaveats: asksCaveats), question: question)
		} catch FfiError.Overflow {
			return nil
		}
	}

	static let unavailable = "Mo Nee can't reach Apple Intelligence right now."

	private func makeConversation() -> Conversation? {
		guard let entry = plugin.load() else { return nil }
		let tools = PeriodGuardedTool.guarding(AssistantTools.all(context, caveats: caveats), asked: asked, queries: context.queries)
		let model = entry.conversation(
			instructions: AssistantPrompt.instructions(today: context.today),
			tools: tools.map(Self.description),
			reader: ToolReader(tools, log: calls)
		)
		return Conversation(model: model)
	}

	static func description(_ tool: any AssistantTool) -> [String: Any] {
		[
			AIPluginTool.name: tool.name,
			AIPluginTool.description: tool.description,
			AIPluginTool.arguments: tool.arguments.map { argument -> [String: Any] in
				var described: [String: Any] = [AIPluginTool.name: argument.name, AIPluginTool.description: argument.description]
				switch argument.kind {
				case .text:
					described[AIPluginTool.type] = AIPluginTool.text
				case .integer(let range):
					described[AIPluginTool.type] = AIPluginTool.integer
					described[AIPluginTool.minimum] = range.lowerBound
					described[AIPluginTool.maximum] = range.upperBound
				}
				return described
			}
		]
	}
}

/// The model's progress for the answer in flight, once it has started.
private final class RunningAnswer: @unchecked Sendable {
	private let progress = Mutex<(Progress?, cancelled: Bool)>((nil, false))

	func set(_ started: Progress) {
		let cancelled = progress.withLock { state in
			state.0 = started
			return state.cancelled
		}
		if cancelled { started.cancel() }
	}

	func cancel() {
		let started = progress.withLock { state in
			state.cancelled = true
			return state.0
		}
		started?.cancel()
	}
}

/// Runs a tool the model asked for, by name, with the arguments it filled in.
final class ToolReader: NSObject, AIPluginReader, Sendable {
	private let tools: [String: any AssistantTool]
	private let log: ToolLog

	init(_ tools: [any AssistantTool], log: ToolLog = ToolLog()) {
		self.tools = Dictionary(tools.map { ($0.name, $0) }) { first, _ in first }
		self.log = log
	}

	func read(tool name: String, arguments: [String: Any], reply: @escaping @Sendable (String?, String?) -> Void) {
		log.add(name)
		guard let tool = tools[name] else {
			reply(nil, "There's no \(name) tool.")
			return
		}
		let input = Self.input(arguments, for: tool)
		Task {
			do {
				reply(try await tool.run(input), nil)
			} catch {
				reply(nil, ErrorPresentation.coreMessage(error))
			}
		}
	}

	static func input(_ arguments: [String: Any], for tool: any AssistantTool) -> AssistantToolInput {
		var values: [String: AssistantToolInput.Value] = [:]
		for argument in tool.arguments {
			switch argument.kind {
			case .text: values[argument.name] = (arguments[argument.name] as? String).map { .text($0) }
			case .integer(let range): values[argument.name] = (arguments[argument.name] as? Int).flatMap { range.contains($0) ? .integer($0) : nil }
			}
		}
		return AssistantToolInput(values)
	}
}

/// The tools the model called for the answer in flight.
final class ToolLog: Sendable {
	private let called = Mutex<[String]>([])

	var names: [String] { called.withLock { $0 } }

	func add(_ name: String) {
		called.withLock { $0.append(name) }
	}

	func clear() {
		called.withLock { $0 = [] }
	}
}

/// The model's answer so far.
private final class Latest: Sendable {
	private let value = Mutex<String?>(nil)

	var text: String? { value.withLock { $0 } }

	func set(_ text: String) {
		value.withLock { $0 = text }
	}
}

/// AI-15.8: a model answer that only repeats the last one shown, for a
/// different question and with no figures behind it, becomes the redirect.
final class RepeatGuard: Sendable {
	private let last = Mutex<(question: String, answer: String)?>(nil)

	func forget() {
		last.withLock { $0 = nil }
	}

	func shown(_ answer: String, for question: String, grounded: Bool) -> String {
		last.withLock { last in
			let repeated = last.map { $0.answer == answer && Self.key($0.question) != Self.key(question) } ?? false
			let shown = !grounded && repeated ? AssistantPrompt.unclear : answer
			last = (question, shown)
			return shown
		}
	}

	/// AI-14.2's normalization: folded, and only the words.
	static func key(_ question: String) -> String {
		question.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
			.split { !$0.isLetter && !$0.isNumber }
			.joined(separator: " ")
	}
}
