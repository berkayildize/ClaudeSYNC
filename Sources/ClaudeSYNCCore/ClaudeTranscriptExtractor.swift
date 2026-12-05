import Foundation

/// Extracts clean, high-signal conversation history and touched file paths from Claude Code `.jsonl`
/// transcripts (including multi-hundred-MB transcripts via bounded head+tail streaming) and renders
/// portable Markdown handoff documents and compact Antigravity context-seeding prompts.
public struct ClaudeTranscriptExtractor: Sendable {
    public let handoffRootDir: URL

    /// Above 10 MB, read initial 512 KB (goal/start) + latest 4 MB tail (current state) for <50ms speed.
    private static let fullReadThresholdBytes: UInt64 = 10 * 1024 * 1024
    private static let headReadBytes: Int = 512 * 1024
    private static let tailReadBytes: UInt64 = 4 * 1024 * 1024

    public init(
        handoffRootDir: URL = URL(
            fileURLWithPath: ("~/Library/Application Support/ClaudeSYNC/handoffs" as NSString).expandingTildeInPath,
            isDirectory: true
        )
    ) {
        self.handoffRootDir = handoffRootDir
    }

    // MARK: - Extract Structured Turns

    public func extract(from session: ClaudeSessionCard, customTitle: String? = nil) -> ExtractedTranscript {
        let effectiveTitle = (customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? session.title

        guard let transcriptURL = session.transcriptPath,
              FileManager.default.fileExists(atPath: transcriptURL.path) else {
            return ExtractedTranscript(
                title: effectiveTitle,
                cwd: session.cwd,
                model: session.model,
                cliSessionId: session.cliSessionId,
                totalTurnsCount: session.completedTurns,
                turns: [],
                touchedFiles: [],
                wasSampledFromLargeFile: false
            )
        }

        let (rawLines, wasSampled) = readBoundedJSONLLines(from: transcriptURL)

        var turns: [ExtractedTurn] = []
        var touchedFilesOrdered: [String] = []
        var seenFiles: Set<String> = []
        var detectedModel = session.model

        func recordFile(_ path: String?) {
            guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  raw.count < 300,
                  !raw.contains("\n") else { return }
            let normalized = shortenPath(raw, relativeTo: session.cwd)
            if !seenFiles.contains(normalized) {
                seenFiles.insert(normalized)
                touchedFilesOrdered.append(normalized)
            }
        }

        for line in rawLines {
            // Fast prefilter before JSON parsing
            if !line.contains("\"user\"") && !line.contains("\"assistant\"") {
                continue
            }
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let recordType = (obj["type"] as? String)?.lowercased() ?? ""
            guard recordType == "user" || recordType == "assistant" else { continue }
            if obj["isMeta"] as? Bool == true { continue }
            if obj["isSidechain"] as? Bool == true { continue }

            guard let msg = obj["message"] as? [String: Any] else { continue }
            let roleStr = (msg["role"] as? String)?.lowercased() ?? recordType
            if let m = msg["model"] as? String, !m.isEmpty {
                detectedModel = m
            }

            let timestamp = (obj["timestamp"] as? String).flatMap(LiveUsageReader.parseISO8601)

            var textParts: [String] = []
            var toolsUsed: [String] = []

            if let strContent = msg["content"] as? String {
                let cleaned = cleanBoilerplate(strContent)
                if !cleaned.isEmpty {
                    textParts.append(cleaned)
                }
            } else if let blocks = msg["content"] as? [[String: Any]] {
                for block in blocks {
                    let bType = (block["type"] as? String)?.lowercased() ?? ""
                    switch bType {
                    case "text":
                        if let txt = block["text"] as? String {
                            let cleaned = cleanBoilerplate(txt)
                            if !cleaned.isEmpty {
                                textParts.append(cleaned)
                            }
                        }
                    case "tool_use":
                        if let name = block["name"] as? String, !name.isEmpty {
                            if !toolsUsed.contains(name) {
                                toolsUsed.append(name)
                            }
                            if let input = block["input"] as? [String: Any] {
                                recordFile(input["file_path"] as? String)
                                recordFile(input["path"] as? String)
                                recordFile(input["notebook_path"] as? String)
                            }
                        }
                    default:
                        // Skip thinking signatures, tool_result dumps, images
                        break
                    }
                }
            }

            let joinedText = textParts
                .joined(separator: "\n\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if roleStr == "user" {
                guard !joinedText.isEmpty else { continue }
                turns.append(ExtractedTurn(role: .user, text: joinedText, timestamp: timestamp))
            } else if roleStr == "assistant" {
                // Skip pure tool-call-only frames with no visible assistant prose
                guard !joinedText.isEmpty else { continue }
                // Merge consecutive assistant text blocks from the same streamed turn
                if let last = turns.last, last.role == .assistant {
                    let mergedTools = Array(NSOrderedSet(array: last.toolsUsed + toolsUsed)) as? [String] ?? last.toolsUsed
                    let mergedText = last.text == joinedText ? last.text : (last.text + "\n\n" + joinedText)
                    turns[turns.count - 1] = ExtractedTurn(
                        role: .assistant,
                        text: mergedText,
                        timestamp: timestamp ?? last.timestamp,
                        toolsUsed: mergedTools
                    )
                } else {
                    turns.append(ExtractedTurn(
                        role: .assistant,
                        text: joinedText,
                        timestamp: timestamp,
                        toolsUsed: toolsUsed
                    ))
                }
            }
        }

        let dedupedTurns = deduplicateAdjacent(turns)
        return ExtractedTranscript(
            title: effectiveTitle,
            cwd: session.cwd,
            model: detectedModel,
            cliSessionId: session.cliSessionId,
            totalTurnsCount: max(session.completedTurns, dedupedTurns.count),
            turns: dedupedTurns,
            touchedFiles: Array(touchedFilesOrdered.suffix(30)),
            wasSampledFromLargeFile: wasSampled
        )
    }

    // MARK: - Render Markdown Handoff Document

    public func renderMarkdownHandoff(
        for extracted: ExtractedTranscript,
        isTurkish: Bool,
        sourceAgentName: String = "Claude Code"
    ) -> String {
        var lines: [String] = []
        lines.append("# \(sourceAgentName) Session Handoff: \(extracted.title)")
        lines.append("")
        lines.append("> Exported locally by **ClaudeSYNC** (`github.com/berkayildize/ClaudeSYNC`)")
        lines.append("")
        lines.append("## Session Metadata")
        lines.append("- **Title:** \(extracted.title)")
        if !extracted.cwd.isEmpty {
            lines.append("- **Working Directory (`cwd`):** `\(extracted.cwd)`")
        }
        if let model = extracted.model, !model.isEmpty {
            lines.append("- **Previous Model:** `\(model)`")
        }
        if let cliId = extracted.cliSessionId, !cliId.isEmpty {
            lines.append("- **Source Session ID:** `\(cliId)`")
        }
        lines.append("- **Completed Turns:** \(extracted.totalTurnsCount)")
        lines.append("- **Extracted Messages:** \(extracted.turns.count)\(extracted.wasSampledFromLargeFile ? " (head + latest tail from large transcript)" : "")")
        lines.append("")

        if !extracted.touchedFiles.isEmpty {
            lines.append("## Key Files Referenced / Modified")
            for f in extracted.touchedFiles {
                lines.append("- `\(f)`")
            }
            lines.append("")
        }

        lines.append("## Conversation Transcript")
        lines.append("")

        // Keep up to 80 meaningful turns (first 6 + last 74 if longer) with generous per-message cap
        let selectedTurns = selectTurns(extracted.turns, headCount: 6, tailCount: 74)
        for (idx, turn) in selectedTurns.enumerated() {
            if idx == 6 && extracted.turns.count > 80 {
                lines.append("---")
                lines.append("_[\(extracted.turns.count - 80) earlier intermediate messages omitted for brevity]_")
                lines.append("---")
                lines.append("")
            }
            let roleLabel = turn.role == .user ? "### User" : "### Assistant"
            let toolBadge = turn.toolsUsed.isEmpty ? "" : " _(tools: \(turn.toolsUsed.prefix(6).joined(separator: ", ")))_"
            lines.append("\(roleLabel)\(toolBadge)")
            lines.append("")
            lines.append(truncate(turn.text, maxChars: 6_000))
            lines.append("")
        }

        if selectedTurns.isEmpty {
            lines.append(
                isTurkish
                    ? "_Bu oturum için metin mesajı bulunamadı; yalnızca meta bilgiler aktarıldı._"
                    : "_No text messages were extracted from this transcript; metadata only._"
            )
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    /// Writes the full portable Markdown handoff file atomically with `0600` permissions.
    public func writeHandoffFile(
        for extracted: ExtractedTranscript,
        sessionId: String,
        isTurkish: Bool,
        sourceAgentName: String = "Claude Code"
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: handoffRootDir, withIntermediateDirectories: true)

        let slug = sanitizeFilename(extracted.title)
        let shortId = String(sessionId.replacingOccurrences(of: "local_", with: "").prefix(8))
        let fileName = "\(slug)-\(shortId).md"
        let dstURL = handoffRootDir.appendingPathComponent(fileName, isDirectory: false)
        let markdown = renderMarkdownHandoff(for: extracted, isTurkish: isTurkish, sourceAgentName: sourceAgentName)

        let tmpURL = handoffRootDir.appendingPathComponent(".\(fileName).tmp-\(UUID().uuidString)")
        try Data(markdown.utf8).write(to: tmpURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
        if fm.fileExists(atPath: dstURL.path) {
            _ = try fm.replaceItemAt(dstURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: dstURL)
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dstURL.path)
        return dstURL
    }

    // MARK: - Build Compact Antigravity Context Seed Prompt

    /// Produces a focused, ~14 KB max prompt that seeds a live Antigravity conversation cleanly
    /// without triggering unwanted edits or terminal commands during the import turn.
    public func buildAntigravitySeedPrompt(
        for extracted: ExtractedTranscript,
        handoffFileURL: URL?,
        isTurkish: Bool
    ) -> String {
        var parts: [String] = []

        if isTurkish {
            parts.append("""
            [ClaudeSYNC Oturum Aktarımı — Claude Code'dan Devralınan Bağlam]

            Aşağıda Claude Code'da devam etmekte olduğum oturumun bağlamı ve son mesaj geçmişi yer alıyor.
            ÖNEMLİ KURALLAR (sadece bu ilk devralma turu için):
            1. Henüz hiçbir dosya düzenleme, komut çalıştırma veya araç çağrısı yapma.
            2. Bu oturumun bağlamını tam olarak hafızana al.
            3. Yanıtında yalnızca 3 kısa maddede: (a) oturumun ana amacını, (b) en son nerede kalındığını ve (c) benden sonraki talimatı beklediğini Türkçe olarak onayla.
            """)
        } else {
            parts.append("""
            [ClaudeSYNC Session Transfer — Context Imported from Claude Code]

            Below is the context and recent message history from my ongoing Claude Code session.
            IMPORTANT INSTRUCTIONS (for this initial handoff turn only):
            1. Do NOT edit any files, run any commands, or invoke tools yet.
            2. Absorb this session's full context so we can continue seamlessly.
            3. Reply concisely in 3 short bullet points confirming: (a) the session goal, (b) where work left off, and (c) that you are ready for my next instruction.
            """)
        }

        var meta = """
        ---
        Session Title: \(extracted.title)
        Working Directory: \(extracted.cwd.isEmpty ? "(unspecified)" : extracted.cwd)
        Previous Model: \(extracted.model ?? "Claude")
        Total Turns: \(extracted.totalTurnsCount)
        """
        if let hURL = handoffFileURL {
            meta += "\nFull Transcript Backup (readable anytime via read_file): \(hURL.path)"
        }
        if !extracted.touchedFiles.isEmpty {
            meta += "\nKey Files Touched:\n" + extracted.touchedFiles.prefix(18).map { "- \($0)" }.joined(separator: "\n")
        }
        parts.append(meta)

        // Include first 2 turns (original objective) + last 12 turns (immediate active state) within ~12 KB budget
        let selected = selectTurns(extracted.turns, headCount: 2, tailCount: 12)
        if !selected.isEmpty {
            var transcriptLines: [String] = ["---", "Recent Conversation History:"]
            var budget = 11_500
            for (idx, turn) in selected.enumerated() {
                if idx == 2 && extracted.turns.count > 14 {
                    transcriptLines.append("... [\(extracted.turns.count - 14) intermediate turns archived in full handoff file] ...")
                }
                let tag = turn.role == .user ? "USER" : "ASSISTANT"
                let perTurnCap = idx >= selected.count - 4 ? 1_600 : 750
                let snippet = truncate(turn.text, maxChars: min(perTurnCap, max(200, budget)))
                let entry = "\n[\(tag)]: \(snippet)"
                if entry.count > budget && idx >= 2 {
                    break
                }
                transcriptLines.append(entry)
                budget -= entry.count
            }
            parts.append(transcriptLines.joined(separator: "\n"))
        }

        return parts.joined(separator: "\n\n")
    }

    // MARK: - Private Helpers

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

        // Large file: read head chunk + tail chunk cleanly
        try? handle.seek(toOffset: 0)
        let headData = (try? handle.read(upToCount: Self.headReadBytes)) ?? Data()
        var headLines = String(decoding: headData, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        if headLines.count > 1 { headLines.removeLast() } // drop potentially truncated last line

        let tailOffset = fileSize > Self.tailReadBytes ? (fileSize - Self.tailReadBytes) : 0
        try? handle.seek(toOffset: tailOffset)
        let tailData = (try? handle.readToEnd()) ?? Data()
        var tailLines = String(decoding: tailData, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        if tailOffset > 0 && !tailLines.isEmpty { tailLines.removeFirst() } // drop potentially partial first line

        return (headLines + tailLines, true)
    }

    private func cleanBoilerplate(_ input: String) -> String {
        var s = input
        // Remove XML-style Claude Code system injections that pollute handoffs
        let tagPairs = [
            ("<system-reminder>", "</system-reminder>"),
            ("<local-command-caveat>", "</local-command-caveat>"),
            ("<local-command-stdout>", "</local-command-stdout>"),
            ("<command-message>", "</command-message>"),
            ("<command-name>", "</command-name>"),
            ("<command-args>", "</command-args>")
        ]
        for (openTag, closeTag) in tagPairs {
            while let start = s.range(of: openTag),
                  let end = s.range(of: closeTag, range: start.upperBound..<s.endIndex) {
                s.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func selectTurns(_ turns: [ExtractedTurn], headCount: Int, tailCount: Int) -> [ExtractedTurn] {
        guard turns.count > headCount + tailCount else { return turns }
        return Array(turns.prefix(headCount)) + Array(turns.suffix(tailCount))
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

    private func truncate(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxChars)
        return String(text[..<idx]) + "\n… [truncated]"
    }

    private func shortenPath(_ path: String, relativeTo cwd: String) -> String {
        guard !cwd.isEmpty else { return path }
        let prefix = cwd.hasSuffix("/") ? cwd : (cwd + "/")
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let collapsed = raw
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
        let joined = String(collapsed)
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let clipped = String(joined.prefix(48))
        return clipped.isEmpty ? "claude-session" : clipped
    }
}
