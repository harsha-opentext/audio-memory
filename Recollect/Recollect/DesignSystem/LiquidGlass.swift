import SwiftUI

/// Liquid Glass styling helpers targeting iOS 26's native `.glassEffect` APIs
/// with a refined specular `.ultraThinMaterial` fallback for iOS 18–25.
public extension View {
    @ViewBuilder
    func recollectGlassCard(
        cornerRadius: CGFloat = 24,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
            } else {
                self.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
            }
        } else {
            self
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(0.14))
                            }
                        }
                        .overlay {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(0.42),
                                        .white.opacity(0.10),
                                        .white.opacity(0.04)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                        }
                        .shadow(color: .black.opacity(0.12), radius: 16, y: 8)
                }
        }
    }

    @ViewBuilder
    func recollectGlassPill(
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: Capsule()
                )
            } else {
                self.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: Capsule()
                )
            }
        } else {
            self
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                Capsule().fill(tint.opacity(0.18))
                            }
                        }
                        .overlay {
                            Capsule().strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                        }
                        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                }
        }
    }

    @ViewBuilder
    func recollectGlassCircle(
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: Circle()
                )
            } else {
                self.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: Circle()
                )
            }
        } else {
            self
                .background {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                Circle().fill(tint.opacity(0.22))
                            }
                        }
                        .overlay {
                            Circle().strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.5), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                        }
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                }
        }
    }
}

public struct EpistemicBadge: View {
    public let status: EpistemicStatus

    public init(status: EpistemicStatus) {
        self.status = status
    }

    public var body: some View {
        let color = RecollectTheme.epistemicColor(for: status)
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(status.badgeLabel)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}
