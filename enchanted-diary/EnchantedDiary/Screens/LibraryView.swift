import SwiftUI

struct LibraryView: View {
    let model: AppModel
    @State private var conversations: [Conversation] = []
    @State private var query = ""
    @State private var results: [DiaryStore.SearchResult] = []
    @State private var doomed: Conversation?
    @State private var deletionFailed = false

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    ForEach(conversations) { conversation in
                        row(conversation, preview: preview(of: conversation), reply: conversation.orderedEntries.first?.replyText) { model.diary.open(conversation) }
                            .swipeActions { Button("Delete") { doomed = conversation }.tint(Color(uiColor: DiaryInk.oxblood.color)) }
                            .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { doomed = conversation } }
                    }
                } else {
                    ForEach(results) { result in
                        row(result.conversation, preview: result.excerpt) { model.diary.open(result.conversation, showing: result.page) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            .background(Style.background)
            .overlay { emptiness }
            .navigationTitle("Diary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Style.background, for: .navigationBar)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your pages")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back to page") { model.showsLibrary = false } }
                ToolbarItem(placement: .primaryAction) {
                    Button("New conversation", systemImage: "square.and.pencil") {
                        model.diary.startConversation()
                        model.showsLibrary = false
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") { model.panel = .settings }
                }
            }
        }
        .onAppear(perform: reload)
        .onChange(of: model.panel) { reload() }
        .task(id: query) {
            // Wait for a pause in typing.
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(180)) }
            if !Task.isCancelled { results = model.store.search(query) }
        }
        .confirmationDialog("Delete this conversation?", isPresented: Binding { doomed != nil } set: { if !$0 { doomed = nil } },
                            titleVisibility: .visible, presenting: doomed) { conversation in
            Button("Delete", role: .destructive) { delete(conversation) }
        } message: { _ in
            Text("Its pages, the diary’s replies and anything remembered from it will be erased for good.")
        }
        .alert("The conversation could not be deleted.", isPresented: $deletionFailed) {}
    }

    @ViewBuilder private var emptiness: some View {
        if query.isEmpty, conversations.isEmpty {
            Text("Nothing has been written yet.").font(Style.body).foregroundStyle(Style.faint)
        } else if !query.isEmpty, results.isEmpty {
            Text("No page mentions that.").font(Style.body).foregroundStyle(Style.faint)
        }
    }

    private func row(_ conversation: Conversation, preview: String, reply: String? = nil, open: @escaping () -> Void) -> some View {
        Button {
            open()
            model.showsLibrary = false
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(conversation.startedAt.formatted(date: .long, time: .shortened))
                    .font(.footnote).foregroundStyle(Style.faint)
                Text(preview).font(Style.body).foregroundStyle(Style.text).lineLimit(2).multilineTextAlignment(.leading)
                if let reply, !reply.isEmpty {
                    Text(reply.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                        .font(.system(.callout, design: .serif)).italic().foregroundStyle(Style.control).lineLimit(1)
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(Style.divider)
        .accessibilityIdentifier("conversation")
    }

    private func preview(of conversation: Conversation) -> String {
        guard let first = conversation.orderedEntries.first else { return "Not yet shown to the diary" }
        return first.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func reload() {
        conversations = model.store.conversations()
        results = model.store.search(query)
    }

    private func delete(_ conversation: Conversation) {
        // Let go of the row before its record disappears.
        conversations.removeAll { $0.id == conversation.id }
        results = []
        do { try model.diary.delete(conversation) } catch { deletionFailed = true }
        reload()
    }
}

/// The words behind the handwriting, where a misreading can be put right.
struct TranscriptView: View {
    let model: AppModel
    @State private var editing: Entry?
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.diary.conversation.orderedEntries) { entry in
                VStack(alignment: .leading, spacing: 10) {
                    Text(entry.writtenAt.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Style.faint)
                    if editing === entry {
                        TextField("What you wrote", text: $text, axis: .vertical).font(Style.body)
                            .accessibilityIdentifier("edit-entry")
                        Button("Done") { model.diary.correct(entry, to: text); editing = nil }
                    } else {
                        Text(entry.text).font(Style.body).foregroundStyle(Style.text)
                        Button("Edit what was read") { text = entry.text; editing = entry }.font(.footnote)
                    }
                    if !entry.replyText.isEmpty {
                        Text(entry.replyText).font(Style.body).italic().foregroundStyle(Color(uiColor: entry.replyInk.color))
                    }
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Style.divider)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Style.background)
            .overlay {
                if model.diary.conversation.entries.isEmpty {
                    Text("The diary has not read anything here yet.").font(Style.body).foregroundStyle(Style.faint)
                }
            }
            .navigationTitle("What the diary read")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Style.background, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
    }
}
