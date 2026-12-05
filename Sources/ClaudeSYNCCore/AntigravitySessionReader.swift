import Foundation
import SQLite3

/// Discovers local Google Antigravity conversations (read-only SQLite + `.pbtxt` titles + `transcript.jsonl`)
/// and extracts clean, high-signal transcripts ready to export natively to Claude Code Desktop or ChatGPT Codex.
public struct AntigravitySessionReader: Sendable {
    public let antigravityRootURL: URL

    private static let fullReadThresholdBytes: UInt64 = 10 * 1024 * 1024
    private static let headReadBytes: Int = 512 * 1024
    private static let tailReadBytes: UInt64 = 4 * 1024 * 1024

    public init(
        antigravityRootURL: URL = URL(
            fileURLWithPath: ("~/.gemini/antigravity" as NSString).expandingTildeInPath,
            isDirectory: true
        )
    ) {
        self.antigravityRootURL = antigravityRootURL
    }

    public var summariesDBURL: URL {
        antigravityRootURL.appendingPathComponent("conversation_summaries.db", isDirectory: false)
    }

    public var annotationsDirURL: URL {
        antigravityRootURL.appendingPathComponent("annotations", isDirectory: true)
    }

    public var brainDirURL: URL {
        antigravityRootURL.appendingPathComponent("brain", isDirectory: true)
    }

    // MARK: - Discover Top-Level Antigravity Conversations

