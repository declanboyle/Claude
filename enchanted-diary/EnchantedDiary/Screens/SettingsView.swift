import DiaryCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var exported: ExportedFile?
    @State private var isExporting = false
    @State private var asksToErase = false
    @State private var failure: String?

    var body: some View {
        @Bindable var preferences = model.preferences
        NavigationStack {
            Form {
                Section("The diary’s hand") {
                    HandSample(hand: preferences.hand, ink: preferences.diaryInk, paper: preferences.paper)
                    Picker("Handwriting", selection: $preferences.hand) { ForEach(PenHand.ID.allCases, id: \.self) { Text($0.name) } }
                    InkPicker(title: "Ink", selection: $preferences.diaryInk)
                    Toggle("Write replies out by hand", isOn: $preferences.animates)
                    if preferences.animates {
                        Picker("Writing speed", selection: $preferences.pace) { ForEach(WritingPace.allCases) { Text($0.name) } }
                    }
                }
                Section {
                    TextField("Name", text: $preferences.personality.name, prompt: Text("None"))
                        .onChange(of: preferences.personality.name) { _, name in
                            if name.count > 40 { preferences.personality.name = String(name.prefix(40)) }
                        }
                    Picker("Temperament", selection: $preferences.personality.temperament) {
                        ForEach(Personality.Temperament.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                    }
                    TextField("Anything it should bear in mind", text: $preferences.personality.guidance, axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: preferences.personality.guidance) { _, text in
                            if text.count > 600 { preferences.personality.guidance = String(text.prefix(600)) }
                        }
                } header: { Text("Personality") } footer: {
                    Text("For example: “Be blunt with me about money,” or “Ask me about the novel I’m writing.”")
                }
                Section("Your pen") {
                    LabeledContent("Thickness") {
                        Slider(value: $preferences.penWidth, in: 1.2...6).frame(maxWidth: 260).accessibilityLabel("Pen thickness")
                    }
                    InkPicker(title: "Ink", selection: $preferences.penInk)
                    Picker("Write with", selection: $preferences.input) { ForEach(WritingInput.allCases) { Text($0.name) } }
                }
                Section("Paper") {
                    Picker("Colour", selection: $preferences.paper) { ForEach(DiaryPaper.allCases) { Text($0.name) } }
                    Picker("Ruling", selection: $preferences.ruling) { ForEach(DiaryRuling.allCases) { Text($0.name) } }
                }
                Section("Memory and privacy") {
                    NavigationLink("What the diary remembers") { MemoryView(model: model) }
                    NavigationLink("What leaves this iPad") { PrivacyView(model: model) }
                    NavigationLink("Connection") { ConnectionView(model: model) }
                }
                Section {
                    Button(isExporting ? "Preparing…" : "Export everything") { export() }.disabled(isExporting)
                    Button("Erase everything", role: .destructive) { asksToErase = true }
                } header: { Text("Your data") } footer: {
                    Text("An export holds every conversation as a PDF and as text, with the original pen strokes.")
                }
            }
            .modifier(QuietForm(title: "Settings"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheet(item: $exported) { ActivityView(file: $0.url) }
        .confirmationDialog("Erase every page?", isPresented: $asksToErase, titleVisibility: .visible) {
            Button("Erase everything", role: .destructive) {
                do { try model.diary.eraseEverything() } catch { failure = "The diary could not be erased." }
            }
        } message: {
            Text("All conversations, replies and memories on this iPad will be gone for good. Settings are kept.")
        }
        .alert(failure ?? "", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {}
    }

    private func export() {
        isExporting = true
        model.diary.flush()
        Task {
            defer { isExporting = false }
            do { exported = ExportedFile(url: try await Exporter.archive(of: model.store, preferences: model.preferences)) }
            catch { failure = "The export could not be made. Check that the iPad has free space." }
        }
    }
}

struct QuietForm: ViewModifier {
    let title: String
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Style.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Style.background, for: .navigationBar)
    }
}

private struct InkPicker: View {
    let title: String
    @Binding var selection: DiaryInk
    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                ForEach(DiaryInk.allCases) { ink in
                    Button { selection = ink } label: {
                        Circle().fill(Color(uiColor: ink.color)).frame(width: 22, height: 22)
                            .padding(5)
                            .overlay(Circle().strokeBorder(Style.control, lineWidth: selection == ink ? 1.2 : 0))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ink.name)
                    .accessibilityAddTraits(selection == ink ? .isSelected : [])
                }
            }
        }
    }
}

/// A line in the diary's own hand.
struct HandSample: View {
    var text = "I have been waiting to hear from you."
    let hand: PenHand.ID
    let ink: DiaryInk
    let paper: DiaryPaper
    var size = 34.0

    var body: some View {
        Canvas { context, canvasSize in
            let area = WritingArea(left: 4, right: canvasSize.width - 4, top: 2, bottom: 10_000)
            let layout = ReplyInk(hand: .named(hand), size: size, penWidth: 1.5, seed: 11).layout(text, first: area, following: area)
            context.withCGContext { cg in
                for line in layout.lines { InkPainter.draw(line, color: ink.color, paper: paper.color, in: cg) }
            }
        }
        .frame(height: size * 1.4)
        .listRowBackground(Color(uiColor: paper.color))
        .accessibilityLabel("Handwriting sample")
    }
}

