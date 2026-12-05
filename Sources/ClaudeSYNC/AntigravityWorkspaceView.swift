import ClaudeSYNCCore
import SwiftUI

struct AntigravityWorkspaceView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.colorScheme) private var scheme

    private let hPad: CGFloat = 16
    private var l10n: L10n { viewModel.l10n }
    private var avail: ExternalAgentAvailability { viewModel.externalAgentAvailability }

    var body: some View {
        VStack(spacing: 12) {
            if let banner = viewModel.statusBanner {
                statusBannerView(banner)
                    .padding(.horizontal, hPad)
            }

            destinationOverviewRow
                .padding(.horizontal, hPad)

            searchAndFilterRow
                .padding(.horizontal, hPad)

            conversationListSection
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $viewModel.antigravitySheetConversation) { conversation in
            AntigravityTransferSheet(viewModel: viewModel, conversation: conversation)
        }
    }

    // MARK: - Destination Readiness Strip

    private var destinationOverviewRow: some View {
        HStack(spacing: 10) {
            destinationCard(
                icon: "rectangle.stack.fill",
                accent: BridgeTheme.primaryAccent,
                title: "Claude Code Desktop",
                status: viewModel.accounts.isEmpty
                    ? l10n.t("Hesap yok", "No account")
                    : l10n.t("\(viewModel.accounts.count) hesap hazır", "\(viewModel.accounts.count) accounts ready"),
                isReady: !viewModel.accounts.isEmpty,
                detail: l10n.t(
                    "Yerel .jsonl + Oturum Kartı · 0 token · claude --resume",
                    "Native .jsonl + Session Card · 0 tokens · claude --resume"
                )
            )

            destinationCard(
                icon: "terminal.fill",
                accent: Color(nsColor: .systemTeal),
                title: "ChatGPT Codex",
                status: avail.canNativeImportCodex
                    ? l10n.t("Yerel Aktarım Hazır", "Native Import Ready")
                    : l10n.t("Markdown Handoff", "Markdown Handoff"),
                isReady: avail.canNativeImportCodex,
                detail: avail.canNativeImportCodex
                    ? l10n.t(
                        "Resmi codex app-server · 0 token · codex resume",
                        "Official codex app-server · 0 tokens · codex resume"
                    )
                    : l10n.t(
                        "codex CLI bulunamadı · .md + Pano aktarımı hazır",
                        "codex CLI not found · .md + Clipboard handoff ready"
                    )
            )
        }
    }

    private func destinationCard(
        icon: String,
        accent: Color,
        title: String,
        status: String,
        isReady: Bool,
        detail: String
    ) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 3.5) {
                        Circle()
                            .fill(isReady ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
                            .frame(width: 5.5, height: 5.5)
                        Text(status)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isReady ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
                            .lineLimit(1)
                    }
                }

                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: BridgeTheme.cardRadius)
    }

    // MARK: - Search & Filter

    private var searchAndFilterRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(
                    l10n.t("Antigravity sohbet veya proje ara...", "Search Antigravity conversations or projects..."),
                    text: $viewModel.antigravitySearchText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                if !viewModel.antigravitySearchText.isEmpty {
                    Button {
                        viewModel.antigravitySearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 29, maxHeight: 29)
            .liquidGlassCapsule(tint: nil, interactive: false)

            LiquidGlassSegmentedControl(
                items: AntigravityFilter.allCases,
                selection: $viewModel.antigravityFilter,
                title: { $0.shortTitle(l10n) },
                compact: true
            )
            .frame(width: 248)
        }
    }

    // MARK: - Conversation List

    private var conversationListSection: some View {
        let items = viewModel.filteredAntigravityConversations
        return Group {
            if viewModel.antigravityConversations.isEmpty {
                VStack(spacing: 9) {
                    Spacer()
                    Image(systemName: "sparkles")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text(l10n.t("Yerel Antigravity sohbeti bulunamadı", "No local Antigravity conversations found"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(
                        l10n.t(
                            "~/.gemini/antigravity/conversation_summaries.db veya brain/ altında konuşma kaydı algılanmadı.",
                            "No conversation records detected under ~/.gemini/antigravity/conversation_summaries.db or brain/."
                        )
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 44)
                    Button(l10n.t("Tekrar Tara", "Scan Again")) {
                        viewModel.refresh(userInitiated: true)
                    }
                    .nativeGlassButton(prominent: true)
                    .controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "tray")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text(l10n.t("Bu filtrede Antigravity sohbeti bulunamadı", "No Antigravity conversations match this filter"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(items) { conv in
                            AntigravityConversationRow(
                                conversation: conv,
                                records: viewModel.antigravityRecords(for: conv),
                                canExportClaude: !viewModel.accounts.isEmpty,
                                isBusy: viewModel.isBusy || viewModel.isExportingAntigravity,
                                l10n: l10n,
                                onOpenTransfer: { target in
                                    viewModel.openAntigravitySheet(for: conv, preferredTarget: target)
                                },
                                onQuickClaudeExport: {
                                    if let targetAcc = viewModel.activeAccount ?? viewModel.accounts.first {
                                        viewModel.exportAntigravityToClaude(conv, targetAccount: targetAcc)
                                    }
                                },
                                onQuickCodexExport: {
                                    viewModel.exportAntigravityToCodex(conv)
                                },
                                onQuickMarkdownHandoff: {
                                    viewModel.exportAntigravityMarkdownHandoff(conv, target: .claude)
                                },
                                onCopyAgyCommand: {
                                    viewModel.copyTextToClipboard(
                                        conv.agyResumeCommand,
                                        bannerTitle: l10n.t("Antigravity CLI komutu kopyalandı", "Copied Antigravity CLI command")
                                    )
                                },
                                onRevealFolder: {
                                    viewModel.revealAntigravityFolder(conv)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.bottom, 14)
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .layoutPriority(1)
    }

    // MARK: - Status Banner

    private func statusBannerView(_ banner: StatusBanner) -> some View {
        let accent: Color = {
            switch banner.kind {
            case .success: return Color(nsColor: .systemGreen)
            case .info: return Color(nsColor: .systemBlue)
            case .warning: return Color(nsColor: .systemOrange)
            case .error: return Color(nsColor: .systemRed)
            }
        }()

        let iconName: String = {
            switch banner.kind {
            case .success: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }()

        return HStack(alignment: .center, spacing: 9) {
            Image(systemName: iconName)
                .foregroundStyle(accent)
                .font(.system(size: 13))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(banner.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if let detail = banner.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            if let action = banner.quickAction {
                Button {
                    viewModel.executeBannerQuickAction(action)
                } label: {
                    Text(bannerActionLabel(action))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent))
                        .foregroundStyle(.white)
                }
                .buttonStyle(TactileScaleButtonStyle())
                .disabled(viewModel.isBusy)
            }

            Button {
                viewModel.statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .liquidGlassCard(
            cornerRadius: 11,
            tint: accent,
            strokeAccent: accent.opacity(0.32)
        )
    }

    private func bannerActionLabel(_ action: StatusBanner.QuickAction) -> String {
        switch action {
        case .reloadDefaultClaude: return l10n.t("Claude'u Yenile", "Reload Claude")
        case .launchOrReloadTargetProfile(_, let label): return label
        case .setupDualProfile: return l10n.t("2. Profili Aç", "Open Profile 2")
        case .openBackups: return l10n.t("Yedekler", "Backups")
        }
    }
}

// MARK: - 120Hz Antigravity Conversation Row

private struct AntigravityConversationRow: View {
    @Environment(\.colorScheme) private var scheme

    let conversation: AntigravityConversation
    let records: [ExternalAgentTarget: CrossAgentTransferRecord]
    let canExportClaude: Bool
    let isBusy: Bool
    let l10n: L10n
    let onOpenTransfer: (ExternalAgentTarget) -> Void
    let onQuickClaudeExport: () -> Void
    let onQuickCodexExport: () -> Void
    let onQuickMarkdownHandoff: () -> Void
    let onCopyAgyCommand: () -> Void
    let onRevealFolder: () -> Void

    @State private var isHovered = false

    var body: some View {
        let isDark = (scheme == .dark)
        let rowBg: Color = isHovered
            ? (isDark ? Color.white.opacity(0.095) : Color.white.opacity(0.84))
            : (isDark ? Color.white.opacity(0.05) : Color.white.opacity(0.60))
        let rowBorder: Color = isDark
            ? Color.white.opacity(isHovered ? 0.16 : 0.09)
            : Color.black.opacity(isHovered ? 0.12 : 0.07)

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .systemOrange).opacity(isDark ? 0.16 : 0.12))
                    .frame(width: 28, height: 28)
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemOrange))
            }

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 6) {
                    Text(conversation.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .help(conversation.title)

                    if let claudeRec = records[.claude] {
                        Button {
                            onOpenTransfer(.claude)
                        } label: {
                            Text("Claude ✓")
                                .font(.system(size: 8.5, weight: .bold))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(BridgeTheme.primaryAccent.opacity(0.16)))
                                .foregroundStyle(BridgeTheme.primaryAccent)
                        }
                        .buttonStyle(.plain)
                        .help(claudeRec.externalThreadId.map { "Claude Code #\($0)" } ?? "Claude Code")
                    }

                    if let codexRec = records[.codex] {
                        Button {
                            onOpenTransfer(.codex)
                        } label: {
                            Text("Codex ✓")
                                .font(.system(size: 8.5, weight: .bold))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color(nsColor: .systemTeal).opacity(0.16)))
                                .foregroundStyle(Color(nsColor: .systemTeal))
                        }
                        .buttonStyle(.plain)
                        .help(codexRec.externalThreadId.map { "ChatGPT Codex #\($0)" } ?? "ChatGPT Codex")
                    }
                }

                HStack(spacing: 5) {
                    if !conversation.displayProjectName.isEmpty {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.tertiary)
                        Text(conversation.displayProjectName)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(.quaternary)
                    }

                    if conversation.stepCount > 0 {
                        Text(l10n.t("\(conversation.stepCount) adım", "\(conversation.stepCount) steps"))
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text(l10n.t("Yerel kayıt", "Local log"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    if let size = conversation.formattedTranscriptSize {
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text(size)
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    if conversation.lastModifiedAt > .distantPast {
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text(l10n.relativeDate(conversation.lastModifiedAt))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    onOpenTransfer(.claude)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .bold))
                        Text("Claude")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(BridgeTheme.primaryAccent))
                }
                .buttonStyle(TactileScaleButtonStyle())
                .disabled(isBusy || !canExportClaude)
                .help(l10n.t("Bu Antigravity sohbetini Claude Code Desktop'a aktar", "Export this Antigravity conversation to Claude Code Desktop"))

                Button {
                    onOpenTransfer(.codex)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Codex")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(isDark ? .white : .primary)
                    .background(
                        Capsule().fill(Color(nsColor: .systemTeal).opacity(isDark ? 0.22 : 0.14))
                    )
                    .overlay(
                        Capsule().strokeBorder(Color(nsColor: .systemTeal).opacity(0.42), lineWidth: 0.7)
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
                .disabled(isBusy)
                .help(l10n.t("Bu Antigravity sohbetini ChatGPT Codex'e aktar", "Export this Antigravity conversation to ChatGPT Codex"))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(rowBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(rowBorder, lineWidth: 0.75)
        )
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            if canExportClaude {
                Button {
                    onQuickClaudeExport()
                } label: {
                    Label(
                        l10n.t("Aktif Claude Hesabına Hızlı Aktar (0 Token)", "Quick Import to Active Claude Account (0 Tokens)"),
                        systemImage: "rectangle.stack.fill"
                    )
                }
            }
            Button {
                onQuickCodexExport()
            } label: {
                Label(
                    l10n.t("ChatGPT Codex'e Hızlı Aktar (0 Token)", "Quick Import to ChatGPT Codex (0 Tokens)"),
                    systemImage: "terminal.fill"
                )
            }
            Button {
                onQuickMarkdownHandoff()
            } label: {
                Label(
                    l10n.t("Markdown Handoff Oluştur & Kopyala", "Create & Copy Markdown Handoff"),
                    systemImage: "doc.text"
                )
            }
            Divider()
            Button {
                onCopyAgyCommand()
            } label: {
                Label(
                    l10n.t("Antigravity CLI Komutunu Kopyala (agy)", "Copy Antigravity CLI Command (agy)"),
                    systemImage: "doc.on.doc"
                )
            }
            if !conversation.cwd.isEmpty {
                Button {
                    onRevealFolder()
                } label: {
                    Label(
                        l10n.t("Proje Klasörünü Finder'da Göster", "Reveal Project Folder in Finder"),
                        systemImage: "folder"
                    )
                }
            }
        }
    }
}
