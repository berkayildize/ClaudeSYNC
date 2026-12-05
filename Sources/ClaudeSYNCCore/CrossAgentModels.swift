import Foundation

public enum ExternalAgentTarget: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude = "claude"
    case codex = "codex"
    case antigravity = "antigravity"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "ChatGPT Codex"
        case .antigravity: return "Antigravity"
        }
    }

    public var shortBadge: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "AGY"
        }
    }
}

public enum CrossAgentTransferMode: String, Codable, Equatable, Hashable, Sendable {
    case nativeClaudeImport = "nativeClaudeImport"
    case nativeCodexImport = "nativeCodexImport"
    case antigravityLiveConversation = "antigravityLiveConversation"
    case markdownHandoff = "markdownHandoff"
}

public struct AntigravityConversation: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let preview: String
    public let cwd: String
    public let projectId: String?
    public let projectName: String?
    public let stepCount: Int
    public let lastModifiedAt: Date
    public let transcriptPath: URL?
    public let transcriptSizeBytes: Int64?
    public let status: String?
    public let source: String?

    public init(
        id: String,
        title: String,
        preview: String,
        cwd: String,
        projectId: String? = nil,
        projectName: String? = nil,
        stepCount: Int = 0,
        lastModifiedAt: Date = Date(),
        transcriptPath: URL? = nil,
        transcriptSizeBytes: Int64? = nil,
        status: String? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.title = title
        self.preview = preview
        self.cwd = cwd
        self.projectId = projectId
        self.projectName = projectName
        self.stepCount = stepCount
        self.lastModifiedAt = lastModifiedAt
        self.transcriptPath = transcriptPath
        self.transcriptSizeBytes = transcriptSizeBytes
        self.status = status
        self.source = source
    }

    public var displayProjectName: String {
        if let p = projectName?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            return p
        }
        if !cwd.isEmpty {
            let last = URL(fileURLWithPath: cwd).lastPathComponent
            if !last.isEmpty && last != "/" { return last }
        }
        return ""
    }

    public var formattedTranscriptSize: String? {
        guard let bytes = transcriptSizeBytes, bytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    public var agyResumeCommand: String {
        if !cwd.isEmpty {
            let escaped = cwd.replacingOccurrences(of: "'", with: "'\\''")
            return "cd '\(escaped)' && agy --conversation \(id)"
        }
        return "agy --conversation \(id)"
    }

    public var recordSourceKey: String {
        "agv:\(id)"
    }
}

public struct AntigravityProjectInfo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let folderPaths: [String]
    public let isDefaultCLI: Bool

    public init(id: String, name: String, folderPaths: [String], isDefaultCLI: Bool = false) {
        self.id = id
        self.name = name
        self.folderPaths = folderPaths
        self.isDefaultCLI = isDefaultCLI
    }
}

public struct AntigravityModelInfo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

public struct ExternalAgentAvailability: Equatable, Sendable {
    public let codexCLIPath: String?
    public let codexAppInstalled: Bool
    public let agyCLIPath: String?
    public let antigravityAppInstalled: Bool
    public let antigravityIDEInstalled: Bool
    public let antigravityProjects: [AntigravityProjectInfo]
    public let antigravityModels: [AntigravityModelInfo]

    public init(
        codexCLIPath: String? = nil,
        codexAppInstalled: Bool = false,
        agyCLIPath: String? = nil,
        antigravityAppInstalled: Bool = false,
        antigravityIDEInstalled: Bool = false,
        antigravityProjects: [AntigravityProjectInfo] = [],
        antigravityModels: [AntigravityModelInfo] = []
    ) {
        self.codexCLIPath = codexCLIPath
        self.codexAppInstalled = codexAppInstalled
        self.agyCLIPath = agyCLIPath
        self.antigravityAppInstalled = antigravityAppInstalled
        self.antigravityIDEInstalled = antigravityIDEInstalled
        self.antigravityProjects = antigravityProjects
        self.antigravityModels = antigravityModels
    }

    public var canNativeImportCodex: Bool { codexCLIPath != nil }
    public var canSeedAntigravityLive: Bool { agyCLIPath != nil }

