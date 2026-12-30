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

/// Button background that grows with its label. The system bordered style has a fixed
/// height on recent macOS versions and cuts off labels with more than one line.
struct TileButtonStyle: ButtonStyle {
    var highlighted = false
    var cornerRadius: CGFloat = 8
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        let color = highlighted ? Color.accentColor : Color.primary
        configuration.label
            .background(shape.fill(color.opacity(
                (highlighted ? 0.25 : 0.1) + (configuration.isPressed ? 0.12 : 0))))
            .overlay(shape.strokeBorder(color.opacity(highlighted ? 0.6 : 0.12)))
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
    }
}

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
                        .foregroundStyle(tint ?? .primary)
                }
                if !title.isEmpty {
                    Text(title)
                        .font(prominent ? .body.weight(.semibold) : .callout)
                        .lineLimit(1)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(systemImage == nil ? tint ?? .primary : .primary)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: prominent ? 74 : 48)
        }
        .buttonStyle(TileButtonStyle(cornerRadius: prominent ? 37 : 8))
        .accessibilityLabel(title.isEmpty ? tooltipText : title)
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
            // Rounded here, because Slider's own step draws a tick mark for every value.
            Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }),
                   in: range) { editing in
                if !editing {
                    onCommit(value)
                }
            }
            .accessibilityLabel(title)
            .accessibilityValue(displayValue ?? String(Int(value)))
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

/// Shown in place of a section's controls while no TV is connected.
struct NotConnectedHint: View {
    @EnvironmentObject private var app: AppState
    let message: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 14) {
            EmptyHint(title: "Not connected", message: message, systemImage: systemImage)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let device = app.selectedDevice, device.isValid {
                    Button("Connect to \(device.name)") { app.connect() }
                        .buttonStyle(.borderedProminent)
                }
                if app.selectedDevice?.isSimulated != true {
                    Button("Try simulated TV") { app.trySimulatedTV() }
                }
            }
            .disabled(app.connectionStatus == .connecting)
        }
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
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