struct MemoryView: View {
    let model: AppModel
    var isSheet = false
    @State private var waiting: [Memory] = []
    @State private var kept: [Memory] = []
    @State private var asksToClear = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section {
                Toggle("Remember between conversations", isOn: $preferences.remembers)
                if preferences.remembers { Toggle("Ask before remembering a fact", isOn: $preferences.asksBeforeRemembering) }
            } footer: {
                Text(preferences.remembers
                    ? "When you write, the diary may look back at earlier pages that bear on it, and at the facts below. Both are kept only on this iPad."
                    : "The diary knows only the conversation in front of it. Your pages are still kept for you to read.")
            }
            if !waiting.isEmpty {
                Section("May the diary remember these?") {
                    ForEach(waiting) { memory in
                        HStack {
                            Text(memory.text).font(Style.body)
                            Spacer()
                            Button("No") { change { model.store.context.delete(memory) } }.foregroundStyle(Style.control)
                            Button("Yes") { change { memory.approved = true } }.fontWeight(.medium)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Section {
                if kept.isEmpty { Text("Nothing yet.").foregroundStyle(Style.faint) }
                ForEach(kept) { memory in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(memory.text).font(Style.body)
                        Text(memory.createdAt.formatted(date: .long, time: .omitted)).font(.footnote).foregroundStyle(Style.faint)
                    }
                    .swipeActions { Button("Forget", role: .destructive) { change { model.store.context.delete(memory) } } }
                    .contextMenu { Button("Forget", systemImage: "trash", role: .destructive) { change { model.store.context.delete(memory) } } }
                }
            } header: { Text("Remembered") } footer: {
                if !kept.isEmpty { Text("Swipe a memory to forget it.") }
            }
            Section {
                Button("Clear memory", role: .destructive) { asksToClear = true }
            } footer: {
                Text("Forgets every fact above and stops the diary looking back at anything written before now. Your pages are not deleted.")
            }
        }
        .modifier(QuietForm(title: "Memory"))
        .toolbar { if isSheet { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
        .onAppear(perform: reload)
        .confirmationDialog("Clear the diary’s memory?", isPresented: $asksToClear, titleVisibility: .visible) {
            Button("Clear memory", role: .destructive) {
                preferences.memoryHorizon = .now
                waiting = []; kept = []
                do { try model.store.forgetEverything() } catch { failed = true }
                reload()
            }
        }
        .alert("That change could not be saved.", isPresented: $failed) {}
    }

    private func reload() {
        waiting = model.store.memories(approved: false)
        kept = model.store.memories(approved: true)
    }

    private func change(_ action: () -> Void) {
        action()
        do { try model.store.save() } catch { failed = true }
        reload()
    }
}

struct PrivacyView: View {
    let model: AppModel
    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section("Stays on this iPad") {
                Text("Your handwriting, the diary’s replies, everything it remembers, and search. Handwriting is read here first, by Apple’s on-device recognition. Saved pages are encrypted while the iPad is locked.")
            }
            Section("Sent when you ask the diary") {
                Text("The words of your entry and of this conversation; if memory is on, the remembered facts and a few earlier passages that bear on it; the date; and the personality you chose. They go to your diary’s server, which passes them to Anthropic, whose AI writes the reply. The server keeps no copy. Anthropic handles them under its own data policy, which may include keeping them for a limited time.")
                if preferences.remembers { Text("After a reply, the same exchange is sent once more to suggest facts worth remembering.") }
            }
            Section {
                Toggle("Help reading difficult handwriting", isOn: $preferences.allowsReadingHelp)
            } footer: {
                Text("When this iPad cannot read an entry with confidence, an image of that entry’s handwriting is sent the same way to be read. If this is off, the diary asks you what it says.")
            }
            Section("Never") {
                Text("No analytics, no advertising and no tracking. AI account keys are held by the server, never by this app.")
            }
        }
        .font(Style.body)
        .modifier(QuietForm(title: "What leaves this iPad"))
    }
}

struct ConnectionView: View {
    let model: AppModel
    var isSheet = false
    var finished: (() -> Void)?
    @State private var address = ""
    @State private var token = ""
    @State private var status: String?
    @State private var isChecking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextField("Server address", text: $address, prompt: Text("diary.example.com"))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("server-address")
                SecureField("Access token", text: $token, prompt: Text(model.preferences.connection == nil ? "Access token" : "Saved. Type to replace"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("server-token")
            } footer: {
                Text("The diary answers through a small server that you run, so that no AI key is kept on the iPad. The address and token come from setting it up. See the project’s README.")
            }
            Section {
                Button(isChecking ? "Checking…" : "Connect") { connect() }
                    .disabled(isChecking || address.isEmpty || (token.isEmpty && model.preferences.connection == nil))
                if model.preferences.connection != nil {
                    Button("Disconnect", role: .destructive) { model.preferences.disconnect(); token = ""; status = "Disconnected." }
                }
            } footer: {
                if let status { Text(status).foregroundStyle(Style.text).accessibilityIdentifier("connection-status") }
            }
        }
        .modifier(QuietForm(title: "Connection"))
        .toolbar { if isSheet { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
        .onAppear { address = model.preferences.serverAddress }
    }

    private func connect() {
        let secret = token.isEmpty ? model.preferences.connection?.token ?? "" : token
        guard let connection = Connection(address: address, token: secret) else {
            status = "That address cannot be used. It must begin with https, unless the server is on your own network."
            return
        }
        isChecking = true
        status = nil
        Task {
            defer { isChecking = false }
            do {
                try await DiaryService(connection: connection).check()
                try model.preferences.connect(connection)
                token = ""
                address = connection.url.absoluteString
                status = "Connected. The diary is listening."
                if model.diary.notice?.action == .connect { model.diary.notice = nil }
                finished?()
            } catch let error as ServiceError {
                status = switch error {
                case .offline: "There is no internet connection."
                case .wrongToken: "The server is there, but it did not accept this token."
                case .providerCredentials: "The server accepted you, but its own AI credentials or model setting do not work."
                case .busy: "The server is busy. Try again in a minute."
                default: "No diary answered at that address."
                }
            } catch {
                status = "The access token could not be saved on this iPad."
            }
        }
    }
}
