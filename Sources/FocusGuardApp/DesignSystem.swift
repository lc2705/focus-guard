import FocusGuardCore
import SwiftUI

enum FGTheme {
    // Restrained, high-craft semantic palette
    static let focus = Color(red: 0.16, green: 0.65, blue: 0.45)       // Calm Emerald
    static let neutral = Color(red: 0.44, green: 0.50, blue: 0.60)     // Cool Slate
    static let distraction = Color(red: 0.85, green: 0.46, blue: 0.22) // Warm Amber
    static let danger = Color(red: 0.82, green: 0.27, blue: 0.27)      // Muted Crimson
    static let accent = Color(red: 0.27, green: 0.44, blue: 0.85)      // Refined Indigo-Blue
    static let habit = Color(red: 0.78, green: 0.34, blue: 0.48)       // Soft Rose
    static let idle = Color.secondary.opacity(0.55)

    // Surfaces & Hairlines
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let elevatedSurface = Color(nsColor: .textBackgroundColor).opacity(0.55)
    static let hairline = Color.primary.opacity(0.08)
    static let subtleFill = Color.primary.opacity(0.04)

    static let cardRadius: CGFloat = 14
    static let innerRadius: CGFloat = 10

    static func color(for category: ActivityCategory) -> Color {
        switch category {
        case .focused: return focus
        case .neutral: return neutral
        case .distracted: return distraction
        case .idle: return idle
        }
    }

    static func color(for priority: TaskPriority) -> Color {
        switch priority {
        case .high: return danger
        case .medium: return distraction
        case .low: return neutral
        }
    }

    static func color(for status: TaskStatus) -> Color {
        switch status {
        case .todo: return neutral
        case .inProgress: return accent
        case .done: return focus
        }
    }
}

struct FGCard<Content: View>: View {
    var padding: CGFloat = 18
    var highlightColor: Color? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: FGTheme.cardRadius, style: .continuous)
                    .fill(FGTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: FGTheme.cardRadius, style: .continuous)
                            .strokeBorder(
                                highlightColor?.opacity(0.35) ?? FGTheme.hairline,
                                lineWidth: highlightColor != nil ? 1.2 : 1
                            )
                    )
            )
    }
}

struct FGStatusBadge: View {
    let text: String
    let color: Color
    var showDot: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(color.opacity(0.11))
        )
    }
}

struct FGMetricTile: View {
    let label: String
    let value: String
    let detail: String
    let accent: Color

    var body: some View {
        FGCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accent.opacity(0.85))
                        .frame(width: 6, height: 6)
                    Text(label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Text(value)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

struct FGEmptyState: View {
    let icon: String
    let title: String
    var subtitle: String = ""

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}

struct FGRingProgress: View {
    let progress: Double // 0...1
    let color: Color
    var size: CGFloat = 34
    var lineWidth: CGFloat = 3.2

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.25), value: progress)
        }
        .frame(width: size, height: size)
    }
}
