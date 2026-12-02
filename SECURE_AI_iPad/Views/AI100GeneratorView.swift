import SwiftUI
import UniformTypeIdentifiers

enum AIGeneratorMode: String, CaseIterable, Identifiable {
    case newEstimate = "New Estimate"
    case modifyCurrent = "Modify Last"

    var id: String { rawValue }
}

struct AI100GeneratorView: View {
    @EnvironmentObject var automation: AutomationController
    @EnvironmentObject var license: LicenseService
    @EnvironmentObject var theme: ThemeManager
    @StateObject private var speech = SpeechRecognizerService()

    @Binding var geminiApiKey: String
    @Binding var incomingAttachment: AIAttachment?
    let onEstimateReady: () -> Void

    @State private var promptText: String = ""
    @State private var selectedLangId: String = "en-IN"
    @State private var attachments: [AIAttachment] = []
    @State private var showFilePicker = false
    @State private var isGenerating = false
    @State private var errorMessage: String? = nil
    @State private var mode: AIGeneratorMode = .newEstimate
    @State private var historyNotes: [String] = []

    private var pal: AppThemePalette { theme.palette }

    private var effectiveGeminiKey: String {
        let local = geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return local.isEmpty ? license.cloudGeminiKey : local
    }

    private var canModifyCurrent: Bool {
        automation.activeEstimate != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("100% AI Estimate Generator")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(pal.fg)
                    Spacer()
                    if !effectiveGeminiKey.isEmpty || !license.cloudAnthropicKey.isEmpty {
                        Text(license.cloudAIProvider == "claude" && !license.cloudAnthropicKey.isEmpty ? "Claude Synced" : "Gemini Synced")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(SecureTheme.green.opacity(0.2))
                            .foregroundColor(SecureTheme.green)
                            .cornerRadius(6)
                    }
                }

                // Active Estimate Banner + New vs Modify Switcher
                if let current = automation.activeEstimate {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text.fill")
                                .font(.system(size: 11))
                                .foregroundColor(pal.accent)
                            Text(current.title.isEmpty ? current.sourceName : current.title)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(pal.fg)
                                .lineLimit(1)
                            Spacer()
                            Text("₹\(Int(current.estimatedGrandTotal.rounded()))")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(SecureTheme.green)
                        }
                        Text("\(current.headings.count) Headings • \(current.totalItemCount) Items • \(current.totalMeasurementCount) Meas Rows")
                            .font(.system(size: 10))
                            .foregroundColor(pal.muted)

                        Picker("Mode", selection: $mode) {
                            ForEach(AIGeneratorMode.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(9)
                    .background(pal.card.opacity(0.88))
                    .cornerRadius(9)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(pal.accent.opacity(0.45), lineWidth: 1))
                } else {
                    Text("Speak in English or any Indian language, or attach sample PDFs/site photos. Output is strictly English with official Bihar MGNREGA 54 SOR codes (Lump Sums skipped in 100% AI).")
                        .font(.system(size: 11))
                        .foregroundColor(pal.muted)
                }

