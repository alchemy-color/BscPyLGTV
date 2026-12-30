import SwiftUI

struct HelpView: View {
    @EnvironmentObject private var app: AppState

    @State private var selection: String = HelpContent.topics[0].id
    @State private var searchText = ""

    private var visibleTopics: [HelpTopic] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return HelpContent.topics }
        return HelpContent.topics.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.summary.localizedCaseInsensitiveContains(query)
        }
    }

    private var topic: HelpTopic? {
        HelpContent.topic(selection) ?? visibleTopics.first
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search help", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(10)
                Divider()
                List(visibleTopics, selection: $selection) { item in
                    Label(item.title, systemImage: item.icon)
                        .tag(item.id)
                        .help(item.summary)
                }
                .listStyle(.sidebar)
            }
            .frame(minWidth: 210, maxWidth: 280)

            ScrollView {
                if let topic {
                    topicView(topic)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(24)
                } else {
                    EmptyHint(title: "No topic found",
                              message: "Try a different search term.",
                              systemImage: "questionmark")
                        .frame(height: 300)
                }
            }
        }
        .onChange(of: app.requestedHelp) { requested in
            guard let requested else { return }
            if HelpContent.topic(requested) != nil {
                selection = requested
                searchText = ""
            }
            app.requestedHelp = nil
        }
        .onAppear {
            if let requested = app.requestedHelp, HelpContent.topic(requested) != nil {
                selection = requested
                app.requestedHelp = nil
            }
        }
    }

    // MARK: - content

    private func topicView(_ topic: HelpTopic) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label(topic.title, systemImage: topic.icon)
                    .font(.title2.weight(.bold))
                Text(topic.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if !topic.steps.isEmpty {
                section("Steps") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(topic.steps.enumerated()), id: \.element.id) { index, step in
                            stepRow(index: index, step: step)
                        }
                    }
                }
            }

            if !topic.paragraphs.isEmpty {
                section("Details") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(topic.paragraphs.enumerated()), id: \.offset) { _, text in
                            Text(text)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !topic.tips.isEmpty {
                section("Tips") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(topic.tips.enumerated()), id: \.offset) { _, text in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "lightbulb")
                                    .foregroundStyle(.yellow)
                                Text(text)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        SectionCard(title) {
            content()
        }
    }

    private func stepRow(index: Int, step: HelpStep) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index + 1)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title)
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = step.detail {
                    Text(detail)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Small round “?” button that shows a quick-tip overlay on hover (click pins it).
/// The full topic is one click away from inside the overlay.
struct HelpLink: View {
    let topic: String
    @EnvironmentObject private var app: AppState
    @State private var show = false
    @State private var hovering = false

    var body: some View {
        Button {
            show.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Help for this section")
        .help("Quick tip about this section (click for a pinned overlay)")
        .popover(isPresented: $show, arrowEdge: .top) {
            if let item = HelpContent.topic(topic) {
                bubble(for: item)
            } else {
                Text(topic).padding(12)
            }
        }
        .onHover { inside in
            hovering = inside
            if inside {
                show = true
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if !hovering { show = false }
                }
            }
        }
    }

    private func bubble(for item: HelpTopic) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(item.title, systemImage: item.icon)
                .font(.subheadline.weight(.semibold))
            Text(item.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let tip = item.tips.first {
                Label(tip, systemImage: "lightbulb")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let step = item.steps.first {
                Text(step.title)
                    .font(.caption.weight(.medium))
                if let detail = step.detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            Button("Open full help (\(item.title))") {
                app.openHelp(item.id)
                show = false
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(10)
        .frame(width: 300, alignment: .leading)
        .onHover { inside in
            hovering = inside
            if !inside {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if !hovering { show = false }
                }
            }
        }
    }
}
