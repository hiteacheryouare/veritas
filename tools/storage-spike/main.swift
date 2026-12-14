import AppKit
import SQLite3

let defaultsKey = "targets"
let iterations = 1000

struct Target: Codable {
	var label: String
	var bookmark: Data
	var isFolder: Bool
}

final class Spike: NSObject, NSApplicationDelegate {
	var window: NSWindow!
	let output = NSTextView()
	var log: [String] = []
	var firstError = ""

	func applicationDidFinishLaunching(_ notification: Notification) {
		window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 760, height: 560), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
		window.title = "Storage spike"
		let buttons = NSStackView(views: [
			button("Pick file (save panel)", #selector(pickFile)),
			button("Pick folder", #selector(pickFolder)),
			button("Run 1000 saves", #selector(runAll)),
			button("Check bookmarks", #selector(checkBookmarks)),
			button("Coordinated read", #selector(coordinatedRead)),
			button("Clear", #selector(clearTargets)),
		])
		buttons.orientation = .horizontal
		let scroll = NSScrollView()
		scroll.documentView = output
		scroll.hasVerticalScroller = true
		output.isEditable = false
		output.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
		output.setAccessibilityIdentifier("spike.output")
		output.autoresizingMask = [.width]
		let stack = NSStackView(views: [buttons, scroll])
		stack.orientation = .vertical
		stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
		window.contentView = stack
		window.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
		say("launched; container home \(NSHomeDirectory())")
		checkBookmarks()
	}

	func button(_ title: String, _ action: Selector) -> NSButton {
		let b = NSButton(title: title, target: self, action: action)
		b.setAccessibilityIdentifier(title)
		return b
	}

	func say(_ line: String) {
		log.append(line)
		output.string = log.joined(separator: "\n")
		output.scrollToEndOfDocument(nil)
		let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("spike-results.txt")
		if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
		if let handle = try? FileHandle(forWritingTo: url) {
			handle.seekToEndOfFile()
			handle.write(Data("\(ISO8601DateFormatter().string(from: Date())) \(line)\n".utf8))
			try? handle.close()
		}
	}

	var targets: [Target] {
		get { (UserDefaults.standard.data(forKey: defaultsKey)).flatMap { try? JSONDecoder().decode([Target].self, from: $0) } ?? [] }
		set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: defaultsKey) }
	}

	@objc func clearTargets() { targets = []; log = []; say("cleared") }

	@objc func pickFile() {
		let panel = NSSavePanel()
		panel.nameFieldStringValue = "Spike.veritas"
		panel.allowedContentTypes = []
		panel.begin { response in
			guard response == .OK, let url = panel.url else { return }
			do {
				let inPlace = inPlaceWrite(url)
				do { try replaceDatabase(url, generation: UUID().uuidString); self.firstError = "first save via temp+move ok" } catch { self.firstError = "first save via temp+move FAILED \(describe(error))" }
				self.say("in-place SQLite write at the destination with this grant: \(inPlace)")
				let mark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
				self.targets.append(Target(label: url.path, bookmark: mark, isFolder: false))
				self.say("added file target \(url.path) \(self.firstError)")
			} catch { self.say("pickFile failed: \(describe(error))") }
		}
	}

	@objc func pickFolder() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.canCreateDirectories = true
		panel.begin { response in
			guard response == .OK, let url = panel.url else { return }
			do {
				let mark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
				self.targets.append(Target(label: url.path, bookmark: mark, isFolder: true))
				self.say("added folder target \(url.path)")
			} catch { self.say("pickFolder failed: \(describe(error))") }
		}
	}

	@objc func checkBookmarks() {
		for target in targets {
			var stale = false
			do {
				let url = try URL(resolvingBookmarkData: target.bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
				let ok = url.startAccessingSecurityScopedResource()
				defer { if ok { url.stopAccessingSecurityScopedResource() } }
				let file = target.isFolder ? url.appendingPathComponent("Spike.veritas") : url
				let gen = (try? readGeneration(file)) ?? "unreadable"
				say("bookmark \(target.label): resolves to \(url.path) stale=\(stale) access=\(ok) generation=\(gen)")
			} catch { say("bookmark \(target.label): FAILED \(describe(error))") }
		}
	}

	@objc func coordinatedRead() {
		let list = targets
		DispatchQueue.global(qos: .userInitiated).async {
			for target in list {
				var stale = false
				guard let root = try? URL(resolvingBookmarkData: target.bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
				let access = root.startAccessingSecurityScopedResource()
				let doc = target.isFolder ? root.appendingPathComponent("Spike.veritas") : root
				let status = (try? doc.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus?.rawValue ?? "n/a"
				let size = (try? FileManager.default.attributesOfItem(atPath: doc.path)[.size] as? Int) ?? -1
				var startResult = "ok"
				do { try FileManager.default.startDownloadingUbiquitousItem(at: doc) } catch { startResult = describe(error) }
				let start = Date()
				var gen = "unread"
				var coordError: NSError?
				NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: doc, options: [], error: &coordError) { url in
					gen = (try? readGeneration(url)) ?? "read failed"
				}
				if access { root.stopAccessingSecurityScopedResource() }
				let line = "read \(doc.lastPathComponent) in \(root.lastPathComponent): before status=\(status) size=\(size), startDownloading=\(startResult), coordinated read -> \(gen) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s \(coordError.map(describe) ?? "")"
				DispatchQueue.main.async { self.say(line) }
			}
			DispatchQueue.main.async { self.say("READ DONE") }
		}
	}

	@objc func runAll() {
		let list = targets
		DispatchQueue.global(qos: .userInitiated).async {
			for (index, target) in list.enumerated() {
				let result = self.run(target, index: index)
				DispatchQueue.main.async { self.say(result) }
			}
			DispatchQueue.main.async { self.say("ALL DONE") }
		}
	}

	func run(_ target: Target, index: Int) -> String {
		var stale = false
		guard let root = try? URL(resolvingBookmarkData: target.bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return "\(target.label): bookmark does not resolve" }
		let access = root.startAccessingSecurityScopedResource()
		defer { if access { root.stopAccessingSecurityScopedResource() } }
		let doc = target.isFolder ? root.appendingPathComponent("Spike.veritas") : root
		var lines = ["== \(target.isFolder ? "folder" : "file") grant: \(doc.path) (access=\(access))"]
		if target.isFolder && !FileManager.default.fileExists(atPath: doc.path) {
			do { try replaceDatabase(doc, generation: UUID().uuidString) } catch { return lines[0] + "\n create failed: \(describe(error))" }
		}
		var landed = 0, failures: [String: Int] = [:], readBack = 0, resolves = 0, staleCount = 0, sidecars = 0, journalSeen = 0
		var mark = target.bookmark
		let start = Date()
		for _ in 0..<iterations {
			let gen = UUID().uuidString
			do {
				let preSwap = mark
				try replaceDatabase(doc, generation: gen)
				landed += 1
				if (try? readGeneration(doc)) == gen { readBack += 1 }
				var s = false
				if let back = try? URL(resolvingBookmarkData: preSwap, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &s) {
					let file = target.isFolder ? back.appendingPathComponent("Spike.veritas") : back
					if file.standardizedFileURL.path == doc.standardizedFileURL.path, (try? readGeneration(file)) == gen { resolves += 1 }
					if s { staleCount += 1 }
				}
				if !target.isFolder {
					mark = try doc.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
				}
				let parent = doc.deletingLastPathComponent()
				if let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path), names.contains(where: { $0.hasPrefix(doc.lastPathComponent + "-") }) { journalSeen += 1 }
			} catch {
				failures[describe(error), default: 0] += 1
			}
		}
		if target.isFolder {
			let lease = root.appendingPathComponent(".Spike.veritas.lease")
			for _ in 0..<10 {
				if (try? "lease".write(to: lease, atomically: true, encoding: .utf8)) != nil, (try? FileManager.default.removeItem(at: lease)) != nil { sidecars += 1 }
			}
			let siblings = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
			lines.append(" siblings: \(siblings.filter { $0.hasPrefix("Spike") || $0.hasPrefix(".Spike") }.sorted())")
		}
		if !target.isFolder {
			var updated = targets
			if index < updated.count { updated[index].bookmark = mark; targets = updated }
		}
		do {
			let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: doc)
			lines.append(" NSFileVersion.unresolvedConflictVersionsOfItem: \(versions.map { "returned \($0.count) versions" } ?? "returned nil")")
		}
		lines.append(" sidecar check after each save (directory listing, \(target.isFolder ? "folder grant" : "file grant; may be denied")): a file named \(doc.lastPathComponent)-* seen after \(journalSeen) saves")
		lines.append(" saves landed \(landed)/\(iterations), generation read back \(readBack), pre-swap bookmark resolves to the new file \(resolves) (stale \(staleCount)), lease sidecar write+delete \(target.isFolder ? "\(sidecars)/10" : "n/a (file grant)"), \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
		for (error, count) in failures { lines.append(" FAIL x\(count): \(error)") }
		return lines.joined(separator: "\n")
	}
}

func inPlaceWrite(_ url: URL) -> String {
	var db: OpaquePointer?
	guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
		defer { sqlite3_close(db) }
		return "open failed: \(String(cString: sqlite3_errmsg(db)))"
	}
	defer { sqlite3_close(db) }
	let rc = sqlite3_exec(db, "PRAGMA journal_mode=DELETE; BEGIN IMMEDIATE; CREATE TABLE probe(x) STRICT; COMMIT;", nil, nil, nil)
	return rc == SQLITE_OK ? "succeeded" : "failed: \(String(cString: sqlite3_errmsg(db))) (code \(rc))"
}

func replaceDatabase(_ doc: URL, generation: String) throws {
	let tmpDir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: doc, create: true)
	defer { try? FileManager.default.removeItem(at: tmpDir) }
	let tmp = tmpDir.appendingPathComponent("Spike.veritas")
	try makeDatabase(at: tmp, generation: generation)
	var coordError: NSError?
	var inner: Error?
	NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: doc, options: .forReplacing, error: &coordError) { url in
		do {
			if FileManager.default.fileExists(atPath: url.path) {
				_ = try FileManager.default.replaceItemAt(url, withItemAt: tmp, backupItemName: nil, options: [])
			} else {
				try FileManager.default.moveItem(at: tmp, to: url)
			}
		} catch { inner = error }
	}
	if let e = coordError ?? inner { throw e }
}

