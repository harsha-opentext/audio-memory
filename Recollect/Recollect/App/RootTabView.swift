import SwiftUI

struct RootTabView: View {
    @Environment(AppContainer.self) private var container
    @State private var selectedTab: Tab = .capture
    @State private var showSettings = false

    enum Tab: Hashable {
        case capture, timeline, ask, triage
    }

    var body: some View {
        ZStack {
            AmbientGlassBackdrop(isRecording: container.captureEngine.isRecording)

            if container.lockManager.isUnlocked || selectedTab == .capture {
                TabView(selection: $selectedTab) {
                    NavigationStack {
                        CaptureView(showSettings: $showSettings)
                    }
                    .tabItem {
                        Label("Capture", systemImage: "waveform.circle.fill")
                    }
                    .tag(Tab.capture)

                    NavigationStack {
                        TimelineView(showSettings: $showSettings)
                    }
                    .tabItem {
                        Label("Timeline", systemImage: "clock.arrow.circlepath")
                    }
                    .tag(Tab.timeline)

                    NavigationStack {
                        AskSearchView(showSettings: $showSettings)
                    }
                    .tabItem {
                        Label("Ask", systemImage: "sparkles.rectangle.stack")
                    }
                    .tag(Tab.ask)

                    NavigationStack {
                        TriageView(showSettings: $showSettings)
                    }
                    .tabItem {
                        Label("Triage", systemImage: "checklist.unchecked")
                    }
                    .tag(Tab.triage)
                }
                .tint(container.captureEngine.isRecording ? RecollectTheme.recordingCoral : RecollectTheme.evidenceCyan)
                .safeAreaInset(edge: .bottom) {
                    if container.audioPlayer.activeChunkId != nil {
                        MiniAudioPlayerBar()
                            .padding(.horizontal, 16)
                            .padding(.bottom, 54)
                    }
                }
            } else {
                biometricLockScreen
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
            }
            .presentationBackground(.ultraThinMaterial)
        }
    }

    private var biometricLockScreen: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(RecollectTheme.evidenceCyan)

            Text("Recollect Archive Locked")
                .font(.title2.bold())

            Text("Face ID protects your transcripts, playback, and memory archive.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                Task { await container.lockManager.authenticate() }
            } label: {
                Label("Unlock with Face ID", systemImage: "faceid")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
            }
            .recollectGlassPill(tint: RecollectTheme.evidenceCyan)
        }
        .padding(32)
        .recollectGlassCard(cornerRadius: 32)
        .padding(24)
    }
}

private struct MiniAudioPlayerBar: View {
    @Environment(AppContainer.self) private var container

    var body: some View {
        HStack(spacing: 12) {
            Button {
                container.audioPlayer.togglePlayPause()
            } label: {
                Image(systemName: container.audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.headline)
                    .frame(width: 34, height: 34)
            }
            .recollectGlassCircle(tint: RecollectTheme.evidenceCyan)

            VStack(alignment: .leading, spacing: 2) {
                Text(container.audioPlayer.statusNote ?? "Playing evidence clip")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(formatTime(container.audioPlayer.currentTimeSeconds))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                container.audioPlayer.scrub(bySeconds: -5)
            } label: {
                Image(systemName: "gobackward.5")
                    .font(.subheadline.weight(.semibold))
            }

            Button {
                container.audioPlayer.scrub(bySeconds: 5)
            } label: {
                Image(systemName: "goforward.5")
                    .font(.subheadline.weight(.semibold))
            }

            Button {
                container.audioPlayer.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .recollectGlassPill()
    }

    private func formatTime(_ sec: Double) -> String {
        let total = max(0, Int(sec))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