    /// Picks a fast, reliable default model ID from the user's live `agy models` list.
    public var preferredAntigravityModel: AntigravityModelInfo? {
        let nonOrchestrator = antigravityModels.filter { !$0.id.localizedCaseInsensitiveContains("orchestrator") }
        let pool = nonOrchestrator.isEmpty ? antigravityModels : nonOrchestrator
        let preferredPatterns = ["carbon-medium", "carbon-low", "hydrogen-low", "neon-low", "medium", "low"]
        for pat in preferredPatterns {
            if let match = pool.first(where: { $0.id.lowercased().contains(pat) }) {
                return match
            }
        }
        return pool.first
    }

    public static let empty = ExternalAgentAvailability()

    /// Finds the best matching Antigravity project for a given local working directory.
    public func matchingAntigravityProject(for cwd: String) -> AntigravityProjectInfo? {
        guard !cwd.isEmpty else { return antigravityProjects.first(where: { !$0.isDefaultCLI }) ?? antigravityProjects.first }
        let stdCwd = URL(fileURLWithPath: cwd).standardizedFileURL.path.lowercased()
        let baseName = URL(fileURLWithPath: cwd).lastPathComponent.lowercased()

        // 1. Exact or parent/child folder URI match
        for proj in antigravityProjects {
            for folder in proj.folderPaths {
                let stdFolder = URL(fileURLWithPath: folder).standardizedFileURL.path.lowercased()
                if stdCwd == stdFolder || stdCwd.hasPrefix(stdFolder + "/") || stdFolder.hasPrefix(stdCwd + "/") {
                    return proj
                }
            }
        }
        // 2. Project name match (e.g. "eaypi" matching ".../eaypi-o2" or ".../eaypi")
        for proj in antigravityProjects where !proj.isDefaultCLI {
            let pName = proj.name.lowercased()
            if !pName.isEmpty && (baseName == pName || baseName.hasPrefix(pName + "-") || stdCwd.contains("/\(pName)/") || stdCwd.contains("/\(pName)-")) {
                return proj
            }
        }
        return nil
    }
}

public struct CrossAgentTransferRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let target: ExternalAgentTarget
    public let claudeSessionId: String
    public let claudeCliSessionId: String?
    public let sessionTitle: String
    public let cwd: String
    public let externalThreadId: String?
    public let handoffFilePath: String?
    public let projectId: String?
    public let projectName: String?
    public let transferredAt: Date
    public let sourceTurns: Int
    public let mode: CrossAgentTransferMode
    public let resumeCommand: String?

    public init(
        target: ExternalAgentTarget,
        claudeSessionId: String,
        claudeCliSessionId: String?,
        sessionTitle: String,
        cwd: String,
        externalThreadId: String?,
        handoffFilePath: String?,
        projectId: String? = nil,
        projectName: String? = nil,
        transferredAt: Date = Date(),
        sourceTurns: Int,
        mode: CrossAgentTransferMode,
        resumeCommand: String?
    ) {
        self.id = "\(target.rawValue)|\(claudeSessionId)"
        self.target = target
        self.claudeSessionId = claudeSessionId
        self.claudeCliSessionId = claudeCliSessionId
        self.sessionTitle = sessionTitle
        self.cwd = cwd
        self.externalThreadId = externalThreadId
        self.handoffFilePath = handoffFilePath
        self.projectId = projectId
        self.projectName = projectName
        self.transferredAt = transferredAt
        self.sourceTurns = sourceTurns
        self.mode = mode
        self.resumeCommand = resumeCommand
    }
}

public struct CrossAgentTransferResult: Equatable, Sendable {
    public let target: ExternalAgentTarget
    public let mode: CrossAgentTransferMode
    public let sessionTitle: String
    public let externalId: String?
    public let handoffFileURL: URL?
    public let clipboardPrompt: String?
    public let resumeCommand: String?
    public let projectId: String?
    public let projectName: String?
    public let alreadyUpToDate: Bool
    public let extractedTurnCount: Int
    public let assistantPreview: String?
    public let targetAccountId: String?
    public let targetAccountName: String?
    public let notes: [String]

