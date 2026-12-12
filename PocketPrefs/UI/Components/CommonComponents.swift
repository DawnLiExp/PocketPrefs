//
//  CommonComponents.swift
//  PocketPrefs
//
//  Reusable UI components and styles
//

import SwiftUI

// MARK: - Progress View

struct ProgressMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

struct ProgressView: View {
    let progress: Double
    let messageHistory: [ProgressMessage]
    let completionMessage: String?
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 32) {
            CircularProgressView(progress: progress)
                .frame(width: 160, height: 160)

            // Scrolling message history (max 3 lines)
            VStack(spacing: 8) {
                if progress == 1, let completionMessage {
                    Label(completionMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.App.accent.color(for: colorScheme))
                } else {
                    ForEach(messageHistory) { message in
                        Text(message.text)
                            .foregroundColor(
                                message.id == messageHistory.last?.id
                                    ? Color.App.primary.color(for: colorScheme)
                                    : Color.App.secondary.color(for: colorScheme).opacity(0.7)
                            )
                            .lineLimit(1)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)
                                    ))
                    }
                }
            }
            .font(DesignConstants.Typography.body)
            .frame(height: 80)
            .animation(.easeOut(duration: 0.18), value: messageHistory)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial.opacity(0.8))
        .background(
            (Color.App.unifiedBackground.color(for: colorScheme)).opacity(0.3)
        )
    }
}

// MARK: - Circular Progress View

struct CircularProgressView: View {
    let progress: Double
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Background Track
            Circle()
                .stroke(
                    Color.App.progressTrack.color(for: colorScheme),
                    lineWidth: 6
                )

            // Progress Arc with Gradient - smooth animation
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.App.accent.color(for: colorScheme),
                            Color.App.accent.color(for: colorScheme).opacity(0.7),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(
                        lineWidth: 6,
                        lineCap: .round
                    )
                )
                .rotationEffect(.degrees(-90))

            // Decorative Ring
            if !reduceMotion {
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.App.accent.color(for: colorScheme).opacity(0.3),
                                .clear,
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 2
                    )
                    .frame(width: 140, height: 140)
                    .modifier(ContinuousRotation(duration: 3))
            }

            // Center percentage number
            Text(progress, format: .percent.precision(.fractionLength(0)).rounded(rule: .down))
                .font(.system(size: 38, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundColor(Color.App.accent.color(for: colorScheme))
        }
    }
}

// MARK: - Status Badge

struct StatusBadge: View {
    let text: String
    let color: Color
    var style: BadgeStyle = .normal

    enum BadgeStyle {
        case normal, compact
    }

    var body: some View {
        Text(text)
            .font(style == .compact ? DesignConstants.Typography.caption : DesignConstants.Typography.body)
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, style == .compact ? 6 : 8)
            .padding(.vertical, style == .compact ? 2 : 4)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}

// MARK: - Button Styles

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) var isEnabled
    @Environment(\.colorScheme) var colorScheme
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesignConstants.Typography.headline)
            .foregroundColor(Color.App.accent.color(for: colorScheme))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius)
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                Color.App.accent.color(for: colorScheme).opacity(isHovered ? 0.15 : 0.1),
                                Color.App.accent.color(for: colorScheme).opacity(isHovered ? 0.1 : 0.1)
                            ]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius)
                            .stroke(
                                Color.App.accent.color(for: colorScheme),
                                lineWidth: 0.6
                            )
                    )
            )
            .opacity(isEnabled ? 1.0 : 0.5)
            .opacity(configuration.isPressed ? 0.7 : 1.0)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) var isEnabled
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesignConstants.Typography.headline)
            .foregroundColor(isEnabled ? (Color.App.primary.color(for: colorScheme)) : (Color.App.secondary.color(for: colorScheme)))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius)
                    .fill((Color.App.tertiaryBackground.color(for: colorScheme)).opacity(0.4))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius)
                    .stroke(Color.App.lightSeparator.color(for: colorScheme), lineWidth: 0.5)
            )
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.96 : 1))
            .opacity(configuration.isPressed ? 0.8 : 1.0)
    }
}

struct ToolbarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) var isEnabled
    @Environment(\.colorScheme) var colorScheme
    @State private var isHovered = false

    var isDestructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        // Use native Color.primary to ensure it perfectly matches macOS native contrast instead of the custom 1C1C1E hex.
        let baseColor = Color.primary

        configuration.label
            .foregroundColor(isEnabled ? baseColor : Color.App.secondary.color(for: colorScheme).opacity(0.7))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minHeight: 24) // Fixes potential layout jump when SF Symbols have different intrinsic heights
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        isHovered && isEnabled
                            ? Color.App.hoverBackground.color(for: colorScheme)
                            : Color.App.tertiaryBackground.color(for: colorScheme).opacity(colorScheme == .dark ? 0.2 : 0.6)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        Color.App.lightSeparator.color(for: colorScheme),
                        lineWidth: 0.5
                    )
            )
            .opacity(configuration.isPressed ? 0.7 : 1.0)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(DesignConstants.Animation.quick) {
                    isHovered = hovering
                }
            }
    }
}

struct RefreshButton: View {
    let isRefreshing: Bool
    let isEnabled: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Group {
                if isRefreshing, !reduceMotion {
                    Image(systemName: "arrow.clockwise")
                        .modifier(ContinuousRotation(duration: 0.9))
                } else {
                    Image(systemName: isRefreshing ? "hourglass" : "arrow.clockwise")
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .frame(width: 32, height: 32)
            .contentShape(RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius))
        }
        .buttonStyle(RefreshButtonStyle(isRefreshing: isRefreshing))
        .keyboardFocusOutline()
        .disabled(!isEnabled)
        .accessibilityLabel(String(localized: "Common_Refresh", defaultValue: "Refresh"))
        .help(String(localized: "Common_Refresh", defaultValue: "Refresh"))
        .accessibilityValue(isRefreshing ? String(localized: "Common_Refreshing") : String(localized: "Common_Ready"))
    }
}

struct RefreshButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let isRefreshing: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(
                isEnabled
                    ? foregroundColor
                    : Color.App.secondary.color(for: colorScheme).opacity(0.7)
            )
            .opacity(opacity(configuration: configuration))
            .contentShape(RoundedRectangle(cornerRadius: DesignConstants.Layout.smallCornerRadius))
            .onHover { hovering in
                withAnimation(DesignConstants.Animation.quick) {
                    isHovered = hovering
                }
            }
    }

    private var foregroundColor: Color {
        if isRefreshing {
            return Color.App.accent.color(for: colorScheme)
        }
        return Color.App.primary.color(for: colorScheme)
    }

    private func opacity(configuration: Configuration) -> Double {
        if configuration.isPressed {
            return 0.72
        }
        if isRefreshing {
            return 1.0
        }
        if isHovered, isEnabled {
            return 0.82
        }
        return 0.68
    }
}

private struct ContinuousRotation: ViewModifier {
    let duration: Double
    @State private var angle = 0.0

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(angle))
            .onAppear {
                withAnimation(.linear(duration: duration).repeatForever(autoreverses: false)) {
                    angle = 360
                }
            }
    }
}
