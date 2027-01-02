import SwiftUI

struct SettingsView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss

    @State private var tokenDraft: String = ""
    @State private var sampleLoadedBanner = false

    var body: some View {
        @Bindable var sync = container.syncClient
        @Bindable var lock = container.lockManager
        @Bindable var engine = container.captureEngine
        @Bindable var app = container

        Form {
            Section {
                TextField("https://harsha-mba.tailnet.ts.net", text: $sync.hubBaseURLString)
                    .accessibilityIdentifier("settings.hubURLField")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                SecureField("Per-Device 256-bit Bearer Token", text: $tokenDraft)
                    .accessibilityIdentifier("settings.tokenField")
                    .onAppear { tokenDraft = sync.deviceToken }
                    .onChange(of: tokenDraft) { _, newValue in
                        sync.deviceToken = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    }

                HStack {
                    Text("Hub Status")
                    Spacer()
                    Text(sync.reachability.statusLabel)
                        .foregroundStyle(.secondary)
                }

                Button {
                    Task {
                        await sync.syncNow()
                        container.notifyMirrorChanged()
                    }
                } label: {
                    Label(sync.isSyncing ? "Syncing with MacBook Air…" : "Sync Now with MacBook Air M2", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(sync.isSyncing)

                if let summary = sync.lastSyncSummary {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("MacBook Air M2 Hub (Tailscale)")
            } footer: {
                Text("Zero public ports. All chunks and mirror deltas travel privately over Tailscale WireGuard directly to Harsha's Mac.")
            }

            Section("Sync & Audio Policy") {
                Toggle("Wi-Fi Only Bulk Uploads", isOn: $sync.wifiOnlyUploads)
                Toggle("Fast Path for Quick Voice Notes (<5 MB)", isOn: $sync.allowVoiceNoteFastPath)
                Toggle("Measurement Audio Mode (Disable Apple AGC)", isOn: $engine.useMeasurementMode)

                HStack {
                    Text("Local Audio Buffer")
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: container.bufferStore.localAudioDiskUsageBytes(), countStyle: .file))
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Enable Bounded Ambient Mode (Mode C)", isOn: $app.ambientModeEnabled)
                    .accessibilityIdentifier("settings.ambientToggle")
                if app.ambientModeEnabled {
                    Stepper("Active Start: \(app.ambientStartHour):00", value: $app.ambientStartHour, in: 5...14)
                    Stepper("Active End: \(app.ambientEndHour):00", value: $app.ambientEndHour, in: 15...23)
                }
            } header: {
                Text("Ambient Capture (Opt-In)")
            } footer: {
                Text("Mode C discards silent chunks (<3s speech) on-device before sync. Only enable after validating battery & pocket audio quality (Phase 0).")
            }

            Section("Privacy & Security") {
                Toggle("Require Face ID for Archive & Playback", isOn: $lock.isLockEnabled)
            }

            Section("Preview & Diagnostics") {
                Button {
                    container.loadSampleArchive()
                    sampleLoadedBanner = true
                } label: {
                    Label("Load Sample Archive into Offline Mirror", systemImage: "sparkles")
                }
                if sampleLoadedBanner {
                    Text("Loaded sample sessions, transcripts, and provisional memories.")
                        .font(.caption)
                        .foregroundStyle(RecollectTheme.verifiedEmerald)
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("settings.doneButton")
            }
        }
    }
}