func describe(_ error: Error) -> String {
	if let s = error as? SQLiteError { return "SQLite: \(s.description)" }
	let e = error as NSError
	var text = "\(e.domain) \(e.code): \(e.localizedDescription)"
	if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError { text += " [under \(under.domain) \(under.code)]" }
	return text
}

struct SQLiteError: Error, CustomStringConvertible { let description: String }

func makeDatabase(at url: URL, generation: String) throws {
	try? FileManager.default.removeItem(at: url)
	var db: OpaquePointer?
	guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { throw SQLiteError(description: "open \(url.path): \(String(cString: sqlite3_errmsg(db)))") }
	defer { sqlite3_close(db) }
	let sql = "PRAGMA journal_mode=DELETE; CREATE TABLE document(generation TEXT NOT NULL) STRICT; INSERT INTO document VALUES('\(generation)'); CREATE TABLE filler(x BLOB) STRICT; INSERT INTO filler VALUES(randomblob(65536));"
	guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw SQLiteError(description: "exec: \(String(cString: sqlite3_errmsg(db)))") }
	let handle = try FileHandle(forUpdating: url)
	try handle.synchronize()
	try handle.close()
}

func readGeneration(_ url: URL) throws -> String {
	var db: OpaquePointer?
	let uri = "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?mode=ro&immutable=1"
	guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { throw SQLiteError(description: "open ro") }
	defer { sqlite3_close(db) }
	var stmt: OpaquePointer?
	guard sqlite3_prepare_v2(db, "SELECT generation FROM document", -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { throw SQLiteError(description: "read") }
	defer { sqlite3_finalize(stmt) }
	return String(cString: sqlite3_column_text(stmt, 0))
}

let app = NSApplication.shared
let delegate = Spike()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
