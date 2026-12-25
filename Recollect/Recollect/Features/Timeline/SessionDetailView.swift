import SwiftUI

struct SessionDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss

    let session: MirrorSession
    @State private var segments: [MirrorTranscriptSegment] = []
    @State private var memoryItems: [MirrorMemoryItem] = []
    @State private var editingSegment: MirrorTranscriptSegment?
    @State private var editDraftText: String = ""
    @State private var showDeleteConfirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                if !memoryItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Derived Memory (Tier 2)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)

                        ForEach(memoryItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label(item.itemType.displayName, systemImage: item.itemType.systemImage)
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    EpistemicBadge(status: item.epistemicStatus)
                                }
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                if let span = item.evidenceSpans.first {
                                    Button {
                                        container.audioPlayer.play(chunkId: span.chunkId, startMs: span.startMs)
                                    } label: {
                                        Label("“\(span.verbatimQuote)”", systemImage: "play.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(RecollectTheme.evidenceCyan)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .recollectGlassCard(cornerRadius: 18)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Verbatim Transcript (Tier 1)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    ForEach(segments) { seg in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(seg.speakerLabel.capitalized)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(RecollectTheme.evidenceCyan)
                                Text(formatMs(seg.startMs))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if seg.isEdited {
                                    Text("Edited")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(RecollectTheme.verifiedEmerald)
                                }
                                Spacer()
                                Button {
                                    container.audioPlayer.play(chunkId: seg.chunkId, startMs: seg.startMs)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.caption2)
                                        .padding(7)
                                }
                                .recollectGlassCircle(tint: RecollectTheme.evidenceCyan)

                                Button {
                                    editingSegment = seg
                                    editDraftText = seg.effectiveText
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption2)
                                        .padding(7)
                                }
                                .recollectGlassCircle()
                                .accessibilityIdentifier("session.editSegment.\(seg.segmentId)")
                            }

                            Text(seg.effectiveText)
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .recollectGlassCard(cornerRadius: 18)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(RecollectTheme.recordingCoral)
                }
                .accessibilityIdentifier("session.deleteButton")
            }
        }
        .task { reload() }
        .sheet(item: $editingSegment) { seg in
            NavigationStack {
                Form {
                    Section("Original ASR (Immutable Tier 1)") {
                        Text(seg.rawText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Section("Your Correction Overlay") {
                        TextEditor(text: $editDraftText)
                            .frame(minHeight: 120)
                            .accessibilityIdentifier("session.editTextEditor")
                    }
                }
                .navigationTitle("Fix Transcript")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { editingSegment = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            saveEdit(segment: seg, newText: editDraftText)
                            editingSegment = nil
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog("Hard-Delete Session?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete Permanently", role: .destructive) {
                Task {
                    await container.syncClient.hardDeleteSession(sessionId: session.sessionId)
                    container.notifyMirrorChanged()
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deleted immediately from your iPhone and MacBook Air (PRAGMA secure_delete = ON). Offsite encrypted restic backups expire in ≤14 days unless pruned manually on your Mac.")
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(session.captureMode.displayName, systemImage: session.captureMode.systemImage)
                Text("·")
                Label(session.consentTag.displayName, systemImage: session.consentTag.systemImage)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(RecollectTheme.evidenceCyan)

            Text(session.startedAt.formatted(date: .complete, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(session.summaryBullets, id: \.self) { bullet in
                Text("• \(bullet)")
                    .font(.subheadline)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recollectGlassCard(cornerRadius: 22)
    }

    private func reload() {
        segments = (try? container.mirrorStore.fetchSegments(for: session.sessionId)) ?? []
        memoryItems = (try? container.mirrorStore.fetchMemoryItems(sessionId: session.sessionId)) ?? []
    }

    private func saveEdit(segment: MirrorTranscriptSegment, newText: String) {
        let cleaned = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        try? container.mirrorStore.applyLocalTranscriptEdit(segmentId: segment.segmentId, editedText: cleaned)
        reload()
        Task {
            await container.syncClient.sendTranscriptEdit(TranscriptEditRequest(
                segmentId: segment.segmentId,
                chunkId: segment.chunkId,
                startMs: segment.startMs,
                endMs: segment.endMs,
                originalText: segment.rawText,
                editedText: cleaned
            ))
        }
    }

    private func formatMs(_ ms: Int) -> String {
        let total = max(0, ms / 1000)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
