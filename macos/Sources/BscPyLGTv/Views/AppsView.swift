import SwiftUI

struct AppsView: View {
    @EnvironmentObject private var app: AppState

    @State private var searchText = ""

    private var filteredApps: [TVState.NamedItem] {
        let apps = app.tv.apps
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.id.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !app.connectionStatus.isConnected {
                EmptyHint(
                    title: "Not connected",
                    message: "Connect to a TV to launch and close apps.",
                    systemImage: "square.grid.2x2"
                )
            } else {
                currentAppBar
                Divider()
                searchField
                Divider()
                appList
            }
        }
    }

    private var currentAppBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Running app")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(app.tv.currentAppId ?? "—")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            Spacer()
            Button("Close current app") {
                guard let current = app.tv.currentAppId, !current.isEmpty else { return }
                app.closeApp(current)
            }
            .disabled(app.tv.currentAppId?.isEmpty ?? true)
            .help("Terminate the currently running app on the TV")
            HelpLink(topic: "apps")
        }
        .padding(12)
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search apps", text: $searchText)
                .textFieldStyle(.plain)
            Text("\(filteredApps.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(10)
    }

    private var appList: some View {
        ScrollView {
            if filteredApps.isEmpty {
                EmptyHint(
                    title: "No apps",
                    message: "The TV reported no installed apps yet. Try reconnecting.",
                    systemImage: "square.grid.2x2"
                )
                .frame(height: 300)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
                    ForEach(filteredApps) { item in
                        let running = app.tv.currentAppId == item.id
                        Button {
                            app.launchApp(item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                Text(item.id)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }
                        .buttonStyle(.bordered)
                        .tint(running ? .accentColor : nil)
                        .help("Launch \(item.title) (\(item.id))" + (running ? " – currently running" : ""))
                        .contextMenu {
                            Button("Launch") { app.launchApp(item.id) }
                            Button("Close") { app.closeApp(item.id) }
                        }
                    }
                }
                .padding(12)
            }
        }
    }
}
