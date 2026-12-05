import ClaudeSYNCCore
import SwiftUI

struct AntigravityTransferSheet: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var viewModel: AppViewModel
    let conversation: AntigravityConversation

    @State private var selectedTarget: ExternalAgentTarget = .claude
    @State private var customTitle: String = ""
    @State private var selectedClaudeAccountId: String = ""
    @State private var alsoSaveMarkdown: Bool = false

    private var l10n: L10n { viewModel.l10n }
    private var avail: ExternalAgentAvailability { viewModel.externalAgentAvailability }
    private var existingRecords: [ExternalAgentTarget: CrossAgentTransferRecord] {
        viewModel.antigravityRecords(for: conversation)
    }

    private var selectedClaudeAccount: AccountSlot? {
        viewModel.accounts.first(where: { $0.id == selectedClaudeAccountId })
            ?? viewModel.activeAccount
            ?? viewModel.accounts.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            Divider().opacity(0.45)

            targetSelectorRow

            configurationCard

            if let err = viewModel.lastAntigravityError {
                errorBanner(err)
            }

            if let res = viewModel.lastAntigravityResult {
                resultCard(res)
            }

            footerActions
        }
        .padding(18)
        .frame(width: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            selectedTarget = (viewModel.antigravityPreferredTarget == .codex) ? .codex : .claude
            customTitle = conversation.title
            selectedClaudeAccountId = (viewModel.activeAccount ?? viewModel.accounts.first)?.id ?? ""
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .systemOrange).opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemOrange))
            }

            VStack(alignment: .leading, spacing: 2.5) {
                Text(l10n.t("Antigravity Oturumunu Aktar", "Export Antigravity Conversation"))
                    .font(.system(size: 14, weight: .bold))
                HStack(spacing: 6) {
                    Text(conversation.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if conversation.stepCount > 0 {
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text(l10n.t("\(conversation.stepCount) adım", "\(conversation.stepCount) steps"))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    if let sz = conversation.formattedTranscriptSize {
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text(sz)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                viewModel.closeAntigravitySheet()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
        }
    }

    // MARK: - Target Cards

    private var targetSelectorRow: some View {
        HStack(spacing: 10) {
            targetCard(
                target: .claude,
                icon: "rectangle.stack.fill",
                accent: BridgeTheme.primaryAccent,
                subtitle: !viewModel.accounts.isEmpty
                    ? l10n.t("Yerel .jsonl + Kart · 0 token", "Native .jsonl + Card · 0 tokens")
                    : l10n.t("Claude hesabı algılanmadı", "No Claude account found"),
                isReady: !viewModel.accounts.isEmpty
            )

            targetCard(
                target: .codex,
                icon: "terminal.fill",
                accent: Color(nsColor: .systemTeal),
                subtitle: avail.canNativeImportCodex
                    ? l10n.t("Yerel native aktarım · 0 token", "Native local import · 0 tokens")
                    : l10n.t("Markdown handoff (.md)", "Markdown handoff (.md)"),
                isReady: avail.canNativeImportCodex
            )
        }
    }

    private func targetCard(
        target: ExternalAgentTarget,
        icon: String,
        accent: Color,
        subtitle: String,
        isReady: Bool
    ) -> some View {
        let isSelected = (selectedTarget == target)
        let existing = existingRecords[target]
        let isDark = (scheme == .dark)

        return Button {
            selectedTarget = target
            viewModel.lastAntigravityError = nil
            viewModel.lastAntigravityResult = nil
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill((isSelected ? accent : Color.primary).opacity(isSelected ? 0.16 : 0.07))
                        )

                    Text(target.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 2)

                    if existing != nil {
                        Text(l10n.t("Aktarıldı ✓", "Exported ✓"))
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color(nsColor: .systemGreen).opacity(0.16)))
                            .foregroundStyle(Color(nsColor: .systemGreen))
                    } else if isReady {
                        Circle()
                            .fill(Color(nsColor: .systemGreen))
                            .frame(width: 6.5, height: 6.5)
                    }
                }

                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        isSelected
                            ? accent.opacity(isDark ? 0.13 : 0.08)
                            : (isDark ? Color.white.opacity(0.045) : Color.black.opacity(0.03))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected ? accent.opacity(0.75) : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 1.4 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Target Configuration

    private var configurationCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.t("OTURUM BAŞLIĞI", "SESSION TITLE"))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.6)
                TextField(l10n.t("Oturum başlığı", "Session title"), text: $customTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            if selectedTarget == .claude {
                claudeOptionsSection
            } else {
                codexOptionsSection
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
    }

    private var claudeOptionsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !viewModel.accounts.isEmpty {
                HStack(spacing: 8) {
                    Text(l10n.t("Hedef Claude Hesabı:", "Target Claude Account:"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 124, alignment: .leading)

                    Picker("", selection: $selectedClaudeAccountId) {
                        ForEach(viewModel.accounts) { acc in
                            let suffix = acc.isActiveAccount ? l10n.t(" (Aktif)", " (Active)") : ""
                            Text("\(acc.displayName)\(suffix)").tag(acc.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: !viewModel.accounts.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(!viewModel.accounts.isEmpty ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        !viewModel.accounts.isEmpty
                            ? l10n.t("Doğrudan Claude Code Yerel Dönüşümü", "Native Claude Code Local Conversion")
                            : l10n.t("Claude Desktop hesabı bulunamadı", "No Claude Desktop account found")
                    )
                    .font(.system(size: 11.5, weight: .semibold))

                    Text(
                        !viewModel.accounts.isEmpty
                            ? l10n.t(
                                "Antigravity konuşma geçmişini ve dokunulan dosyaları sıfır token harcayarak yerel Claude .jsonl transkriptine ve seçili hesabın masaüstü oturum kartına dönüştürür. Claude Desktop kenar çubuğunun en üstünde ve claude --resume ile açılır.",
                                "Converts your Antigravity conversation and touched file context with zero tokens into a native Claude .jsonl transcript and Desktop session card pinned to the top of your selected account, plus claude --resume."
                            )
                            : l10n.t(
                                "Yine de tam konuşma geçmişini temiz Markdown handoff dosyası olarak dışa aktarıp panoya kopyalayabilirsiniz.",
                                "You can still export a clean Markdown handoff document and copy a ready-to-paste prompt."
                            )
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !viewModel.accounts.isEmpty {
                Toggle(
                    l10n.t("Ayrıca taşınabilir Markdown (.md) kopyasını da kaydet", "Also save a portable Markdown (.md) backup"),
                    isOn: $alsoSaveMarkdown
                )
                .font(.system(size: 11))
                .toggleStyle(.checkbox)
            }

            if let prev = existingRecords[.claude], let cid = prev.externalThreadId {
                existingTransferBar(
                    label: l10n.t(
                        "Son Claude aktarımı: #\(String(cid.prefix(8)))",
                        "Last Claude import: #\(String(cid.prefix(8)))"
                    ),
                    record: prev
                )
            }
        }
    }

    private var codexOptionsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: avail.canNativeImportCodex ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(avail.canNativeImportCodex ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        avail.canNativeImportCodex
                            ? l10n.t("Resmi codex app-server Yerel Aktarımı", "Official codex app-server Native Import")
                            : l10n.t("codex CLI algılanmadı", "codex CLI not detected")
                    )
                    .font(.system(size: 11.5, weight: .semibold))

                    Text(
                        avail.canNativeImportCodex
                            ? l10n.t(
                                "Antigravity konuşma geçmişini sıfır token harcayarak resmi codex app-server üzerinden doğrudan ~/.codex veritabanına aktarır; ChatGPT Codex masaüstünde ve codex resume ile anında devam edebilirsiniz.",
                                "Migrates your Antigravity conversation history with zero tokens via official codex app-server directly into ~/.codex; immediately ready in ChatGPT Codex desktop and codex resume."
                            )
                            : l10n.t(
                                "Yine de tam konuşma geçmişini temiz Markdown handoff dosyası olarak dışa aktarıp panoya kopyalayabilirsiniz.",
                                "You can still export a clean Markdown handoff document and copy a ready-to-paste prompt."
                            )
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if avail.canNativeImportCodex {
                Toggle(
                    l10n.t("Ayrıca taşınabilir Markdown (.md) kopyasını da kaydet", "Also save a portable Markdown (.md) backup"),
                    isOn: $alsoSaveMarkdown
                )
                .font(.system(size: 11))
                .toggleStyle(.checkbox)
            }

            if let prev = existingRecords[.codex], let tid = prev.externalThreadId {
                existingTransferBar(
                    label: l10n.t(
                        "Mevcut Codex Thread: #\(String(tid.prefix(8)))",
                        "Existing Codex Thread: #\(String(tid.prefix(8)))"
                    ),
                    record: prev
                )
            }
        }
    }

    private func existingTransferBar(label: String, record: CrossAgentTransferRecord) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if let cmd = record.resumeCommand {
                Button(l10n.t("Terminal'de Aç", "Open CLI")) {
                    viewModel.openResumeInTerminal(cmd)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(BridgeTheme.primaryAccent)
            }
            if let hPath = record.handoffFilePath {
                Button(".md") {
                    viewModel.revealHandoffFile(URL(fileURLWithPath: hPath))
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: - Error & Success Cards

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(Color(nsColor: .systemRed))
                .font(.system(size: 13))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemRed).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemRed).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func resultCard(_ res: CrossAgentTransferResult) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(nsColor: .systemGreen))
                VStack(alignment: .leading, spacing: 1) {
                    Text(
                        res.alreadyUpToDate
                            ? l10n.t("\(res.target.displayName) içinde zaten güncel", "Already up to date in \(res.target.displayName)")
                            : l10n.t("\(res.target.displayName) aktarımı tamamlandı", "Exported to \(res.target.displayName)")
                    )
                    .font(.system(size: 12, weight: .semibold))
                    if let extId = res.externalId {
                        Text("ID: \(extId)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
            }

            if let note = res.notes.first {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 7) {
                if res.target == .claude {
                    Button {
                        viewModel.reloadClaudeForAccount(id: res.targetAccountId)
                    } label: {
                        Label(l10n.t("Claude Desktop'ı Yenile", "Reload Claude Desktop"), systemImage: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(BridgeTheme.primaryAccent))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }

                if res.target == .codex && avail.codexAppInstalled {
                    Button {
                        viewModel.openExternalApp(for: .codex)
                    } label: {
                        Label(l10n.t("ChatGPT Codex'i Aç", "Open ChatGPT Codex"), systemImage: "macwindow")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color(nsColor: .systemTeal)))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }

                if let cmd = res.resumeCommand {
                    Button {
                        viewModel.openResumeInTerminal(cmd)
                    } label: {
                        Label(l10n.t("Terminal'de Devam Et", "Resume in Terminal"), systemImage: "terminal")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.10)))
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        viewModel.copyTextToClipboard(
                            cmd,
                            bannerTitle: l10n.t("Devam komutu kopyalandı", "Copied resume command")
                        )
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .frame(width: 26, height: 24)
                            .background(Capsule().fill(Color.primary.opacity(0.09)))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .help(cmd)
                }

                if let hURL = res.handoffFileURL {
                    Button {
                        viewModel.revealHandoffFile(hURL)
                    } label: {
                        Label(".md", systemImage: "doc.text")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.09)))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .help(hURL.path)
                }

                Spacer()
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .systemGreen).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color(nsColor: .systemGreen).opacity(0.32), lineWidth: 0.75)
        )
    }

    // MARK: - Footer

    private var footerActions: some View {
        HStack(spacing: 8) {
            if viewModel.isExportingAntigravity {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text(
                        selectedTarget == .claude
                            ? l10n.t("Claude Code oturumu oluşturuluyor...", "Converting to Claude Code session...")
                            : l10n.t("Codex veritabanına aktarılıyor...", "Importing into Codex...")
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(l10n.t("Kapat", "Close")) {
                viewModel.closeAntigravitySheet()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(0.07)))

            Button {
                runExport()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: selectedTarget == .claude ? "rectangle.stack.fill" : "terminal.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(primaryButtonTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(
                    Capsule().fill(
                        selectedTarget == .claude ? BridgeTheme.primaryAccent : Color(nsColor: .systemTeal)
                    )
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(TactileScaleButtonStyle())
            .disabled(viewModel.isExportingAntigravity)
        }
    }

    private var primaryButtonTitle: String {
        if selectedTarget == .claude {
            if !viewModel.accounts.isEmpty {
                return l10n.t("Claude Code'a Aktar", "Import to Claude Code")
            }
            return l10n.t("Markdown Handoff Oluştur", "Export Markdown Handoff")
        } else {
            if avail.canNativeImportCodex {
                return l10n.t("ChatGPT Codex'e Aktar", "Import to ChatGPT Codex")
            }
            return l10n.t("Markdown Handoff Oluştur", "Export Markdown Handoff")
        }
    }

    private func runExport() {
        let titleArg = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleOrNil = titleArg.isEmpty ? nil : titleArg
        if selectedTarget == .claude {
            if let acc = selectedClaudeAccount {
                viewModel.exportAntigravityToClaude(
                    conversation,
                    targetAccount: acc,
                    customTitle: titleOrNil,
                    alsoWriteMarkdown: alsoSaveMarkdown
                )
            } else {
                viewModel.exportAntigravityMarkdownHandoff(
                    conversation,
                    target: .claude,
                    customTitle: titleOrNil
                )
            }
        } else {
            if avail.canNativeImportCodex {
                viewModel.exportAntigravityToCodex(
                    conversation,
                    customTitle: titleOrNil,
                    alsoWriteMarkdown: alsoSaveMarkdown
                )
            } else {
                viewModel.exportAntigravityMarkdownHandoff(
                    conversation,
                    target: .codex,
                    customTitle: titleOrNil
                )
            }
        }
    }
}