                HStack(spacing: 8) {
                    Picker("Voice Lang", selection: $selectedLangId) {
                        ForEach(VoiceLanguageOption.supported) { opt in
                            Text(opt.label).tag(opt.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(pal.card.opacity(0.85))
                    .cornerRadius(8)

                    Spacer()

                    Button {
                        speech.toggleRecording(localeIdentifier: selectedLangId) { liveText in
                            promptText = liveText
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                            Text(speech.isRecording ? "Stop Mic" : "Mic (Speak)")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(speech.isRecording ? SecureTheme.red : pal.accent)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                }

                if let speechErr = speech.errorMessage {
                    Text(speechErr)
                        .font(.system(size: 11))
                        .foregroundColor(SecureTheme.amber)
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $promptText)
                        .frame(minHeight: 115)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(pal.card.opacity(0.85))
                        .foregroundColor(pal.fg)
                        .font(.system(size: 13))
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(pal.line, lineWidth: 1))

                    if promptText.isEmpty {
                        Text(mode == .modifyCurrent && canModifyCurrent
                             ? "Describe changes to your current estimate (e.g. 'Increase length to 450 ft, add plastering & curing, add 2nd reach wall')..."
                             : "Describe your work in detail (e.g. '400 ft Brick Drain with RCC cover slab, 10 in walls, 2 to 3.5 ft depth')...")
                            .font(.system(size: 12))
                            .foregroundColor(pal.muted.opacity(0.75))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if mode == .modifyCurrent && canModifyCurrent {
                            presetChip("+ More Detailed") {
                                promptText = "Expand this estimate into a comprehensive, sanction-ready multi-heading Bihar MGNREGA estimate with full preparatory, structural, shuttering, plastering, backfilling, and worksite facility items."
                            }
                            presetChip("+ Plaster & Finish") {
                                promptText = "Add 12mm cement plaster with neat cement floating (54.13.17.2) on all exposed wall surfaces, top coping, and earth backfilling (54.2.26)."
                            }
                            presetChip("+ Worksite Items") {
                                promptText = "Add Serving Drinking Water (54.1.13) and MGNREGA Mate (54.1.14A) under a Worksite Facilities heading."
                            }
                            presetChip("Scale Length") {
                                promptText = "Scale all primary running lengths proportionally to 500 ft while keeping all cross-sections (B, D) and headings intact."
                            }
                        } else {
                            presetChip("Brick Drain 400 ft") {
                                promptText = "Generate a detailed, multi-heading Bihar MGNREGA SECURE estimate for a 400 ft brick drain with RCC cover slab (10 inch walls both sides, 1 ft 3 in inner gap, depth 2 ft to 3.5 ft, 4.5 inch RCC cover plate) including site clearance, excavation, dressing, sand filling, BFS, PCC 1:2:4 base, brickwork, RCC cover slab, shuttering, TMT bars, cement plaster with punning, backfilling, and worksite facilities."
                            }
                            presetChip("PCC Road 300 ft") {
                                promptText = "Generate a detailed, multi-heading Bihar MGNREGA SECURE estimate for a 300 ft long, 10 ft wide PCC Road (M20 grade 150mm thick over 75mm brick flat soling, sand cushion, side brick edging, curing, and worksite facilities)."
                            }
                            presetChip("RCC Drain 400 ft") {
                                promptText = "Generate a detailed, multi-heading Bihar MGNREGA SECURE estimate for a 400 ft long pure RCC drain (internal width 0.60m, depth 0.60m, 150mm walls & base slab with RCC cover slab, shuttering, TMT reinforcement, plastering, backfilling, and worksite facilities)."
                            }
                            presetChip("Paver Block 500 ft") {
                                promptText = "Generate a detailed, multi-heading Bihar MGNREGA SECURE estimate for a 500 ft long, 12 ft wide 60mm interlocking paver block road with brick edge retaining wall, sand cushion, earthwork dressing, and worksite facilities."
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button {
                            showFilePicker = true
                        } label: {
                            Label("+ Files (PDF, Photo, Plan)", systemImage: "paperclip")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(pal.panel.opacity(0.85))
                                .foregroundColor(pal.fg)
                                .cornerRadius(8)
                        }
                        Spacer()
                        if !attachments.isEmpty {
                            Button("Clear") { attachments.removeAll() }
                                .font(.system(size: 11))
                                .foregroundColor(SecureTheme.red)
                        }
                    }

                    ForEach(attachments) { att in
                        HStack {
                            Image(systemName: "doc.fill").foregroundColor(pal.accent)
                            Text(att.fileName).font(.system(size: 11)).foregroundColor(pal.fg).lineLimit(1)
                            Spacer()
                            Text("\(att.data.count / 1024) KB").font(.system(size: 10)).foregroundColor(pal.muted)
                        }
                        .padding(6)
                        .background(pal.card.opacity(0.8))
                        .cornerRadius(6)
                    }
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundColor(SecureTheme.red)
                }

                Button {
                    Task { await runGeneration() }
                } label: {
                    HStack(spacing: 8) {
                        if isGenerating {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: mode == .modifyCurrent && canModifyCurrent ? "wand.and.stars" : "sparkles")
                        }
                        Text(isGenerating
                             ? (mode == .modifyCurrent && canModifyCurrent ? "Modifying Estimate..." : "Generating Detailed Estimate...")
                             : (mode == .modifyCurrent && canModifyCurrent ? "Modify Current Estimate" : "Generate SECURE Estimate"))
                    }
                    .font(.system(size: 14, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating ? pal.panel : (mode == .modifyCurrent && canModifyCurrent ? SecureTheme.blue : pal.accent))
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
                .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)

                if !historyNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Recent AI Edits")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(pal.muted)
                        ForEach(historyNotes.prefix(5), id: \.self) { note in
                            Text(note)
                                .font(.system(size: 10.5))
                                .foregroundColor(pal.fg.opacity(0.9))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(7)
                                .background(pal.card.opacity(0.7))
                                .cornerRadius(7)
                        }
                    }
                }
            }
            .padding(12)
        }
        .onAppear {
            consumeIncomingAttachment()
            if automation.activeEstimate != nil {
                mode = .modifyCurrent
            }
        }
        .onChange(of: incomingAttachment) { _ in consumeIncomingAttachment() }
        .sheet(isPresented: $showFilePicker) {
            DocumentPickerSheet(
                contentTypes: [.pdf, .png, .jpeg, .plainText, .item, .data],
                allowsMultipleSelection: true
            ) { urls in
                for url in urls {
                    if let data = try? Data(contentsOf: url) {
                        let ext = url.pathExtension.lowercased()
                        let mime = ext == "pdf" ? "application/pdf" : (ext == "png" ? "image/png" : (ext == "jpg" || ext == "jpeg" ? "image/jpeg" : "application/pdf"))
                        attachments.append(AIAttachment(fileName: url.lastPathComponent, mimeType: mime, data: data))
                    }
                }
            }
        }
    }

