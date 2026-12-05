import Foundation

/// Orchestrates native bidirectional cross-agent session transfers across:
/// 1. **Claude Code Desktop → ChatGPT Codex** (official `codex app-server` JSON-RPC, 0 tokens).
/// 2. **Claude Code Desktop → Google Antigravity** (official `agy` CLI live conversation + `.md` handoff).
/// 3. **Google Antigravity → Claude Code Desktop** (native `.jsonl` transcript + `local_<uuid>.json` session card, 0 tokens).
/// 4. **Google Antigravity → ChatGPT Codex** (synthesized native rollout via `codex app-server`, 0 tokens).
public final class CrossAgentTransferEngine: @unchecked Sendable {
    public let extractor: ClaudeTranscriptExtractor
    public let antigravityReader: AntigravitySessionReader
    public let recordsFileURL: URL
    public let codexHomeURL: URL
    public let claudeProjectsDirURL: URL
    public let antigravityProjectsDirURL: URL

    private let recordsLock = NSLock()
    private var cachedModels: (fetchedAt: Date, models: [AntigravityModelInfo])?

    public init(
        extractor: ClaudeTranscriptExtractor = ClaudeTranscriptExtractor(),
        antigravityReader: AntigravitySessionReader = AntigravitySessionReader(),
        recordsFileURL: URL = URL(
            fileURLWithPath: ("~/Library/Application Support/ClaudeSYNC/cross-agent-transfers.json" as NSString).expandingTildeInPath,
            isDirectory: false
        ),
        codexHomeURL: URL = URL(
            fileURLWithPath: ("~/.codex" as NSString).expandingTildeInPath,
            isDirectory: true
        ),
        claudeProjectsDirURL: URL = SessionDiscovery.defaultClaudeProjectsDir,
        antigravityProjectsDirURL: URL = URL(
            fileURLWithPath: ("~/.gemini/config/projects" as NSString).expandingTildeInPath,
            isDirectory: true
        )
    ) {
        self.extractor = extractor
        self.antigravityReader = antigravityReader
        self.recordsFileURL = recordsFileURL
        self.codexHomeURL = codexHomeURL
        self.claudeProjectsDirURL = claudeProjectsDirURL
        self.antigravityProjectsDirURL = antigravityProjectsDirURL
    }

    /// Discovers local top-level Antigravity conversations enriched with project metadata.
    public func discoverAntigravityConversations(projects: [AntigravityProjectInfo]? = nil) -> [AntigravityConversation] {
        let resolvedProjects = projects ?? loadAntigravityProjects()
        return antigravityReader.discoverConversations(projects: resolvedProjects)
    }

    // MARK: - Environment & Tool Detection

    public func detectAvailability() -> ExternalAgentAvailability {
        let fm = FileManager.default
        let codexPath = resolveExecutable(named: "codex")
        let agyPath = resolveExecutable(named: "agy")
        let codexApp = fm.fileExists(atPath: "/Applications/ChatGPT.app")
        let agyApp = fm.fileExists(atPath: "/Applications/Antigravity.app")
        let agyIDE = fm.fileExists(atPath: "/Applications/Antigravity IDE.app")
        let projects = loadAntigravityProjects()
        let models = agyPath.map { fetchAntigravityModels(agyPath: $0) } ?? []

        return ExternalAgentAvailability(
            codexCLIPath: codexPath,
            codexAppInstalled: codexApp,
            agyCLIPath: agyPath,
            antigravityAppInstalled: agyApp,
            antigravityIDEInstalled: agyIDE,
            antigravityProjects: projects,
            antigravityModels: models
        )
    }

    public func fetchAntigravityModels(agyPath: String, forceRefresh: Bool = false) -> [AntigravityModelInfo] {
        recordsLock.lock()
        if !forceRefresh, let cached = cachedModels, Date().timeIntervalSince(cached.fetchedAt) < 300, !cached.models.isEmpty {
            recordsLock.unlock()
            return cached.models
        }
        recordsLock.unlock()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: agyPath)
        proc.arguments = ["models"]
        proc.environment = augmentedEnvironment(codexHomeOverride: nil)
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        guard (try? proc.run()) != nil else { return [] }
        let deadline = Date().addingTimeInterval(8.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return []
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        let parsed = Self.parseAntigravityModelsOutput(text)
        if !parsed.isEmpty {
            recordsLock.lock()
            cachedModels = (Date(), parsed)
            recordsLock.unlock()
        }
        return parsed
    }

