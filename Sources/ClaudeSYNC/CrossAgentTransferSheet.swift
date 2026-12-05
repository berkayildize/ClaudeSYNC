import ClaudeSYNCCore
import SwiftUI

struct CrossAgentTransferSheet: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var viewModel: AppViewModel
    let session: ClaudeSessionCard

    @State private var selectedTarget: ExternalAgentTarget = .codex
    @State private var customTitle: String = ""
    @State private var codexAlsoSaveMarkdown: Bool = false
    @State private var agyLiveMode: Bool = true
    @State private var selectedProjectId: String = ""
    @State private var selectedModelId: String = ""

    private var l10n: L10n { viewModel.l10n }
    private var avail: ExternalAgentAvailability { viewModel.externalAgentAvailability }
    private var existingRecords: [ExternalAgentTarget: CrossAgentTransferRecord] {
        viewModel.crossAgentRecords(for: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            Divider().opacity(0.45)

            targetSelectorRow

            configurationCard

            if let err = viewModel.lastCrossAgentError {
                errorBanner(err)
            }

            if let res = viewModel.lastCrossAgentResult {
                resultCard(res)
            }

            footerActions
        }
        .padding(18)
        .frame(width: 520)
        .background(
            scheme == .dark
                ? Color(nsColor: .windowBackgroundColor)
                : Color(nsColor: .windowBackgroundColor)
        )
        .onAppear {
            selectedTarget = viewModel.crossAgentPreferredTarget
            customTitle = session.title
            agyLiveMode = avail.canSeedAntigravityLive
            if let matched = avail.matchingAntigravityProject(for: session.cwd) {
                selectedProjectId = matched.id
            } else {
                selectedProjectId = ""
            }
            if let defModel = avail.preferredAntigravityModel {
                selectedModelId = defModel.id
            } else {
                selectedModelId = ""
            }
        }
        .onChange(of: avail) { _, newAvail in
            if selectedProjectId.isEmpty, let matched = newAvail.matchingAntigravityProject(for: session.cwd) {
                selectedProjectId = matched.id
            }
            if selectedModelId.isEmpty, let defModel = newAvail.preferredAntigravityModel {
                selectedModelId = defModel.id
            }
            if !newAvail.canSeedAntigravityLive {
                agyLiveMode = false
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(BridgeTheme.primaryAccent.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: "arrow.up.forward.app.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BridgeTheme.primaryAccent)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                Text(l10n.t("Başka Araca Oturum Aktar", "Export Session to Another Agent"))
                    .font(.system(size: 14, weight: .bold))
                HStack(spacing: 6) {
                    Text(session.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(.quaternary)
                    Text(l10n.t("\(session.completedTurns) tur", "\(session.completedTurns) turns"))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                    if let sz = session.formattedTranscriptSize {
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
                viewModel.closeCrossAgentSheet()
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
                target: .codex,
                icon: "terminal.fill",
                accent: Color(nsColor: .systemTeal),
                subtitle: avail.canNativeImportCodex
                    ? l10n.t("Yerel native aktarım · 0 token", "Native local import · 0 tokens")
                    : l10n.t("Markdown handoff (.md)", "Markdown handoff (.md)"),
                isReady: avail.canNativeImportCodex
            )

            targetCard(
                target: .antigravity,
                icon: "sparkles",
                accent: Color(nsColor: .systemOrange),
                subtitle: avail.canSeedAntigravityLive
                    ? l10n.t("Canlı sohbet (agy) + .md", "Live conversation (agy) + .md")
                    : l10n.t("Markdown handoff (.md)", "Markdown handoff (.md)"),
                isReady: avail.canSeedAntigravityLive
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
            viewModel.lastCrossAgentError = nil
            viewModel.lastCrossAgentResult = nil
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

            if selectedTarget == .codex {
                codexOptionsSection
            } else {
                antigravityOptionsSection
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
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
                                "Tüm Claude konuşma geçmişini ve araç çağrılarını sıfır token harcayarak doğrudan ~/.codex veritabanına dönüştürür; ChatGPT Codex masaüstünde ve codex resume ile anında açılır.",
                                "Converts your full Claude transcript and tool history directly into ~/.codex with zero tokens used; immediately ready in ChatGPT Codex desktop and codex resume."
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
                    isOn: $codexAlsoSaveMarkdown
                )
                .font(.system(size: 11))
                .toggleStyle(.checkbox)
            }

            if let prev = existingRecords[.codex], let tid = prev.externalThreadId {
                existingTransferBar(
                    label: l10n.t("Mevcut Codex Thread: #\(String(tid.prefix(8)))", "Existing Codex Thread: #\(String(tid.prefix(8)))"),
                    record: prev
                )
            }
        }
    }

    private var antigravityOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if avail.canSeedAntigravityLive {
                VStack(alignment: .leading, spacing: 5) {
                    Text(l10n.t("AKTARIM YÖNTEMİ", "TRANSFER MODE"))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .tracking(0.6)

                    Picker("", selection: $agyLiveMode) {
                        Text(l10n.t("Canlı Oturum Oluştur (agy)", "Create Live Session (agy)")).tag(true)
                        Text(l10n.t("Anında Handoff (.md + Pano · 0 Token)", "Instant Handoff (.md + Copy · 0 Tokens)")).tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }
            }

            if agyLiveMode && avail.canSeedAntigravityLive {
                VStack(spacing: 7) {
                    if !avail.antigravityProjects.isEmpty {
                        HStack(spacing: 8) {
                            Text(l10n.t("Antigravity Projesi:", "Antigravity Project:"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 112, alignment: .leading)

                            Picker("", selection: $selectedProjectId) {
                                Text(l10n.t("Otomatik (Çalışma Klasörü)", "Automatic (Working Folder)")).tag("")
                                ForEach(avail.antigravityProjects) { proj in
                                    Text(proj.isDefaultCLI ? "\(proj.name) (CLI)" : proj.name).tag(proj.id)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }

                    if !avail.antigravityModels.isEmpty {
                        HStack(spacing: 8) {
                            Text(l10n.t("Antigravity Modeli:", "Antigravity Model:"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 112, alignment: .leading)

                            Picker("", selection: $selectedModelId) {
                                ForEach(avail.antigravityModels) { model in
                                    Text(model.displayName).tag(model.id)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }
                }

                Text(
                    l10n.t(
                        "Resmi agy CLI ile yeni bir Antigravity sohbeti açar, Claude bağlamını ve tam .md kaydını devreder. Dosyalara dokunmadan yalnızca onay verir; sohbet Antigravity.app kenar çubuğunda belirir.",
                        "Uses the official agy CLI to create a real Antigravity conversation seeded with your Claude context + full .md archive. Read-only acknowledgement — appears right in Antigravity.app."
                    )
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(
                    l10n.t(
                        "Sıfır token harcar: oturum geçmişini temiz bir .md dosyasına kaydeder ve Antigravity / Antigravity IDE sohbet kutusuna doğrudan yapıştırabileceğiniz (⌘V) hazır bağlam metnini panoya kopyalar.",
                        "Zero tokens used: saves your cleaned session transcript to a local .md handoff file and copies a ready-to-paste context prompt for Antigravity or Antigravity IDE."
                    )
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let prev = existingRecords[.antigravity] {
                let tag = prev.externalThreadId.map { "#\(String($0.prefix(8)))" } ?? ".md"
                existingTransferBar(
                    label: l10n.t("Son Antigravity aktarımı: \(tag)", "Last Antigravity export: \(tag)"),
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

    // MARK: - Error & Success Result Cards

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

            if let preview = res.assistantPreview, !preview.isEmpty {
                Text(preview)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            } else if let note = res.notes.first {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 7) {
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

                if res.target == .antigravity && avail.antigravityAppInstalled {
                    Button {
                        viewModel.openExternalApp(for: .antigravity, preferIDE: false)
                    } label: {
                        Label(l10n.t("Antigravity'yi Aç", "Open Antigravity"), systemImage: "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color(nsColor: .systemOrange)))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }

                if res.target == .antigravity && avail.antigravityIDEInstalled {
                    Button {
                        viewModel.openExternalApp(for: .antigravity, preferIDE: true)
                    } label: {
                        Text("IDE")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.10)))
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

    // MARK: - Footer Buttons

    private var footerActions: some View {
        HStack(spacing: 8) {
            if viewModel.isExportingCrossAgent {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text(
                        selectedTarget == .codex
                            ? l10n.t("Codex veritabanına aktarılıyor...", "Importing into Codex...")
                            : (agyLiveMode
                                ? l10n.t("Antigravity'de canlı sohbet oluşturuluyor...", "Creating live Antigravity conversation...")
                                : l10n.t("Handoff oluşturuluyor...", "Generating handoff..."))
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(l10n.t("Kapat", "Close")) {
                viewModel.closeCrossAgentSheet()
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
                    Image(systemName: selectedTarget == .codex ? "terminal.fill" : "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text(primaryButtonTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(BridgeTheme.primaryAccent))
                .foregroundStyle(.white)
            }
            .buttonStyle(TactileScaleButtonStyle())
            .disabled(viewModel.isExportingCrossAgent || (selectedTarget == .codex && avail.canNativeImportCodex && session.transcriptPath == nil))
        }
    }

    private var primaryButtonTitle: String {
        if selectedTarget == .codex {
            if avail.canNativeImportCodex {
                return l10n.t("ChatGPT Codex'e Aktar", "Import to ChatGPT Codex")
            }
            return l10n.t("Markdown Handoff Oluştur", "Export Markdown Handoff")
        } else {
            if agyLiveMode && avail.canSeedAntigravityLive {
                return l10n.t("Antigravity'ye Aktar", "Transfer to Antigravity")
            }
            return l10n.t("Handoff Oluştur & Kopyala", "Create & Copy Handoff")
        }
    }

    private func runExport() {
        let titleArg = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedTarget == .codex {
            if avail.canNativeImportCodex {
                viewModel.exportSessionToCodex(
                    session,
                    customTitle: titleArg.isEmpty ? nil : titleArg,
                    alsoWriteMarkdown: codexAlsoSaveMarkdown
                )
            } else {
                viewModel.exportSessionMarkdownHandoff(
                    session,
                    target: .codex,
                    customTitle: titleArg.isEmpty ? nil : titleArg
                )
            }
        } else {
            let chosenProject = avail.antigravityProjects.first { $0.id == selectedProjectId }
            let chosenModel = selectedModelId.trimmingCharacters(in: .whitespacesAndNewlines)
            viewModel.exportSessionToAntigravity(
                session,
                project: chosenProject,
                createLiveConversation: agyLiveMode && avail.canSeedAntigravityLive,
                customTitle: titleArg.isEmpty ? nil : titleArg,
                modelId: chosenModel.isEmpty ? nil : chosenModel
            )
        }
    }
}