    private func consumeIncomingAttachment() {
        guard let att = incomingAttachment else { return }
        if !attachments.contains(where: { $0.fileName == att.fileName }) {
            attachments.append(att)
        }
        if promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            promptText = "Extract EVERY heading, Bihar SOR item code, and measurement row (No, L, B, D, deductions) from the attached estimate PDF accurately in English."
        }
        mode = .newEstimate
        incomingAttachment = nil
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(pal.card.opacity(0.85))
            .foregroundColor(pal.accent)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(pal.line, lineWidth: 1))
    }

    private func runGeneration() async {
        errorMessage = nil
        isGenerating = true
        defer { isGenerating = false }

        let userReq = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetExisting = (mode == .modifyCurrent) ? automation.activeEstimate : nil

        do {
            let est = try await GeminiAIService.shared.generateEstimate(
                prompt: userReq,
                attachments: attachments,
                geminiApiKey: effectiveGeminiKey,
                anthropicApiKey: license.cloudAnthropicKey,
                preferredProvider: license.cloudAIProvider,
                existingEstimate: targetExisting
            )
            automation.activeEstimate = est
            automation.isVerifiedByUser = false
            let verb = targetExisting != nil ? "Modified" : "Generated"
            automation.appendLog("✨ 100% AI \(verb) '\(est.title)' (\(est.headings.count) H, \(est.totalItemCount) items)")
            historyNotes.insert("\(verb): \(userReq.prefix(70)) → \(est.headings.count) H, \(est.totalItemCount) items (₹\(Int(est.estimatedGrandTotal.rounded())))", at: 0)
            promptText = ""
            mode = .modifyCurrent
            onEstimateReady()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
