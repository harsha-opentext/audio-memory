import SwiftUI

struct AskSearchView: View {
    @Environment(AppContainer.self) private var container
    @Binding var showSettings: Bool

    @State private var queryText = ""
    @State private var offlineHits: [OfflineSearchHit] = []
    @State private var qaResponse: GroundedQAResponse?
    @State private var isSynthesizing = false
    @State private var synthesisNote: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                searchBar

                if !container.syncClient.reachability.isOnline {
                    Label(
                        "MacBook Air offline — instant FTS5 search runs locally on your iPhone mirror. Wake your Mac for local MLX Q&A synthesis.",
                        systemImage: "bolt.horizontal.icloud"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .recollectGlassCard(cornerRadius: 16, tint: RecollectTheme.warmAmber)
                }

                if isSynthesizing {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Synthesizing grounded answer on MacBook Air M2…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .recollectGlassCard(cornerRadius: 20)
                }

                if let qaResponse {
                    groundedAnswerView(qaResponse)
                } else if let synthesisNote {
                    Text(synthesisNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                if !offlineHits.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Direct Evidence Hits (\(offlineHits.count))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)

                        ForEach(offlineHits) { hit in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(hit.sourceKind.rawValue)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(RecollectTheme.evidenceCyan.opacity(0.18), in: Capsule())
                                        .foregroundStyle(RecollectTheme.evidenceCyan)

                                    Text(hit.sessionTitle)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)

                                    Spacer()

                                    Button {
                                        container.audioPlayer.play(chunkId: hit.chunkId, startMs: hit.startMs)
                                    } label: {
                                        Label(formatMs(hit.startMs), systemImage: "play.fill")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                    }
                                    .recollectGlassPill(tint: RecollectTheme.evidenceCyan)
                                }

                                Text("“\(hit.snippet)”")
                                    .font(.subheadline)

                                Text("\(hit.speakerLabel.capitalized) · \(hit.recordedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .recollectGlassCard(cornerRadius: 18)
                        }
                    }
                } else if !queryText.isEmpty {
                    Text("No matching recordings found in your local mirror.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity)
                        .recollectGlassCard(cornerRadius: 18)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Ask & Search")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search transcripts or ask a question…", text: $queryText)
                .accessibilityIdentifier("ask.searchField")
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onChange(of: queryText) { _, newValue in
                    qaResponse = nil
                    synthesisNote = nil
                    offlineHits = (try? container.mirrorStore.searchOffline(query: newValue)) ?? []
                }
                .onSubmit {
                    Task { await runAskIfOnline() }
                }

            if !queryText.isEmpty {
                Button {
                    Task { await runAskIfOnline() }
                } label: {
                    Image(systemName: "sparkles")
                        .font(.subheadline.bold())
                        .foregroundStyle(RecollectTheme.inferredViolet)
                }
                .disabled(!container.syncClient.reachability.isOnline || isSynthesizing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .recollectGlassPill()
    }

    private func groundedAnswerView(_ response: GroundedQAResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Grounded Synthesis", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if let model = response.generatedByModel {
                    Text(model)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if response.abstained {
                Text(response.abstentionReason ?? "No matching recording found in your archive.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(response.sections) { section in
                    let color = RecollectTheme.sectionColor(for: section.kind)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.kind.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(color)

                        Text(section.statement)
                            .font(.subheadline)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(section.citations) { cite in
                                    Button {
                                        container.audioPlayer.play(chunkId: cite.chunkId, startMs: cite.startMs)
                                    } label: {
                                        Label(cite.timestampLabel, systemImage: "play.fill")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                    }
                                    .recollectGlassPill(tint: color)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recollectGlassCard(cornerRadius: 22, tint: RecollectTheme.inferredViolet)
    }

    private func runAskIfOnline() async {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        offlineHits = (try? container.mirrorStore.searchOffline(query: trimmed)) ?? []

        guard container.syncClient.reachability.isOnline else {
            synthesisNote = "Showing offline mirror matches. Open your MacBook Air for grounded MLX synthesis."
            return
        }
        isSynthesizing = true
        defer { isSynthesizing = false }
        do {
            qaResponse = try await container.syncClient.askGroundedQuestion(trimmed)
        } catch {
            synthesisNote = "Mac Q&A unavailable (\(error.localizedDescription)); showing offline hits below."
        }
    }

    private func formatMs(_ ms: Int) -> String {
        let total = max(0, ms / 1000)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
