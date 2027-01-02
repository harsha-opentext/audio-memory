import SwiftUI

struct TimelineView: View {
    @Environment(AppContainer.self) private var container
    @Binding var showSettings: Bool

    @State private var sessions: [MirrorSession] = []
    @State private var localChunks: [LocalAudioChunk] = []

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if !localChunks.isEmpty {
                    localPendingSection
                }

                if sessions.isEmpty {
                    emptyStateCard
                } else {
                    ForEach(sessions) { session in
                        NavigationLink(value: session) {
                            SessionCard(session: session)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Timeline")
        .navigationDestination(for: MirrorSession.self) { session in
            SessionDetailView(session: session)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                }
            }
        }
        .task(id: container.mirrorRefreshNonce) {
            reload()
        }
        .refreshable {
            await container.syncClient.syncNow()
            reload()
        }
    }

    private var localPendingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Local Buffer (Awaiting Mac M2)", systemImage: "iphone.and.arrow.right.outward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RecollectTheme.warmAmber)
                Spacer()
                Text("\(localChunks.count)")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }

            ForEach(localChunks.prefix(5)) { chunk in
                HStack {
                    Image(systemName: chunk.captureMode.systemImage)
                        .foregroundStyle(RecollectTheme.warmAmber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chunk.captureMode.displayName)
                            .font(.subheadline.weight(.medium))
                        Text("\(chunk.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(chunk.durationMs / 1000)s")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        container.audioPlayer.play(chunkId: chunk.chunkId, startMs: 0)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.caption)
                            .padding(8)
                    }
                    .recollectGlassCircle(tint: RecollectTheme.evidenceCyan)
                }
            }
        }
        .padding(16)
        .recollectGlassCard(cornerRadius: 22, tint: RecollectTheme.warmAmber)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.and.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(RecollectTheme.evidenceCyan)

            Text("Your Timeline Is Empty")
                .font(.headline)

            Text("Record a quick voice note or sync processed sessions from your MacBook Air M2. You can also load a sample archive to explore the UI.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                container.loadSampleArchive()
                reload()
            } label: {
                Label("Load Sample Archive", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
            }
            .recollectGlassPill(tint: RecollectTheme.evidenceCyan)
            .accessibilityIdentifier("timeline.loadSampleButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .recollectGlassCard(cornerRadius: 26)
    }

    private func reload() {
        sessions = (try? container.mirrorStore.fetchSessions()) ?? []
        localChunks = ((try? container.bufferStore.queuedChunks()) ?? [])
    }
}

private struct SessionCard: View {
    let session: MirrorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(session.captureMode.displayName, systemImage: session.captureMode.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RecollectTheme.evidenceCyan)

                Spacer()

                Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(session.title)
                .font(.headline)
                .foregroundStyle(.primary)

            if !session.summaryBullets.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(session.summaryBullets.prefix(2), id: \.self) { bullet in
                        Text("• \(bullet)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }

            if !session.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(session.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recollectGlassCard(cornerRadius: 22, interactive: true)
    }
}