    public static func parseAntigravityModelsOutput(_ output: String) -> [AntigravityModelInfo] {
        var models: [AntigravityModelInfo] = []
        var seen: Set<String> = []
        for rawLine in output.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("fetching ") else { continue }
            // Format: "<model-id>\t<Display Name>" or "<model-id>   <Display Name>"
            let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true) { $0 == "\t" || $0 == " " }
            guard let idSub = parts.first else { continue }
            let id = String(idSub)
            guard id.contains("-"), !id.contains(":"), !seen.contains(id) else { continue }
            seen.insert(id)
            let displayName = parts.count > 1
                ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                : id
            models.append(AntigravityModelInfo(id: id, displayName: displayName.isEmpty ? id : displayName))
        }
        return models
    }

    public func resolveExecutable(named name: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var searchDirs = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":").map(String.init) where !searchDirs.contains(dir) {
                searchDirs.append(dir)
            }
        }
        for dir in searchDirs {
            let candidate = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(name).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func loadAntigravityProjects() -> [AntigravityProjectInfo] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: antigravityProjectsDirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var userProjects: [AntigravityProjectInfo] = []
        var defaultCLIProject: AntigravityProjectInfo?

        for file in entries where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["id"] as? String,
                  let name = obj["name"] as? String else {
                continue
            }
            // Skip plugin sidecar projects (they declare a "sidecar" config and aren't user coding workspaces)
            if obj["sidecar"] != nil {
                continue
            }

            var folders: [String] = []
            if let projRes = obj["projectResources"] as? [String: Any],
               let resources = projRes["resources"] as? [[String: Any]] {
                for res in resources {
                    let uriStr = (res["gitFolder"] as? [String: Any])?["folderUri"] as? String
                        ?? (res["localFolder"] as? [String: Any])?["folderUri"] as? String
                        ?? res["folderUri"] as? String
                    if let uriStr, let url = URL(string: uriStr), url.isFileURL {
                        folders.append(url.path)
                    }
                }
            }

            let isDefaultCLI = (id == "default-cli-project")
            let info = AntigravityProjectInfo(id: id, name: name, folderPaths: folders, isDefaultCLI: isDefaultCLI)
            if isDefaultCLI {
                defaultCLIProject = info
            } else {
                userProjects.append(info)
            }
        }

        userProjects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if let def = defaultCLIProject {
            userProjects.append(def)
        }
        return userProjects
    }

    // MARK: - Native ChatGPT Codex Import (`codex app-server`)

    /// Imports a Claude Code session natively into ChatGPT Codex via official `codex app-server`
    /// JSON-RPC (`externalAgentConfig/import` + `thread/name/set`). Zero OpenAI tokens consumed.
    public func exportToCodex(
        session: ClaudeSessionCard,
        customTitle: String? = nil,
        alsoWriteMarkdownHandoff: Bool = false,
        isTurkish: Bool = true
    ) throws -> CrossAgentTransferResult {
        guard let transcriptURL = session.transcriptPath,
              FileManager.default.fileExists(atPath: transcriptURL.path) else {
            throw CrossAgentError.missingTranscript(session.title)
        }
        guard resolveExecutable(named: "codex") != nil else {
            throw CrossAgentError.cliNotInstalled(.codex)
        }

        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? session.title
        let effectiveCwd = session.cwd.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.path
            : session.cwd

        let importOutcome = try runCodexNativeImport(
            transcriptURL: transcriptURL,
            effectiveCwd: effectiveCwd,
            effectiveTitle: effectiveTitle,
            description: "Import Claude Code session from ClaudeSYNC"
        )
        let threadId = importOutcome.threadId
        let alreadyUpToDate = importOutcome.alreadyUpToDate

        var handoffURL: URL?
        if alsoWriteMarkdownHandoff {
            let extracted = extractor.extract(from: session, customTitle: effectiveTitle)
            handoffURL = try? extractor.writeHandoffFile(for: extracted, sessionId: session.sessionId, isTurkish: isTurkish)
        }

        let resumeCmd = threadId.map { buildCLIResumeCommand(tool: "codex", args: "resume \($0)", cwd: effectiveCwd) }

        let record = CrossAgentTransferRecord(
            target: .codex,
            claudeSessionId: session.sessionId,
            claudeCliSessionId: session.cliSessionId,
            sessionTitle: effectiveTitle,
            cwd: effectiveCwd,
            externalThreadId: threadId,
            handoffFilePath: handoffURL?.path,
            transferredAt: Date(),
            sourceTurns: session.completedTurns,
            mode: .nativeCodexImport,
            resumeCommand: resumeCmd
        )
        saveTransferRecord(record)

        var notes: [String] = []
        if alreadyUpToDate {
            notes.append(
                isTurkish
                    ? "Bu oturumun en güncel hali zaten ChatGPT Codex içinde kayıtlı."
                    : "The latest version of this session is already imported in ChatGPT Codex."
            )
        } else {
            notes.append(
                isTurkish
                    ? "Tüm konuşma geçmişi sıfır token harcayarak yerel Codex veritabanına aktarıldı."
                    : "Full conversation history migrated natively into Codex with zero tokens used."
            )
        }

        return CrossAgentTransferResult(
            target: .codex,
            mode: .nativeCodexImport,
            sessionTitle: effectiveTitle,
            externalId: threadId,
            handoffFileURL: handoffURL,
            resumeCommand: resumeCmd,
            alreadyUpToDate: alreadyUpToDate,
            extractedTurnCount: session.completedTurns,
            notes: notes
        )
    }

    private func runCodexNativeImport(
        transcriptURL: URL,
        effectiveCwd: String,
        effectiveTitle: String,
        description: String
    ) throws -> (threadId: String?, alreadyUpToDate: Bool) {
        guard let codexBin = resolveExecutable(named: "codex") else {
            throw CrossAgentError.cliNotInstalled(.codex)
        }

        try? FileManager.default.createDirectory(at: codexHomeURL, withIntermediateDirectories: true)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: codexBin)
        proc.arguments = ["app-server"]
        proc.environment = augmentedEnvironment(codexHomeOverride: codexHomeURL.path)

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            throw CrossAgentError.processLaunchFailed(error.localizedDescription)
        }

        defer {
            try? stdinPipe.fileHandleForWriting.close()
            if proc.isRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(1.5)
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        }

        let reader = LinePipeReader(fileHandle: stdoutPipe.fileHandleForReading)

        func sendRPC(_ payload: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: payload)
            var line = data
            line.append(0x0A)
            try stdinPipe.fileHandleForWriting.write(contentsOf: line)
        }

        // 1. JSON-RPC Handshake
        try sendRPC([
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "clientInfo": [
                    "name": "ClaudeSYNC",
                    "version": "0.1.0"
                ]
            ]
        ])

        guard let initResp = reader.waitForJSON(timeout: 12.0, matching: { ($0["id"] as? Int) == 1 }) else {
            throw CrossAgentError.timedOut(.codex)
        }
        if let err = initResp["error"] as? [String: Any] {
            throw CrossAgentError.codexImportFailed((err["message"] as? String) ?? "initialize failed")
        }

        try sendRPC([
            "jsonrpc": "2.0",
            "method": "initialized",
            "params": [String: Any]()
        ])

        // 2. Official SESSIONS Migration Import
        let migrationItem: [String: Any] = [
            "itemType": "SESSIONS",
            "description": description,
            "cwd": effectiveCwd,
            "details": [
                "plugins": [Any](),
                "skills": [Any](),
                "mcpServers": [Any](),
                "hooks": [Any](),
                "subagents": [Any](),
                "commands": [Any](),
                "sessions": [
                    [
                        "path": transcriptURL.path,
                        "cwd": effectiveCwd,
                        "title": effectiveTitle
                    ]
                ]
            ]
        ]

        try sendRPC([
            "jsonrpc": "2.0",
            "id": 2,
            "method": "externalAgentConfig/import",
            "params": [
                "source": "claudesync",
                "migrationItems": [migrationItem]
            ]
        ])

        var importId: String?
        if let startResp = reader.waitForJSON(timeout: 10.0, matching: { ($0["id"] as? Int) == 2 }) {
            if let err = startResp["error"] as? [String: Any] {
                throw CrossAgentError.codexImportFailed((err["message"] as? String) ?? "import rejected")
            }
            importId = (startResp["result"] as? [String: Any])?["importId"] as? String
        }

        // 3. Wait for `externalAgentConfig/import/completed` notification
        guard let completed = reader.waitForJSON(timeout: 30.0, matching: { msg in
            guard (msg["method"] as? String) == "externalAgentConfig/import/completed" else { return false }
            if let expectedId = importId,
               let params = msg["params"] as? [String: Any],
               let gotId = params["importId"] as? String {
                return gotId == expectedId
            }
            return true
        }) else {
            throw CrossAgentError.timedOut(.codex)
        }

        let params = completed["params"] as? [String: Any]
        let results = (params?["itemTypeResults"] as? [[String: Any]]) ?? []
        let sessionsRes = results.first { ($0["itemType"] as? String) == "SESSIONS" } ?? results.first
        let successes = (sessionsRes?["successes"] as? [[String: Any]]) ?? []
        let failures = (sessionsRes?["failures"] as? [[String: Any]]) ?? []

        var threadId: String?
        var alreadyUpToDate = false

        if let firstSuccess = successes.first, let targetId = firstSuccess["target"] as? String, !targetId.isEmpty {
            threadId = targetId
        } else if let firstFailure = failures.first {
            let reason = (firstFailure["message"] as? String)
                ?? (firstFailure["subErrorType"] as? String)
                ?? "Unknown Codex import failure"
            throw CrossAgentError.codexImportFailed(reason)
        } else {
            alreadyUpToDate = true
            threadId = lookupExistingCodexThreadId(forSourcePath: transcriptURL.path)
        }

        // 4. Apply exact session title via `thread/name/set`
        if let tid = threadId, !effectiveTitle.isEmpty {
            try? sendRPC([
                "jsonrpc": "2.0",
                "id": 3,
                "method": "thread/name/set",
                "params": [
                    "threadId": tid,
                    "name": effectiveTitle
                ]
            ])
            _ = reader.waitForJSON(timeout: 4.0, matching: { ($0["id"] as? Int) == 3 })
        }

        return (threadId, alreadyUpToDate)
    }

    // MARK: - Antigravity → Claude Code Desktop (Native .jsonl + Session Card · 0 Tokens)

    /// Encodes a filesystem path identically to Claude Code's `~/.claude/projects/<encoded-cwd>` naming rule.
    public static func encodeClaudeProjectFolderName(for cwd: String) -> String {
        let trimmed = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else { return "-" }
        let out = trimmed.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let isAsciiAlphaNum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            if isAsciiAlphaNum || scalar == "-" {
                return Character(scalar)
            }
            return "-"
        }
        return String(out)
    }

    /// Exports a Google Antigravity conversation natively into a selected Claude Code Desktop account:
    /// 1. Synthesizes a clean Claude Code `.jsonl` transcript under `~/.claude/projects/<encoded-cwd>/<uuid>.jsonl` (`0600`).
    /// 2. Writes a native `local_<uuid>.json` Desktop card into `targetAccount.sessionsDir` (`0600`) pinned to top (`lastFocusedAt = now`).
    /// Zero Anthropic tokens consumed; immediately resumable in Claude Desktop and `claude --resume <id>`.
    public func exportAntigravityToClaude(
        conversation: AntigravityConversation,
        targetAccount: AccountSlot,
        customTitle: String? = nil,
        alsoWriteMarkdownHandoff: Bool = false,
        isTurkish: Bool = true
    ) throws -> CrossAgentTransferResult {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? conversation.title

        let extracted = antigravityReader.extractTranscript(from: conversation, customTitle: effectiveTitle)
        guard !extracted.turns.isEmpty else {
            throw CrossAgentError.missingAntigravityTranscript(effectiveTitle)
        }

        let fm = FileManager.default
        let effectiveCwd: String = {
            if !conversation.cwd.isEmpty && fm.fileExists(atPath: conversation.cwd) {
                return conversation.cwd
            }
            return fm.homeDirectoryForCurrentUser.path
        }()

        let cliSessionId = UUID().uuidString.lowercased()
        let localSessionId = "local_\(UUID().uuidString.lowercased())"
        let encodedFolder = Self.encodeClaudeProjectFolderName(for: effectiveCwd)
        let projectDir = claudeProjectsDirURL.appendingPathComponent(encodedFolder, isDirectory: true)
        let jsonlURL = projectDir.appendingPathComponent("\(cliSessionId).jsonl", isDirectory: false)

        let writeStats = try writeSynthesizedClaudeJSONL(
            extracted: extracted,
            cliSessionId: cliSessionId,
            cwd: effectiveCwd,
            sourceLabel: "Antigravity",
            to: jsonlURL
        )

        // Write native Claude Desktop `local_<uuid>.json` session card
        do {
            try fm.createDirectory(at: targetAccount.sessionsDir, withIntermediateDirectories: true)
        } catch {
            throw CrossAgentError.claudeImportFailed(error.localizedDescription)
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let createdMs = Int64(min(conversation.lastModifiedAt.timeIntervalSince1970, Date().timeIntervalSince1970) * 1000.0)
        let resolvedRealPath = URL(fileURLWithPath: effectiveCwd).resolvingSymlinksInPath().path

        var cardDict: [String: Any] = [
            "recordKind": "ccd",
            "sessionId": localSessionId,
            "cliSessionId": cliSessionId,
            "cwd": effectiveCwd,
            "originCwd": effectiveCwd,
            "folderPlace": [
                "cwd": effectiveCwd,
                "realPath": resolvedRealPath
            ],
            "title": effectiveTitle,
            "titleSource": "user",
            "titleSetAtMs": Double(nowMs),
            "createdAt": createdMs > 0 ? createdMs : nowMs,
            "lastActivityAt": nowMs,
            "lastFocusedAt": nowMs,
            "model": "claude-sonnet-4-6",
            "isArchived": false,
            "permissionMode": "default",
            "completedTurns": max(1, writeStats.turnPairsCount),
            "alwaysAllowedReasons": [Any](),
            "bridgeSessionIds": [Any]()
        ]
        if let lastAssistantUuid = writeStats.lastAssistantUuid {
            cardDict["lastAssistantUuid"] = lastAssistantUuid
            cardDict["lastAssistantCliSessionId"] = cliSessionId
        }
        let gitDirPath = URL(fileURLWithPath: effectiveCwd, isDirectory: true).appendingPathComponent(".git").path
        if fm.fileExists(atPath: gitDirPath) {
            cardDict["gitAnchors"] = [
                [
                    "gitRoot": effectiveCwd,
                    "commonDir": gitDirPath,
                    "trustedAt": nowMs
                ]
            ]
        }

        let cardURL = targetAccount.sessionsDir.appendingPathComponent("\(localSessionId).json", isDirectory: false)
        do {
            let cardData = try JSONSerialization.data(withJSONObject: cardDict, options: [.prettyPrinted, .sortedKeys])
            try writeAtomic0600(data: cardData, to: cardURL)
        } catch {
            throw CrossAgentError.claudeImportFailed(error.localizedDescription)
        }

        var handoffURL: URL?
        if alsoWriteMarkdownHandoff {
            handoffURL = try? extractor.writeHandoffFile(
                for: extracted,
                sessionId: conversation.id,
                isTurkish: isTurkish,
                sourceAgentName: "Antigravity"
            )
        }

        let resumeCmd = buildCLIResumeCommand(tool: "claude", args: "--resume \(cliSessionId)", cwd: effectiveCwd)
        let record = CrossAgentTransferRecord(
            target: .claude,
            claudeSessionId: conversation.recordSourceKey,
            claudeCliSessionId: conversation.id,
            sessionTitle: effectiveTitle,
            cwd: effectiveCwd,
            externalThreadId: cliSessionId,
            handoffFilePath: handoffURL?.path,
            projectId: targetAccount.id,
            projectName: targetAccount.displayName,
            transferredAt: Date(),
            sourceTurns: extracted.turns.count,
            mode: .nativeClaudeImport,
            resumeCommand: resumeCmd
        )
        saveTransferRecord(record)

        return CrossAgentTransferResult(
            target: .claude,
            mode: .nativeClaudeImport,
            sessionTitle: effectiveTitle,
            externalId: cliSessionId,
            handoffFileURL: handoffURL,
            resumeCommand: resumeCmd,
            alreadyUpToDate: false,
            extractedTurnCount: extracted.turns.count,
            targetAccountId: targetAccount.id,
            targetAccountName: targetAccount.displayName,
            notes: [
                isTurkish
                    ? "Antigravity konuşması sıfır token ile yerel Claude Code (.jsonl) ve '\(targetAccount.displayName)' oturum kartına dönüştürüldü."
                    : "Antigravity conversation converted with zero tokens into native Claude Code (.jsonl) and '\(targetAccount.displayName)' desktop card."
            ]
        )
    }

    // MARK: - Antigravity → ChatGPT Codex (Native Rollout via `codex app-server` · 0 Tokens)

    /// Exports a Google Antigravity conversation natively into ChatGPT Codex via official `codex app-server`:
    /// stages a temporary clean Claude-format `.jsonl` inside `~/.claude/projects/-claudesync-staging/`,
    /// runs `externalAgentConfig/import` + `thread/name/set`, and deletes the temporary staging file immediately.
    /// Zero OpenAI tokens consumed; full conversation lives natively inside `~/.codex/sessions/`.
    public func exportAntigravityToCodex(
        conversation: AntigravityConversation,
        customTitle: String? = nil,
        alsoWriteMarkdownHandoff: Bool = false,
        isTurkish: Bool = true
    ) throws -> CrossAgentTransferResult {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? conversation.title

        let extracted = antigravityReader.extractTranscript(from: conversation, customTitle: effectiveTitle)
        guard !extracted.turns.isEmpty else {
            throw CrossAgentError.missingAntigravityTranscript(effectiveTitle)
        }
        guard resolveExecutable(named: "codex") != nil else {
            throw CrossAgentError.cliNotInstalled(.codex)
        }

        let fm = FileManager.default
        let effectiveCwd: String = {
            if !conversation.cwd.isEmpty && fm.fileExists(atPath: conversation.cwd) {
                return conversation.cwd
            }
            return fm.homeDirectoryForCurrentUser.path
        }()

        let stagingDir = claudeProjectsDirURL.appendingPathComponent("-claudesync-staging", isDirectory: true)
        let stagingFile = stagingDir.appendingPathComponent("\(conversation.id).jsonl", isDirectory: false)
        _ = try writeSynthesizedClaudeJSONL(
            extracted: extracted,
            cliSessionId: conversation.id,
            cwd: effectiveCwd,
            sourceLabel: "Antigravity",
            to: stagingFile
        )
        defer {
            try? fm.removeItem(at: stagingFile)
            if let remaining = try? fm.contentsOfDirectory(atPath: stagingDir.path), remaining.isEmpty {
                try? fm.removeItem(at: stagingDir)
            }
        }

        let importOutcome = try runCodexNativeImport(
            transcriptURL: stagingFile,
            effectiveCwd: effectiveCwd,
            effectiveTitle: effectiveTitle,
            description: "Import Antigravity conversation from ClaudeSYNC"
        )

        var handoffURL: URL?
        if alsoWriteMarkdownHandoff {
            handoffURL = try? extractor.writeHandoffFile(
                for: extracted,
                sessionId: conversation.id,
                isTurkish: isTurkish,
                sourceAgentName: "Antigravity"
            )
        }

        let resumeCmd = importOutcome.threadId.map { buildCLIResumeCommand(tool: "codex", args: "resume \($0)", cwd: effectiveCwd) }
        let record = CrossAgentTransferRecord(
            target: .codex,
            claudeSessionId: conversation.recordSourceKey,
            claudeCliSessionId: conversation.id,
            sessionTitle: effectiveTitle,
            cwd: effectiveCwd,
            externalThreadId: importOutcome.threadId,
            handoffFilePath: handoffURL?.path,
            transferredAt: Date(),
            sourceTurns: extracted.turns.count,
            mode: .nativeCodexImport,
            resumeCommand: resumeCmd
        )
        saveTransferRecord(record)

        let note = importOutcome.alreadyUpToDate
            ? (isTurkish
                ? "Bu Antigravity sohbetinin en güncel hali zaten ChatGPT Codex içinde kayıtlı."
                : "The latest version of this Antigravity conversation is already imported in ChatGPT Codex.")
            : (isTurkish
                ? "Antigravity konuşma geçmişi sıfır token harcayarak yerel Codex veritabanına aktarıldı."
                : "Antigravity conversation history migrated natively into Codex with zero tokens used.")

        return CrossAgentTransferResult(
            target: .codex,
            mode: .nativeCodexImport,
            sessionTitle: effectiveTitle,
            externalId: importOutcome.threadId,
            handoffFileURL: handoffURL,
            resumeCommand: resumeCmd,
            alreadyUpToDate: importOutcome.alreadyUpToDate,
            extractedTurnCount: extracted.turns.count,
            notes: [note]
        )
    }

    /// Exports an instant 0-token Markdown handoff from an Antigravity conversation for Claude or Codex.
    public func exportAntigravityMarkdownHandoff(
        conversation: AntigravityConversation,
        target: ExternalAgentTarget,
        customTitle: String? = nil,
        isTurkish: Bool = true
    ) throws -> CrossAgentTransferResult {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? conversation.title
        let effectiveCwd = conversation.cwd.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.path
            : conversation.cwd

        let extracted = antigravityReader.extractTranscript(from: conversation, customTitle: effectiveTitle)
        let handoffURL = try extractor.writeHandoffFile(
            for: extracted,
            sessionId: conversation.id,
            isTurkish: isTurkish,
            sourceAgentName: "Antigravity"
        )
        let clipboardPrompt = buildClipboardHandoffPrompt(
            title: effectiveTitle,
            handoffURL: handoffURL,
            extracted: extracted,
            isTurkish: isTurkish,
            sourceAgentName: "Antigravity"
        )

        let record = CrossAgentTransferRecord(
            target: target,
            claudeSessionId: conversation.recordSourceKey,
            claudeCliSessionId: conversation.id,
            sessionTitle: effectiveTitle,
            cwd: effectiveCwd,
            externalThreadId: nil,
            handoffFilePath: handoffURL.path,
            transferredAt: Date(),
            sourceTurns: extracted.turns.count,
            mode: .markdownHandoff,
            resumeCommand: nil
        )
        saveTransferRecord(record)

        return CrossAgentTransferResult(
            target: target,
            mode: .markdownHandoff,
            sessionTitle: effectiveTitle,
            externalId: nil,
            handoffFileURL: handoffURL,
            clipboardPrompt: clipboardPrompt,
            resumeCommand: nil,
            alreadyUpToDate: false,
            extractedTurnCount: extracted.turns.count,
            notes: [
                isTurkish
                    ? "Temiz Markdown bağlam dosyası kaydedildi ve hazır devralma istemi panoya kopyalandı."
                    : "Clean Markdown context file saved and ready-to-paste handoff prompt copied."
            ]
        )
    }

    private func writeSynthesizedClaudeJSONL(
        extracted: ExtractedTranscript,
        cliSessionId: String,
        cwd: String,
        sourceLabel: String,
        to fileURL: URL
    ) throws -> (lastAssistantUuid: String?, turnPairsCount: Int) {
        let selectedTurns: [ExtractedTurn]
        if extracted.turns.count > 120 {
            selectedTurns = Array(extracted.turns.prefix(10)) + Array(extracted.turns.suffix(110))
        } else {
            selectedTurns = extracted.turns
        }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var linesData = Data()
        var parentUuid: String? = nil
        var lastAssistantUuid: String? = nil
        var turnPairs = 0

        let baseDate = selectedTurns.first?.timestamp ?? Date().addingTimeInterval(-Double(selectedTurns.count * 10))

        for (idx, turn) in selectedTurns.enumerated() {
            let msgUuid = UUID().uuidString.lowercased()
            let tsDate = turn.timestamp ?? baseDate.addingTimeInterval(Double(idx * 5))
            let tsStr = isoFormatter.string(from: tsDate)

            var textBody = turn.text
            if textBody.count > 24_000 {
                let endIdx = textBody.index(textBody.startIndex, offsetBy: 24_000)
                textBody = String(textBody[..<endIdx]) + "\n… [truncated by ClaudeSYNC]"
            }
            if idx == 0 && turn.role == .user {
                var headerParts = ["[Imported from \(sourceLabel) via ClaudeSYNC — Session: \(extracted.title)]"]
                if !extracted.touchedFiles.isEmpty {
                    headerParts.append("Key files touched: " + extracted.touchedFiles.prefix(15).joined(separator: ", "))
                }
                textBody = headerParts.joined(separator: "\n") + "\n\n" + textBody
            }

            let record: [String: Any]
            if turn.role == .user {
                record = [
                    "type": "user",
                    "uuid": msgUuid,
                    "parentUuid": parentUuid as Any? ?? NSNull(),
                    "isSidechain": false,
                    "userType": "external",
                    "cwd": cwd,
                    "sessionId": cliSessionId,
                    "version": "2.1.323",
                    "timestamp": tsStr,
                    "message": [
                        "role": "user",
                        "content": textBody
                    ]
                ]
            } else {
                lastAssistantUuid = msgUuid
                turnPairs += 1
                let syntheticMsgId = "msg_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)
                record = [
                    "type": "assistant",
                    "uuid": msgUuid,
                    "parentUuid": parentUuid as Any? ?? NSNull(),
                    "isSidechain": false,
                    "userType": "external",
                    "cwd": cwd,
                    "sessionId": cliSessionId,
                    "version": "2.1.323",
                    "timestamp": tsStr,
                    "message": [
                        "id": syntheticMsgId,
                        "type": "message",
                        "role": "assistant",
                        "model": "claude-sonnet-4-6",
                        "content": [
                            [
                                "type": "text",
                                "text": textBody
                            ]
                        ],
                        "stop_reason": "end_turn"
                    ]
                ]
            }

            let encoded = try JSONSerialization.data(withJSONObject: record)
            linesData.append(encoded)
            linesData.append(0x0A)
            parentUuid = msgUuid
        }

        try writeAtomic0600(data: linesData, to: fileURL)
        return (lastAssistantUuid, max(turnPairs, (selectedTurns.count + 1) / 2))
    }

    private func writeAtomic0600(data: Data, to dstURL: URL) throws {
        let fm = FileManager.default
        let dir = dstURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmpURL = dir.appendingPathComponent(".\(dstURL.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmpURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
        if fm.fileExists(atPath: dstURL.path) {
            _ = try fm.replaceItemAt(dstURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: dstURL)
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dstURL.path)
    }

    // MARK: - Antigravity Transfer (`agy` Live Conversation + Portable Markdown Handoff)

    /// Exports a Claude session to Google Antigravity:
    /// - Always saves a clean, `0600` Markdown handoff document in `~/Library/Application Support/ClaudeSYNC/handoffs/`.
    /// - When `createLiveConversation` is `true`, invokes official `agy` CLI (`--project`, `--output-format json`, `-p`)
    ///   to create a real Antigravity conversation synced directly to `Antigravity.app` Desktop and `agy --conversation <id>`.
    public func exportToAntigravity(
        session: ClaudeSessionCard,
        project: AntigravityProjectInfo?,
        createLiveConversation: Bool,
        customTitle: String? = nil,
        modelId: String? = nil,
        isTurkish: Bool = true
    ) throws -> CrossAgentTransferResult {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? session.title
        let effectiveCwd = session.cwd.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.path
            : session.cwd

        let extracted = extractor.extract(from: session, customTitle: effectiveTitle)
        let handoffURL = try extractor.writeHandoffFile(for: extracted, sessionId: session.sessionId, isTurkish: isTurkish)
        let seedPrompt = extractor.buildAntigravitySeedPrompt(
            for: extracted,
            handoffFileURL: handoffURL,
            isTurkish: isTurkish
        )

        if !createLiveConversation {
            let clipboardPrompt = buildClipboardHandoffPrompt(
                title: effectiveTitle,
                handoffURL: handoffURL,
                extracted: extracted,
                isTurkish: isTurkish
            )
            let record = CrossAgentTransferRecord(
                target: .antigravity,
                claudeSessionId: session.sessionId,
                claudeCliSessionId: session.cliSessionId,
                sessionTitle: effectiveTitle,
                cwd: effectiveCwd,
                externalThreadId: nil,
                handoffFilePath: handoffURL.path,
                projectId: project?.id,
                projectName: project?.name,
                transferredAt: Date(),
                sourceTurns: session.completedTurns,
                mode: .markdownHandoff,
                resumeCommand: nil
            )
            saveTransferRecord(record)

            return CrossAgentTransferResult(
                target: .antigravity,
                mode: .markdownHandoff,
                sessionTitle: effectiveTitle,
                externalId: nil,
                handoffFileURL: handoffURL,
                clipboardPrompt: clipboardPrompt,
                resumeCommand: nil,
                projectId: project?.id,
                projectName: project?.name,
                alreadyUpToDate: false,
                extractedTurnCount: extracted.turns.count,
                notes: [
                    isTurkish
                        ? "Taşınabilir Markdown bağlam dosyası oluşturuldu ve panoya kopyalandı."
                        : "Portable Markdown context handoff saved and copied to clipboard."
                ]
            )
        }

        guard let agyBin = resolveExecutable(named: "agy") else {
            throw CrossAgentError.cliNotInstalled(.antigravity)
        }

        // Always pass an explicit valid `--model` ID so stale values in ~/.gemini/antigravity-cli/settings.json
        // never cause `plan model not specified; you must specify a valid model`.
        let explicitModel: String? = {
            if let m = modelId?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
                return m
            }
            let liveModels = fetchAntigravityModels(agyPath: agyBin)
            return ExternalAgentAvailability(antigravityModels: liveModels).preferredAntigravityModel?.id
        }()

        var args: [String] = []
        if let proj = project, !proj.id.isEmpty, !proj.isDefaultCLI {
            args.append(contentsOf: ["--project", proj.id])
        }
        if let m = explicitModel {
            args.append(contentsOf: ["--model", m])
        }
        args.append(contentsOf: [
            "--disable-slash-commands",
            "--output-format", "json",
            "--print-timeout", "90s",
            "-p", seedPrompt
        ])

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: agyBin)
        proc.arguments = args
        proc.environment = augmentedEnvironment(codexHomeOverride: nil)
        if FileManager.default.fileExists(atPath: effectiveCwd) {
            proc.currentDirectoryURL = URL(fileURLWithPath: effectiveCwd, isDirectory: true)
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            throw CrossAgentError.processLaunchFailed(error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(95.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if proc.isRunning {
            proc.terminate()
            throw CrossAgentError.timedOut(.antigravity)
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let outStr = String(data: outData, encoding: .utf8) ?? ""
        let errStr = String(data: errData, encoding: .utf8) ?? ""

        guard let parsedJSON = extractJSONObject(from: outStr) else {
            let detail = errStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? outStr.trimmingCharacters(in: .whitespacesAndNewlines)
                : errStr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CrossAgentError.antigravitySeedFailed(
                detail.isEmpty ? "exit code \(proc.terminationStatus)" : String(detail.prefix(320))
            )
        }

        let status = (parsedJSON["status"] as? String)?.uppercased() ?? ""
        if let errMsg = parsedJSON["error"] as? String, !errMsg.isEmpty, status != "SUCCESS" {
            throw CrossAgentError.antigravitySeedFailed(errMsg)
        }

        let convId = parsedJSON["conversation_id"] as? String
        let assistantReply = (parsedJSON["response"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let conversationId = convId, !conversationId.isEmpty else {
            throw CrossAgentError.antigravitySeedFailed(
                isTurkish ? "Antigravity konuşma kimliği dönmedi." : "Antigravity did not return a conversation ID."
            )
        }

        let resumeCmd = buildCLIResumeCommand(tool: "agy", args: "--conversation \(conversationId)", cwd: effectiveCwd)
        let record = CrossAgentTransferRecord(
            target: .antigravity,
            claudeSessionId: session.sessionId,
            claudeCliSessionId: session.cliSessionId,
            sessionTitle: effectiveTitle,
            cwd: effectiveCwd,
            externalThreadId: conversationId,
            handoffFilePath: handoffURL.path,
            projectId: project?.id,
            projectName: project?.name,
            transferredAt: Date(),
            sourceTurns: session.completedTurns,
            mode: .antigravityLiveConversation,
            resumeCommand: resumeCmd
        )
        saveTransferRecord(record)

        return CrossAgentTransferResult(
            target: .antigravity,
            mode: .antigravityLiveConversation,
            sessionTitle: effectiveTitle,
            externalId: conversationId,
            handoffFileURL: handoffURL,
            resumeCommand: resumeCmd,
            projectId: project?.id,
            projectName: project?.name,
            alreadyUpToDate: false,
            extractedTurnCount: extracted.turns.count,
            assistantPreview: assistantReply,
            notes: [
                isTurkish
                    ? "Antigravity'de canlı oturum oluşturuldu; hem Antigravity.app hem de agy CLI üzerinden devam edebilirsiniz."
                    : "Live Antigravity conversation created; continue seamlessly in Antigravity.app or agy CLI."
            ]
        )
    }

    /// Exports an instant offline Markdown handoff for either target (0 tokens, works even without CLIs).
    public func exportMarkdownHandoff(
        session: ClaudeSessionCard,
        target: ExternalAgentTarget,
        customTitle: String? = nil,
        isTurkish: Bool = true
    ) throws -> CrossAgentTransferResult {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? session.title
        let effectiveCwd = session.cwd.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.path
            : session.cwd

        let extracted = extractor.extract(from: session, customTitle: effectiveTitle)
        let handoffURL = try extractor.writeHandoffFile(for: extracted, sessionId: session.sessionId, isTurkish: isTurkish)
        let clipboardPrompt = buildClipboardHandoffPrompt(
            title: effectiveTitle,
            handoffURL: handoffURL,
            extracted: extracted,
            isTurkish: isTurkish
        )

        let record = CrossAgentTransferRecord(
            target: target,
            claudeSessionId: session.sessionId,
            claudeCliSessionId: session.cliSessionId,
            sessionTitle: effectiveTitle,
            cwd: effectiveCwd,
            externalThreadId: nil,
            handoffFilePath: handoffURL.path,
            transferredAt: Date(),
            sourceTurns: session.completedTurns,
            mode: .markdownHandoff,
            resumeCommand: nil
        )
        saveTransferRecord(record)

        return CrossAgentTransferResult(
            target: target,
            mode: .markdownHandoff,
            sessionTitle: effectiveTitle,
            externalId: nil,
            handoffFileURL: handoffURL,
            clipboardPrompt: clipboardPrompt,
            resumeCommand: nil,
            alreadyUpToDate: false,
            extractedTurnCount: extracted.turns.count,
            notes: [
                isTurkish
                    ? "Temiz Markdown bağlam dosyası kaydedildi ve hazır devralma istemi panoya kopyalandı."
                    : "Clean Markdown context file saved and ready-to-paste handoff prompt copied."
            ]
        )
    }

    // MARK: - Transfer Records Persistence + Codex Native Import Index

    public func loadTransferRecordsMap(for sessions: [ClaudeSessionCard]) -> [String: [ExternalAgentTarget: CrossAgentTransferRecord]] {
        var map: [String: [ExternalAgentTarget: CrossAgentTransferRecord]] = [:]

        // 1. Load ClaudeSYNC's saved records
        for rec in loadSavedRecords() {
            map[rec.claudeSessionId, default: [:]][rec.target] = rec
        }

        // 2. Also surface any Claude sessions already imported natively inside ~/.codex/external_agent_session_imports.json
        let codexNative = loadCodexNativeImportRecords()
        if !codexNative.isEmpty {
            for session in sessions {
                guard let path = session.transcriptPath?.standardizedFileURL.path,
                      let native = codexNative[path] else { continue }
                if map[session.sessionId]?[.codex] == nil {
                    let cwd = session.cwd.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : session.cwd
                    let rec = CrossAgentTransferRecord(
                        target: .codex,
                        claudeSessionId: session.sessionId,
                        claudeCliSessionId: session.cliSessionId,
                        sessionTitle: session.title,
                        cwd: cwd,
                        externalThreadId: native.importedThreadId,
                        handoffFilePath: nil,
                        transferredAt: Date(timeIntervalSince1970: TimeInterval(native.importedAt)),
                        sourceTurns: session.completedTurns,
                        mode: .nativeCodexImport,
                        resumeCommand: buildCLIResumeCommand(tool: "codex", args: "resume \(native.importedThreadId)", cwd: cwd)
                    )
                    map[session.sessionId, default: [:]][.codex] = rec
                }
            }
        }

        return map
    }

    /// Loads saved transfer records keyed by Antigravity conversation ID (`conversation.id`).
    public func loadAntigravityTransferRecordsMap() -> [String: [ExternalAgentTarget: CrossAgentTransferRecord]] {
        var map: [String: [ExternalAgentTarget: CrossAgentTransferRecord]] = [:]
        for rec in loadSavedRecords() where rec.claudeSessionId.hasPrefix("agv:") {
            let convId = String(rec.claudeSessionId.dropFirst(4))
            map[convId, default: [:]][rec.target] = rec
        }
        return map
    }

    private func loadSavedRecords() -> [CrossAgentTransferRecord] {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        guard let data = try? Data(contentsOf: recordsFileURL),
              let decoded = try? JSONDecoder().decode([CrossAgentTransferRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveTransferRecord(_ record: CrossAgentTransferRecord) {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        var all: [CrossAgentTransferRecord] = []
        if let data = try? Data(contentsOf: recordsFileURL),
           let decoded = try? JSONDecoder().decode([CrossAgentTransferRecord].self, from: data) {
            all = decoded
        }
        all.removeAll { $0.id == record.id }
        all.insert(record, at: 0)
        if all.count > 400 { all = Array(all.prefix(400)) }

        let fm = FileManager.default
        try? fm.createDirectory(at: recordsFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(all) {
            try? encoded.write(to: recordsFileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recordsFileURL.path)
        }
    }

    private struct CodexImportIndexFile: Decodable {
        struct Record: Decodable {
            let source_path: String
            let imported_thread_id: String
            let imported_at: Int64
        }
        let records: [Record]?
    }

    private func loadCodexNativeImportRecords() -> [String: (importedThreadId: String, importedAt: Int64)] {
        let indexURL = codexHomeURL.appendingPathComponent("external_agent_session_imports.json", isDirectory: false)
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(CodexImportIndexFile.self, from: data),
              let records = decoded.records else {
            return [:]
        }
        var out: [String: (String, Int64)] = [:]
        for r in records {
            let stdPath = URL(fileURLWithPath: r.source_path).standardizedFileURL.path
            out[stdPath] = (r.imported_thread_id, r.imported_at)
        }
        return out
    }

    private func lookupExistingCodexThreadId(forSourcePath path: String) -> String? {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        return loadCodexNativeImportRecords()[std]?.importedThreadId
    }

    // MARK: - Helpers

    private func augmentedEnvironment(codexHomeOverride: String?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let current = env["PATH"]?.split(separator: ":").map(String.init) ?? []
        var merged = extra
        for p in current where !merged.contains(p) {
            merged.append(p)
        }
        env["PATH"] = merged.joined(separator: ":")
        if let codexHomeOverride {
            env["CODEX_HOME"] = codexHomeOverride
        }
        return env
    }

    private func buildCLIResumeCommand(tool: String, args: String, cwd: String) -> String {
        let escapedCwd = cwd.replacingOccurrences(of: "'", with: "'\\''")
        if cwd.isEmpty {
            return "\(tool) \(args)"
        }
        return "cd '\(escapedCwd)' && \(tool) \(args)"
    }

    private func buildClipboardHandoffPrompt(
        title: String,
        handoffURL: URL,
        extracted: ExtractedTranscript,
        isTurkish: Bool,
        sourceAgentName: String = "Claude Code"
    ) -> String {
        let recentUser = extracted.turns.last(where: { $0.role == .user })?.text.prefix(400) ?? ""
        if isTurkish {
            return """
            \(sourceAgentName) oturumumdan devam ediyoruz: "\(title)"
            Proje dizini: \(extracted.cwd.isEmpty ? "(belirtilmedi)" : extracted.cwd)
            Tam oturum geçmişi ve dosya listesi şu yerel dosyada:
            \(handoffURL.path)

            Lütfen önce bu dosyayı oku, bağlamı devraldığını kısaca onayla ve kaldığımız yerden devam etmeye hazır ol.\(recentUser.isEmpty ? "" : "\n\nSon isteğim özetle şuydu:\n\(recentUser)")
            """
        } else {
            return """
            Continuing my \(sourceAgentName) session: "\(title)"
            Project directory: \(extracted.cwd.isEmpty ? "(unspecified)" : extracted.cwd)
            The full cleaned transcript and touched file list are saved locally at:
            \(handoffURL.path)

            Please read that handoff file first, briefly confirm you have the context, and get ready to continue.\(recentUser.isEmpty ? "" : "\n\nMy latest request was:\n\(recentUser)")
            """
        }
    }

    private func extractJSONObject(from text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        // Fallback: scan lines in reverse for the final JSON envelope
        for line in trimmed.split(separator: "\n").reversed() {
            let s = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("{"), let data = s.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return obj
            }
        }
        return nil
    }
}

/// Thread-safe bounded-timeout line reader for stdio JSON-RPC streams (`codex app-server`).
private final class LinePipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var queue: [String] = []
    private var eofReached = false
    private var buffer = Data()

    init(fileHandle: FileHandle) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            while let self {
                let chunk = fileHandle.availableData
                if chunk.isEmpty {
                    self.lock.lock()
                    if !self.buffer.isEmpty, let tail = String(data: self.buffer, encoding: .utf8) {
                        self.queue.append(tail)
                        self.buffer.removeAll()
                        self.semaphore.signal()
                    }
                    self.eofReached = true
                    self.lock.unlock()
                    self.semaphore.signal()
                    break
                }
                self.lock.lock()
                self.buffer.append(chunk)
                while let nlIndex = self.buffer.firstIndex(of: 0x0A) {
                    let lineData = self.buffer.subdata(in: self.buffer.startIndex..<nlIndex)
                    self.buffer.removeSubrange(self.buffer.startIndex...nlIndex)
                    if let lineStr = String(data: lineData, encoding: .utf8), !lineStr.isEmpty {
                        self.queue.append(lineStr)
                        self.semaphore.signal()
                    }
                }
                self.lock.unlock()
            }
        }
    }

    func waitForJSON(timeout: TimeInterval, matching predicate: ([String: Any]) -> Bool) -> [String: Any]? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let remaining = max(0.05, deadline.timeIntervalSinceNow)
            lock.lock()
            let hasQueued = !queue.isEmpty
            let isDone = eofReached
            if hasQueued {
                let line = queue.removeFirst()
                lock.unlock()
                if let data = line.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   predicate(obj) {
                    return obj
                }
                continue
            }
            lock.unlock()
            if isDone { return nil }
            _ = semaphore.wait(timeout: .now() + remaining)
        }
        return nil
    }
}
