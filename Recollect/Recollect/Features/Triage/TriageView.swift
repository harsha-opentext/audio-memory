import SwiftUI

struct TriageView: View {
    @Environment(AppContainer.self) private var container
    @Binding var showSettings: Bool

    @State private var filter: FilterMode = .provisional
    @State private var items: [MirrorMemoryItem] = []

    enum FilterMode: String, CaseIterable, Identifiable {
        case provisional = "Needs Review"
        case confirmed = "Confirmed"
        case all = "All"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    ForEach(FilterMode.allCases) { mode in
                        let selected = filter == mode
                        Button {
                            filter = mode
                            reload()
                        } label: {
                            Text(mode.rawValue)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .recollectGlassPill(tint: selected ? RecollectTheme.inferredViolet : nil)
                        .accessibilityIdentifier("triage.filter.\(mode.rawValue)")
                    }
                }

                if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(RecollectTheme.verifiedEmerald)
                        Text(filter == .provisional ? "All Caught Up" : "No Memory Items Yet")
                            .font(.headline)
                        Text("Every extracted commitment, decision, and fact stays provisional until you confirm or retract it here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(26)
                    .frame(maxWidth: .infinity)
                    .recollectGlassCard(cornerRadius: 24)
                } else {
                    ForEach(items) { item in
                        triageCard(for: item)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Triage")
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
    }

    private func triageCard(for item: MirrorMemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(item.itemType.displayName, systemImage: item.itemType.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RecollectTheme.evidenceCyan)
                Spacer()
                EpistemicBadge(status: item.epistemicStatus)
            }

            Text(item.title)
                .font(.headline)

            Text(item.detailText)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let span = item.evidenceSpans.first {
                Button {
                    container.audioPlayer.play(chunkId: span.chunkId, startMs: span.startMs)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(RecollectTheme.evidenceCyan)
                        Text("“\(span.verbatimQuote)”")
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            if item.epistemicStatus == .extractedUnverified {
                HStack(spacing: 10) {
                    Button {
                        adjudicate(item: item, status: .userConfirmed, action: "confirm")
                    } label: {
                        Label("Confirm", systemImage: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(RecollectTheme.verifiedEmerald)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .recollectGlassPill(tint: RecollectTheme.verifiedEmerald)
                    .accessibilityIdentifier("triage.confirm.\(item.itemId)")

                    Button {
                        adjudicate(item: item, status: .retracted, action: "retract")
                    } label: {
                        Label("Retract", systemImage: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(RecollectTheme.recordingCoral)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .recollectGlassPill(tint: RecollectTheme.recordingCoral)
                    .accessibilityIdentifier("triage.retract.\(item.itemId)")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recollectGlassCard(cornerRadius: 22)
    }

    private func reload() {
        let status: EpistemicStatus? = switch filter {
        case .provisional: .extractedUnverified
        case .confirmed: .userConfirmed
        case .all: nil
        }
        items = (try? container.mirrorStore.fetchMemoryItems(statusFilter: status)) ?? []
    }

    private func adjudicate(item: MirrorMemoryItem, status: EpistemicStatus, action: String) {
        try? container.mirrorStore.updateMemoryAdjudication(itemId: item.itemId, newStatus: status)
        reload()
        Task {
            await container.syncClient.sendAdjudication(
                itemId: item.itemId,
                payload: AdjudicationRequest(action: action, editedTitle: nil, editedDetail: nil, note: nil)
            )
        }
    }
}
