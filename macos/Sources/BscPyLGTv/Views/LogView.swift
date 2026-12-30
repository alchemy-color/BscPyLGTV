import SwiftUI

struct LogView: View {
    @EnvironmentObject private var app: AppState

    @State private var filter = "All"

    private var entries: [LogEntry] {
        switch filter {
        case "Warnings & errors":
            return app.logs.filter { $0.isWarningLike }
        case "Errors":
            return app.logs.filter { ["ERROR", "CRITICAL"].contains($0.level.uppercased()) }
        default:
            return app.logs
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Show", selection: $filter) {
                    ForEach(["All", "Warnings & errors", "Errors"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .frame(width: 190)
                .help("Filter the log by severity")
                Text("\(entries.count) / \(app.logs.count) lines")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy all") {
                    let text = entries.map {
                        "[\($0.date.formatted(date: .omitted, time: .standard))] "
                        + "\($0.level): \($0.message)"
                    }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .help("Copy the visible (filtered) log lines to the clipboard")
                Button("Clear") {
                    app.clearLogs()
                }
                .help("Remove all log lines from the view (does not affect the bridge)")
            }
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(entries) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 82, alignment: .leading)
                                Text(entry.level)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(color(for: entry.level))
                                    .frame(width: 66, alignment: .leading)
                                Text(entry.message)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(entry.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: app.logs.count) { _ in
                    if let last = entries.last {
                        withAnimation {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(Color(NSColor.textBackgroundColor))
    }

    private func color(for level: String) -> Color {
        switch level.uppercased() {
        case "ERROR", "CRITICAL": return .red
        case "WARNING": return .orange
        case "DEBUG": return .secondary
        case "INFO": return .blue
        default: return .primary
        }
    }
}