    public func discoverConversations(projects: [AntigravityProjectInfo] = []) -> [AntigravityConversation] {
        let fm = FileManager.default
        let projectById = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })

        var byId: [String: AntigravityConversation] = [:]
        var excludedSubagentIds: Set<String> = []

        if fm.fileExists(atPath: summariesDBURL.path) {
            let dbResult = readConversationsFromSQLite(projectById: projectById, fm: fm)
            for conv in dbResult.conversations {
                byId[conv.id] = conv
            }
            excludedSubagentIds = dbResult.subagentIds
        }

        // Also discover any top-level conversation present under brain/<id>/.system_generated/logs/transcript.jsonl
        // that may not have been indexed in conversation_summaries.db yet (skipping known subagents).
        if let brainEntries = try? fm.contentsOfDirectory(
            at: brainDirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in brainEntries {
                let id = entry.lastPathComponent
                guard UUID(uuidString: id) != nil,
                      byId[id] == nil,
                      !excludedSubagentIds.contains(id) else { continue }
                let logURL = entry.appendingPathComponent(".system_generated/logs/transcript.jsonl", isDirectory: false)
                guard fm.fileExists(atPath: logURL.path) else { continue }

                let vals = try? logURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let size = Int64(vals?.fileSize ?? 0)
                guard size > 0 else { continue }
                let mdate = vals?.contentModificationDate ?? Date()
                let title = readAnnotationTitle(conversationId: id)
                    ?? "Antigravity (\(String(id.prefix(8))))"

                byId[id] = AntigravityConversation(
                    id: id,
                    title: title,
                    preview: "",
                    cwd: "",
                    projectId: nil,
                    projectName: nil,
                    stepCount: 0,
                    lastModifiedAt: mdate,
                    transcriptPath: logURL,
                    transcriptSizeBytes: size,
                    status: nil,
                    source: "brain"
                )
            }
        }

        return byId.values.sorted { a, b in
            if a.lastModifiedAt != b.lastModifiedAt {
                return a.lastModifiedAt > b.lastModifiedAt
            }
            return a.id < b.id
        }
    }

    // MARK: - Extract Clean Transcript

    public func extractTranscript(
        from conversation: AntigravityConversation,
        customTitle: String? = nil
    ) -> ExtractedTranscript {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? conversation.title

        let logURL: URL? = {
            if let existing = conversation.transcriptPath,
               FileManager.default.fileExists(atPath: existing.path) {
                return existing
            }
            let defaultURL = brainDirURL
                .appendingPathComponent(conversation.id, isDirectory: true)
                .appendingPathComponent(".system_generated/logs/transcript.jsonl", isDirectory: false)
            return FileManager.default.fileExists(atPath: defaultURL.path) ? defaultURL : nil
        }()

        if let logURL {
            return parseTranscriptJSONL(
                at: logURL,
                conversation: conversation,
                effectiveTitle: effectiveTitle
            )
        }

        // Fallback to FTS text inside conversation_summaries.db when transcript.jsonl is unavailable
        if let ftsTurns = readFTSTurns(conversationId: conversation.id), !ftsTurns.isEmpty {
            return ExtractedTranscript(
                title: effectiveTitle,
                cwd: conversation.cwd,
                model: "Antigravity",
                cliSessionId: conversation.id,
                totalTurnsCount: max(conversation.stepCount, ftsTurns.count),
                turns: ftsTurns,
                touchedFiles: [],
                wasSampledFromLargeFile: false
            )
        }

        // Minimal fallback from preview
        var fallbackTurns: [ExtractedTurn] = []
        let cleanedPreview = conversation.preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedPreview.isEmpty {
            fallbackTurns.append(ExtractedTurn(role: .user, text: cleanedPreview, timestamp: conversation.lastModifiedAt))
        }

        return ExtractedTranscript(
            title: effectiveTitle,
            cwd: conversation.cwd,
            model: "Antigravity",
            cliSessionId: conversation.id,
            totalTurnsCount: max(conversation.stepCount, fallbackTurns.count),
            turns: fallbackTurns,
            touchedFiles: [],
            wasSampledFromLargeFile: false
        )
    }

    // MARK: - SQLite Read-Only Queries

    private func readConversationsFromSQLite(
        projectById: [String: AntigravityProjectInfo],
        fm: FileManager
    ) -> (conversations: [AntigravityConversation], subagentIds: Set<String>) {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(summariesDBURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return ([], [])
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)

        // Collect all subagent / nested conversation IDs so the brain/ fallback never re-adds them
        var subagentIds: Set<String> = []
        let subSQL = """
        SELECT conversation_id FROM conversation_summaries
        WHERE (parent_conversation_id IS NOT NULL AND parent_conversation_id != '')
           OR (nesting_depth IS NOT NULL AND nesting_depth > 0)
        """
        var subStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, subSQL, -1, &subStmt, nil) == SQLITE_OK, let subStmt {
            while sqlite3_step(subStmt) == SQLITE_ROW {
                if let sid = columnString(subStmt, 0), !sid.isEmpty {
                    subagentIds.insert(sid)
                }
            }
            sqlite3_finalize(subStmt)
        }

        let sql = """
        SELECT conversation_id, title, preview, step_count, last_modified_time,
               workspace_uris, status, source, project_id
        FROM conversation_summaries
        WHERE (parent_conversation_id IS NULL OR parent_conversation_id = '')
          AND (nesting_depth IS NULL OR nesting_depth = 0)
        ORDER BY last_modified_time DESC
        LIMIT 250
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return ([], subagentIds)
        }
        defer { sqlite3_finalize(stmt) }

        var results: [AntigravityConversation] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnString(stmt, 0), !id.isEmpty else { continue }
            let dbTitle = columnString(stmt, 1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let preview = columnString(stmt, 2)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let stepCount = Int(sqlite3_column_int(stmt, 3))
            let modStr = columnString(stmt, 4) ?? ""
            let wsJson = columnString(stmt, 5) ?? ""
            let status = columnString(stmt, 6)
            let source = columnString(stmt, 7)
            let rawProjId = columnString(stmt, 8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let projectId = (rawProjId == nil || rawProjId == "" || rawProjId == "outside-of-project") ? nil : rawProjId

            let matchedProject = projectId.flatMap { projectById[$0] }
            let cwd = Self.resolveWorkspacePath(workspaceURIsJSON: wsJson, fallbackProject: matchedProject)

            let logURL = brainDirURL
                .appendingPathComponent(id, isDirectory: true)
                .appendingPathComponent(".system_generated/logs/transcript.jsonl", isDirectory: false)
            let hasTranscript = fm.fileExists(atPath: logURL.path)
            let transcriptSize: Int64? = hasTranscript
                ? (try? logURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                : nil

            // Skip completely empty ghost entries that have no steps, no transcript, and no preview
            if stepCount <= 0 && !hasTranscript && preview.isEmpty && dbTitle.isEmpty {
                continue
            }

            let pbtxtTitle = readAnnotationTitle(conversationId: id)
            let title: String = {
                if let t = pbtxtTitle, !t.isEmpty { return t }
                if !dbTitle.isEmpty { return dbTitle }
                let firstLine = preview
                    .split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
                if let fl = firstLine, !fl.isEmpty {
                    return String(fl.prefix(80))
                }
                return "Antigravity (\(String(id.prefix(8))))"
            }()

            let modDate = Self.parseAntigravityTimestamp(modStr)
                ?? (hasTranscript ? (try? logURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) : nil)
                ?? .distantPast

            results.append(AntigravityConversation(
                id: id,
                title: title,
                preview: preview,
                cwd: cwd,
                projectId: projectId,
                projectName: matchedProject?.name,
                stepCount: stepCount,
                lastModifiedAt: modDate,
                transcriptPath: hasTranscript ? logURL : nil,
                transcriptSizeBytes: transcriptSize,
                status: status,
                source: source
            ))
        }

        return (results, subagentIds)
    }

    private func readFTSTurns(conversationId: String) -> [ExtractedTurn]? {
        guard FileManager.default.fileExists(atPath: summariesDBURL.path) else { return nil }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(summariesDBURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)

        let sql = "SELECT user_body, agent_body FROM conversations_fts WHERE conversation_id = ? LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        conversationId.withCString { cStr in
            _ = sqlite3_bind_text(stmt, 1, cStr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let userBody = (columnString(stmt, 0) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let agentBody = (columnString(stmt, 1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var turns: [ExtractedTurn] = []
        if !userBody.isEmpty {
            turns.append(ExtractedTurn(role: .user, text: Self.cleanUserInput(userBody)))
        }
        if !agentBody.isEmpty {
            turns.append(ExtractedTurn(role: .assistant, text: agentBody))
        }
        return turns
    }

    private func columnString(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    // MARK: - Protobuf-Text Annotation Title Parser

    public func readAnnotationTitle(conversationId: String) -> String? {
        let pbtxtURL = annotationsDirURL.appendingPathComponent("\(conversationId).pbtxt", isDirectory: false)
        guard let data = try? Data(contentsOf: pbtxtURL) else { return nil }
        return Self.parsePbtxtTitle(from: data)
    }

    /// Parses `title:"..."` from Antigravity's `.pbtxt` file, cleanly decoding both raw UTF-8 bytes
    /// and protobuf-text octal escapes (e.g. `\303\207` -> `Ç`, `\305\237` -> `ş`).
    public static func parsePbtxtTitle(from data: Data) -> String? {
        let bytes = Array(data)
        let marker: [UInt8] = Array("title:\"".utf8)
        guard bytes.count > marker.count else { return nil }

        // Locate `title:"`
        var startIdx: Int? = nil
        outer: for i in 0...(bytes.count - marker.count) {
            for j in 0..<marker.count {
                if bytes[i + j] != marker[j] {
                    continue outer
                }
            }
            // Make sure it's either start of file or preceded by whitespace
            if i == 0 || bytes[i - 1] == 0x20 || bytes[i - 1] == 0x0A || bytes[i - 1] == 0x0D || bytes[i - 1] == 0x09 {
                startIdx = i + marker.count
                break
            }
        }
        guard var idx = startIdx else { return nil }

        var decodedBytes: [UInt8] = []
        while idx < bytes.count {
            let b = bytes[idx]
            if b == 0x22 { // closing `"`
                break
            }
            if b == 0x5C && idx + 1 < bytes.count { // backslash escape
                let next = bytes[idx + 1]
                // 3-digit octal escape: \ooo
                if idx + 3 < bytes.count,
                   (0x30...0x37).contains(next),
                   (0x30...0x37).contains(bytes[idx + 2]),
                   (0x30...0x37).contains(bytes[idx + 3]) {
                    let val = Int(next - 0x30) * 64 + Int(bytes[idx + 2] - 0x30) * 8 + Int(bytes[idx + 3] - 0x30)
                    if val >= 0 && val <= 255 {
                        decodedBytes.append(UInt8(val))
                        idx += 4
                        continue
                    }
                }
                switch next {
                case 0x6E: decodedBytes.append(0x0A) // \n
                case 0x72: decodedBytes.append(0x0D) // \r
                case 0x74: decodedBytes.append(0x09) // \t
                case 0x22: decodedBytes.append(0x22) // \"
                case 0x27: decodedBytes.append(0x27) // \'
                case 0x5C: decodedBytes.append(0x5C) // \\
                default: decodedBytes.append(next)
                }
                idx += 2
            } else {
                decodedBytes.append(b)
                idx += 1
            }
        }

        let str = String(decoding: decodedBytes, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? nil : str
    }

    // MARK: - Transcript JSONL Parsing

    private func parseTranscriptJSONL(
        at url: URL,
        conversation: AntigravityConversation,
        effectiveTitle: String
    ) -> ExtractedTranscript {
        let (rawLines, wasSampled) = readBoundedJSONLLines(from: url)

        var turns: [ExtractedTurn] = []
        var touchedFilesOrdered: [String] = []
        var seenFiles: Set<String> = []
        var detectedModel: String? = nil

        func recordFile(_ path: String?) {
            guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  raw.count < 320,
                  !raw.contains("\n"),
                  raw != "/" else { return }
            let normalized = shortenPath(raw, relativeTo: conversation.cwd)
            if !seenFiles.contains(normalized) {
                seenFiles.insert(normalized)
                touchedFilesOrdered.append(normalized)
            }
        }

        for line in rawLines {
            if !line.contains("USER_INPUT") && !line.contains("PLANNER_RESPONSE") {
                continue
            }
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let stepType = (obj["type"] as? String) ?? ""
            let timestamp = (obj["created_at"] as? String).flatMap(LiveUsageReader.parseISO8601)

            if stepType == "USER_INPUT" {
                let rawContent = (obj["content"] as? String) ?? ""
                let cleaned = Self.cleanUserInput(rawContent)
                guard !cleaned.isEmpty else { continue }
                turns.append(ExtractedTurn(role: .user, text: cleaned, timestamp: timestamp))
            } else if stepType == "PLANNER_RESPONSE" {
                if let m = obj["model"] as? String, !m.isEmpty {
                    detectedModel = m
                }

                var toolsUsed: [String] = []
                if let calls = obj["tool_calls"] as? [[String: Any]] {
                    for call in calls {
                        if let name = call["name"] as? String, !name.isEmpty, !toolsUsed.contains(name) {
                            toolsUsed.append(name)
                        }
                        if let args = call["args"] as? [String: Any] {
                            for key in ["Path", "TargetFile", "AbsolutePath", "FilePath", "file_path", "path", "SearchPath", "DirectoryPath"] {
                                if let p = args[key] as? String {
                                    recordFile(p)
                                }
                            }
                        }
                    }
                }

                let rawText = (obj["content"] as? String)
                    ?? (obj["response"] as? String)
                    ?? ""
                let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }

                if let last = turns.last, last.role == .assistant {
                    let mergedTools = Array(NSOrderedSet(array: last.toolsUsed + toolsUsed)) as? [String] ?? last.toolsUsed
                    let mergedText = last.text == cleaned ? last.text : (last.text + "\n\n" + cleaned)
                    turns[turns.count - 1] = ExtractedTurn(
                        role: .assistant,
                        text: mergedText,
                        timestamp: timestamp ?? last.timestamp,
                        toolsUsed: mergedTools
                    )
                } else {
                    turns.append(ExtractedTurn(
                        role: .assistant,
                        text: cleaned,
                        timestamp: timestamp,
                        toolsUsed: toolsUsed
                    ))
                }
            }
        }

        let deduped = deduplicateAdjacent(turns)
        return ExtractedTranscript(
            title: effectiveTitle,
            cwd: conversation.cwd,
            model: detectedModel ?? "Antigravity",
            cliSessionId: conversation.id,
            totalTurnsCount: max(conversation.stepCount, deduped.count),
            turns: deduped,
            touchedFiles: Array(touchedFilesOrdered.suffix(30)),
            wasSampledFromLargeFile: wasSampled
        )
    }

    // MARK: - Helpers

    public static func cleanUserInput(_ raw: String) -> String {
        var s = raw
        // If wrapped in <USER_REQUEST>...</USER_REQUEST>, prefer the exact user request text
        if let openRange = s.range(of: "<USER_REQUEST>"),
           let closeRange = s.range(of: "</USER_REQUEST>", range: openRange.upperBound..<s.endIndex) {
            s = String(s[openRange.upperBound..<closeRange.lowerBound])
        } else {
            // Strip Antigravity system/metadata blocks
            let stripPairs = [
                ("<ADDITIONAL_METADATA>", "</ADDITIONAL_METADATA>"),
                ("<CONTEXT_SUMMARY>", "</CONTEXT_SUMMARY>"),
                ("<SYSTEM_MESSAGE>", "</SYSTEM_MESSAGE>")
            ]
            for (openTag, closeTag) in stripPairs {
                while let start = s.range(of: openTag),
                      let end = s.range(of: closeTag, range: start.upperBound..<s.endIndex) {
                    s.removeSubrange(start.lowerBound..<end.upperBound)
                }
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func resolveWorkspacePath(
        workspaceURIsJSON: String,
        fallbackProject: AntigravityProjectInfo?
    ) -> String {
        if let data = workspaceURIsJSON.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String] {
            for uriStr in arr {
                if let url = URL(string: uriStr), url.isFileURL {
                    let path = url.standardizedFileURL.path
                    if !path.isEmpty && path != "/" {
                        return path
                    }
                } else if uriStr.hasPrefix("/") && uriStr != "/" {
                    return uriStr
                }
            }
        }
        if let folder = fallbackProject?.folderPaths.first(where: { !$0.isEmpty && $0 != "/" }) {
            return folder
        }
        return ""
    }

    public static func parseAntigravityTimestamp(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Normalize SQLite format "2026-12-05 09:33:56.134161+00:00" -> ISO-8601
        let isoCandidate = trimmed.replacingOccurrences(of: " ", with: "T")
        if let d = LiveUsageReader.parseISO8601(isoCandidate) {
            return d
        }
        // Fallback: strip fractional seconds if >3 digits tripped ISO8601DateFormatter
        let cleaned = isoCandidate.replacingOccurrences(
            of: #"\.\d+(?=[+-Z])"#,
            with: "",
            options: .regularExpression
        )
        return LiveUsageReader.parseISO8601(cleaned)
    }

    private func readBoundedJSONLLines(from url: URL) -> ([String], Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ([], false) }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return ([], false)
        }

        if fileSize <= Self.fullReadThresholdBytes {
            try? handle.seek(toOffset: 0)
            let data = (try? handle.readToEnd()) ?? Data()
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            return (text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init), false)
        }

        try? handle.seek(toOffset: 0)
        let headData = (try? handle.read(upToCount: Self.headReadBytes)) ?? Data()
        var headLines = String(decoding: headData, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        if headLines.count > 1 { headLines.removeLast() }

        let tailOffset = fileSize > Self.tailReadBytes ? (fileSize - Self.tailReadBytes) : 0
        try? handle.seek(toOffset: tailOffset)
        let tailData = (try? handle.readToEnd()) ?? Data()
        var tailLines = String(decoding: tailData, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        if tailOffset > 0 && !tailLines.isEmpty { tailLines.removeFirst() }

        return (headLines + tailLines, true)
    }

    private func deduplicateAdjacent(_ turns: [ExtractedTurn]) -> [ExtractedTurn] {
        var out: [ExtractedTurn] = []
        out.reserveCapacity(turns.count)
        for t in turns {
            if let prev = out.last, prev.role == t.role, prev.text == t.text {
                continue
            }
            out.append(t)
        }
        return out
    }

    private func shortenPath(_ path: String, relativeTo cwd: String) -> String {
        guard !cwd.isEmpty else { return path }
        let prefix = cwd.hasSuffix("/") ? cwd : (cwd + "/")
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }
}