    public init(
        target: ExternalAgentTarget,
        mode: CrossAgentTransferMode,
        sessionTitle: String,
        externalId: String?,
        handoffFileURL: URL?,
        clipboardPrompt: String? = nil,
        resumeCommand: String?,
        projectId: String? = nil,
        projectName: String? = nil,
        alreadyUpToDate: Bool = false,
        extractedTurnCount: Int = 0,
        assistantPreview: String? = nil,
        targetAccountId: String? = nil,
        targetAccountName: String? = nil,
        notes: [String] = []
    ) {
        self.target = target
        self.mode = mode
        self.sessionTitle = sessionTitle
        self.externalId = externalId
        self.handoffFileURL = handoffFileURL
        self.clipboardPrompt = clipboardPrompt
        self.resumeCommand = resumeCommand
        self.projectId = projectId
        self.projectName = projectName
        self.alreadyUpToDate = alreadyUpToDate
        self.extractedTurnCount = extractedTurnCount
        self.assistantPreview = assistantPreview
        self.targetAccountId = targetAccountId
        self.targetAccountName = targetAccountName
        self.notes = notes
    }
}

public struct ExtractedTurn: Equatable, Sendable {
    public enum Role: String, Sendable {
        case user
        case assistant
    }

    public let role: Role
    public let text: String
    public let timestamp: Date?
    public let toolsUsed: [String]

    public init(role: Role, text: String, timestamp: Date? = nil, toolsUsed: [String] = []) {
        self.role = role
        self.text = text
        self.timestamp = timestamp
        self.toolsUsed = toolsUsed
    }
}

public struct ExtractedTranscript: Equatable, Sendable {
    public let title: String
    public let cwd: String
    public let model: String?
    public let cliSessionId: String?
    public let totalTurnsCount: Int
    public let turns: [ExtractedTurn]
    public let touchedFiles: [String]
    public let wasSampledFromLargeFile: Bool

    public init(
        title: String,
        cwd: String,
        model: String?,
        cliSessionId: String?,
        totalTurnsCount: Int,
        turns: [ExtractedTurn],
        touchedFiles: [String],
        wasSampledFromLargeFile: Bool
    ) {
        self.title = title
        self.cwd = cwd
        self.model = model
        self.cliSessionId = cliSessionId
        self.totalTurnsCount = totalTurnsCount
        self.turns = turns
        self.touchedFiles = touchedFiles
        self.wasSampledFromLargeFile = wasSampledFromLargeFile
    }
}

public enum CrossAgentError: LocalizedError, Sendable {
    case missingTranscript(String)
    case missingAntigravityTranscript(String)
    case cliNotInstalled(ExternalAgentTarget)
    case processLaunchFailed(String)
    case claudeImportFailed(String)
    case codexImportFailed(String)
    case antigravitySeedFailed(String)
    case timedOut(ExternalAgentTarget)

    public var errorDescription: String? {
        switch self {
        case .missingTranscript(let title):
            return "'\(title)' oturumu için yerel Claude .jsonl konuşma kaydı bulunamadı."
        case .missingAntigravityTranscript(let title):
            return "'\(title)' için yerel Antigravity konuşma içeriği bulunamadı."
        case .cliNotInstalled(.claude):
            return "Claude Code oturum klasörü bulunamadı."
        case .cliNotInstalled(.codex):
            return "Codex CLI (`codex`) bulunamadı. Lütfen ChatGPT Codex CLI'yı kurun veya Markdown Handoff seçeneğini kullanın."
        case .cliNotInstalled(.antigravity):
            return "Antigravity CLI (`agy`) bulunamadı. Canlı aktarım için `agy` kurulu olmalı; isterseniz anında Markdown Handoff kullanabilirsiniz."
        case .processLaunchFailed(let detail):
            return "Araç başlatılamadı: \(detail)"
        case .claudeImportFailed(let detail):
            return "Claude Code aktarımı başarısız oldu: \(detail)"
        case .codexImportFailed(let detail):
            return "Codex aktarımı başarısız oldu: \(detail)"
        case .antigravitySeedFailed(let detail):
            return "Antigravity oturumu oluşturulamadı: \(detail)"
        case .timedOut(let target):
            return "\(target.displayName) yanıt vermedi (zaman aşımı)."
        }
    }
}
