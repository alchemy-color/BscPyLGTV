import SwiftUI
import AppKit

// MARK: - card container

struct SectionCard<Content: View>: View {
    let title: String?
    var subtitle: String?
    var helpTopic: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, subtitle: String? = nil, helpTopic: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.helpTopic = helpTopic
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title)
                            .font(.headline)
                        Spacer()
                        if let helpTopic {
                            HelpLink(topic: helpTopic)
                        }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        )
    }
}

// MARK: - status badge

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .font(.callout)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - remote button

struct RemoteButton: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var tint: Color?
    var prominent: Bool = false
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: prominent ? 18 : 14, weight: .semibold))
                }
                Text(title)
                    .font(prominent ? .body.weight(.semibold) : .callout)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(tint ?? .primary)
            .frame(maxWidth: .infinity, minHeight: prominent ? 52 : 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .help(help ?? tooltipText)
    }

    private var tooltipText: String {
        if let help { return help }
        if !title.isEmpty { return title }
        return systemImage.map { "Button (\($0))" } ?? "Button"
    }
}

// MARK: - key/value rows

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 150, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
    }
}

// MARK: - slider with commit-on-release

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var displayValue: String?
    var help: String?
    let onCommit: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(displayValue ?? String(Int(value)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            Slider(value: $value, in: range, step: step) { editing in
                if !editing {
                    onCommit(value)
                }
            }
            .help(help ?? "Drag to change \(title.lowercased()); the value is sent when you release the slider.")
        }
    }
}

// MARK: - empty state

struct EmptyHint: View {
    let title: String
    let message: String
    var systemImage: String = "tv"

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - scrolling content helper

struct Scrollable<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
