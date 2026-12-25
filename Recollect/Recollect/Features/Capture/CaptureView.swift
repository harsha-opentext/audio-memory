import SwiftUI

struct CaptureView: View {
    @Environment(AppContainer.self) private var container
    @Binding var showSettings: Bool

    @State private var redactionFeedback: String?
    @State private var showRedactionConfirm = false
    @State private var pendingForgetMinutes = 5

    private let availableTags = ["work", "personal", "walk", "meeting"]

    var body: some View {
        @Bindable var engine = container.captureEngine

        ScrollView {
            VStack(spacing: 22) {
                macStatusPill

                modeSelector(engine: engine)

                if engine.selectedMode == .session {
                    consentSelector(engine: engine)
                }

                // Hero Liquid Glass Capture Orb + Waveform
                VStack(spacing: 18) {
                    WaveformView(
                        samples: engine.waveformSamples,
                        isRecording: engine.isRecording
                    )
                    .frame(height: 54)
                    .padding(.horizontal, 12)

                    Text(engine.isRecording ? engine.formatDuration(engine.elapsedSeconds) : "Ready to Capture")
                        .font(.system(size: engine.isRecording ? 42 : 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())

                    if engine.isRecording {
                        HStack(spacing: 10) {
                            Label(engine.currentRouteLabel.replacingOccurrences(of: "_", with: " "), systemImage: "mic.fill")
                            Text("·")
                            Text("Chunk #\(engine.activeChunkSeq)")
                            if engine.activePinCount > 0 {
                                Text("·")
                                Label("\(engine.activePinCount)", systemImage: "bookmark.fill")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    // Primary Record Button
                    Button {
                        Task { await engine.toggleRecording() }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(
                                    engine.isRecording
                                    ? RecollectTheme.recordingCoral
                                    : RecollectTheme.evidenceCyan
                                )
                                .frame(width: 88, height: 88)
                                .shadow(
                                    color: (engine.isRecording ? RecollectTheme.recordingCoral : RecollectTheme.evidenceCyan).opacity(0.45),
                                    radius: 20, y: 8
                                )

                            Image(systemName: engine.isRecording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .padding(12)
                    }
                    .recollectGlassCircle(
                        tint: engine.isRecording ? RecollectTheme.recordingCoral : RecollectTheme.evidenceCyan
                    )
                    .accessibilityIdentifier("capture.recordButton")
                    .sensoryFeedback(.impact(weight: .medium), trigger: engine.isRecording)

                    if let banner = engine.statusBanner {
                        Text(banner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                }
                .padding(.vertical, 24)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
                .recollectGlassCard(cornerRadius: 32, tint: engine.isRecording ? RecollectTheme.recordingCoral : nil)

                // Active Session Controls: Bookmark + Panic Redaction
                HStack(spacing: 12) {
                    Button {
                        engine.dropMomentPin()
                    } label: {
                        Label("Bookmark", systemImage: "bookmark.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .disabled(!engine.isRecording)
                    .opacity(engine.isRecording ? 1.0 : 0.45)
                    .recollectGlassPill(tint: RecollectTheme.warmAmber)

                    Menu {
                        Button(role: .destructive) {
                            pendingForgetMinutes = 5
                            showRedactionConfirm = true
                        } label: {
                            Label("Forget Last 5 Minutes", systemImage: "trash.slash")
                        }
                        Button(role: .destructive) {
                            pendingForgetMinutes = 15
                            showRedactionConfirm = true
                        } label: {
                            Label("Forget Last 15 Minutes", systemImage: "trash.slash.fill")
                        }
                    } label: {
                        Label("Forget Recent", systemImage: "trash.slash.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(RecollectTheme.recordingCoral)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .recollectGlassPill(tint: RecollectTheme.recordingCoral)
                    .accessibilityIdentifier("capture.forgetRecentMenu")
                }

                if let redactionFeedback {
                    Text(redactionFeedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .recollectGlassPill()
                }

                // Quick Tags (for Session / Note)
                if engine.selectedMode != .ambient {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Session Tags")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)

                        HStack(spacing: 8) {
                            ForEach(availableTags, id: \.self) { tag in
                                let isSelected = engine.selectedTags.contains(tag)
                                Button {
                                    if isSelected { engine.selectedTags.remove(tag) }
                                    else { engine.selectedTags.insert(tag) }
                                } label: {
                                    Text("#\(tag)")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                }
                                .recollectGlassPill(tint: isSelected ? RecollectTheme.evidenceCyan : nil)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Recollect")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                }
                .accessibilityIdentifier("nav.settingsButton")
            }
        }
        .confirmationDialog(
            "Forget the last \(pendingForgetMinutes) minutes?",
            isPresented: $showRedactionConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Immediately", role: .destructive) {
                Task {
                    redactionFeedback = await container.redactionService.forgetLast(
                        minutes: pendingForgetMinutes,
                        activeEngine: container.captureEngine
                    )
                    container.notifyMirrorChanged()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes audio immediately from your iPhone and queues a hard-delete cascade for any chunks already synced to your MacBook Air.")
        }
    }

    private var macStatusPill: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(container.syncClient.reachability.isOnline ? RecollectTheme.verifiedEmerald : RecollectTheme.warmAmber)
                .frame(width: 8, height: 8)

            Text(container.syncClient.reachability.statusLabel)
                .font(.caption.weight(.semibold))

            Spacer()

            if container.syncClient.pendingUploadCount > 0 {
                Text("\(container.syncClient.pendingUploadCount) queued")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    await container.syncClient.syncNow()
                    container.notifyMirrorChanged()
                }
            } label: {
                if container.syncClient.isSyncing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption.bold())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .recollectGlassPill()
    }

    private func modeSelector(engine: AudioCaptureEngine) -> some View {
        let modes: [CaptureMode] = container.ambientModeEnabled
            ? [.voiceNote, .session, .ambient]
            : [.voiceNote, .session]

        return HStack(spacing: 8) {
            ForEach(modes) { mode in
                let selected = engine.selectedMode == mode
                Button {
                    guard !engine.isRecording else { return }
                    engine.selectedMode = mode
                } label: {
                    Label(mode.displayName, systemImage: mode.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .recollectGlassPill(tint: selected ? RecollectTheme.evidenceCyan : nil)
                .opacity(engine.isRecording && !selected ? 0.45 : 1.0)
                .accessibilityIdentifier("capture.mode.\(mode.rawValue)")
            }
        }
    }

    private func consentSelector(engine: AudioCaptureEngine) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach([ConsentTag.solo, ConsentTag.consentedGroup]) { tag in
                    let selected = engine.selectedConsent == tag
                    Button {
                        guard !engine.isRecording else { return }
                        engine.selectedConsent = tag
                    } label: {
                        Label(tag.displayName, systemImage: tag.systemImage)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .recollectGlassPill(tint: selected ? RecollectTheme.verifiedEmerald : nil)
                    .accessibilityIdentifier("capture.consent.\(tag.rawValue)")
                }
            }
            if engine.selectedConsent == .consentedGroup {
                Label("Confirm everyone present knows recording is active.", systemImage: "hand.raised.fill")
                    .font(.caption2)
                    .foregroundStyle(RecollectTheme.warmAmber)
                    .padding(.leading, 4)
            }
        }
    }
}
