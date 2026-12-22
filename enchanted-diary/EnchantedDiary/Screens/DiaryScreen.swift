import DiaryCore
import PencilKit
import SwiftUI

/// The page, and the few controls that keep out of its way.
struct DiaryScreen: View {
    let model: AppModel
    @State private var exported: ExportedFile?
    @State private var exportFailed = false
    private var diary: DiaryController { model.diary }

    var body: some View {
        PageView(model: model)
            .ignoresSafeArea()
            .overlay(alignment: .top) { topControls.modifier(Fades(hidden: diary.isWriterBusy)) }
            .overlay(alignment: .bottom) { bottomControls.modifier(Fades(hidden: diary.isWriterBusy)) }
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .sheet(item: Bindable(diary).doubt) { CorrectionView(doubt: $0, diary: diary) }
            .sheet(item: $exported) { ActivityView(file: $0.url) }
            .alert("The conversation could not be exported.", isPresented: $exportFailed) {}
    }

    private var topControls: some View {
        HStack(spacing: 2) {
            icon("books.vertical", "Library") { diary.flush(); model.showsLibrary = true }
            icon("square.and.pencil", "New conversation") { diary.startConversation() }
            Spacer()
            icon("arrow.uturn.backward", "Undo") { diary.undo() }.disabled(!diary.canUndo)
            icon("arrow.uturn.forward", "Redo") { diary.redo() }.disabled(!diary.canRedo)
            icon(diary.isErasing ? "eraser.fill" : "eraser", "Eraser") { diary.isErasing.toggle() }
                .accessibilityAddTraits(diary.isErasing ? .isSelected : [])
            Menu {
                Button("What the diary read", systemImage: "text.alignleft") { model.panel = .transcript }
                Button("Export this conversation", systemImage: "square.and.arrow.up") { export() }
                Button("Settings", systemImage: "gearshape") { model.panel = .settings }
            } label: { Self.symbol("ellipsis") }
                .accessibilityLabel("More")
        }
        .padding(.horizontal, 14).padding(.top, 6)
    }

    private var bottomControls: some View {
        ZStack(alignment: .bottom) {
            pageNavigation
            HStack {
                Spacer()
                if diary.canAsk {
                    Button("Ask the diary") { diary.ask() }.buttonStyle(.quiet).transition(.opacity)
                }
            }
        }
        .overlay(alignment: .bottom) { noticeLine.padding(.bottom, 52) }
        .animation(.easeOut(duration: 0.25), value: diary.canAsk)
        .animation(.easeOut(duration: 0.25), value: diary.notice)
        .padding(.horizontal, 22).padding(.bottom, 12)
    }

    @ViewBuilder private var pageNavigation: some View {
        if diary.pageCount > 1 || !diary.pageIsBlank {
            HStack(spacing: 4) {
                icon("chevron.left", "Previous page") { diary.turnBack() }.disabled(diary.pageIndex == 0)
                Text("\(diary.pageIndex + 1)").font(.system(.footnote, design: .serif)).monospacedDigit()
                    .foregroundStyle(Style.control)
                    .accessibilityLabel("Page \(diary.pageIndex + 1) of \(diary.pageCount)")
                    .accessibilityIdentifier("page-number")
                icon(diary.pageIndex + 1 < diary.pageCount ? "chevron.right" : "plus",
                     diary.pageIndex + 1 < diary.pageCount ? "Next page" : "New page") { diary.turnForward() }
                    .disabled(!diary.canTurnForward)
            }
            // In landscape the page runs on beneath these.
            .background(Capsule().fill(Color(uiColor: model.preferences.paper.color).opacity(0.9)))
        }
    }

    @ViewBuilder private var noticeLine: some View {
        if let notice = diary.notice, diary.phase == .idle {
            HStack(spacing: 14) {
                Text(notice.text).font(.system(.callout, design: .serif)).foregroundStyle(Style.control)
                    .accessibilityIdentifier("notice")
                if let action = notice.action {
                    Button { perform(action) } label: {
                        Text(title(of: action)).font(.system(.callout, design: .serif).weight(.medium))
                            .foregroundStyle(Style.text)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 20)
            .background(Capsule().fill(Style.raised.opacity(0.92)))
            .transition(.opacity)
        }
    }

    private func title(of action: DiaryController.Notice.Action) -> String {
        switch action { case .askAgain: "Ask again"; case .connect: "Connect"; case .save: "Try again"; case .review: "Review" }
    }

    private func perform(_ action: DiaryController.Notice.Action) {
        switch action {
        case .askAgain: diary.askAgain()
        case .connect: model.panel = .connection
        case .save: diary.trySavingAgain()
        case .review: diary.notice = nil; model.panel = .memory
        }
    }

    private func export() {
        diary.flush()
        do { exported = ExportedFile(url: try Exporter.pdf(of: diary.conversation, preferences: model.preferences)) } catch { exportFailed = true }
    }

    private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Self.symbol(name).accessibilityHidden(true) }.accessibilityLabel(label).buttonStyle(FaintWhenDisabled())
    }

    private static func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 17, weight: .light)).foregroundStyle(Style.control)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

private struct FaintWhenDisabled: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!isEnabled ? 0.3 : configuration.isPressed ? 0.4 : 1)
    }
}

private struct Fades: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1)
            // A resting palm must not press what it cannot see.
            .allowsHitTesting(!hidden)
            .animation(.easeOut(duration: hidden ? 0.15 : 0.4), value: hidden)
    }
}

/// Hosts the UIKit page. Reads every setting it applies, so changes take effect at once.
private struct PageView: UIViewRepresentable {
    let model: AppModel

    func makeUIView(context: Context) -> PageCanvas {
        let canvas = PageCanvas()
        configure(canvas)
        model.diary.attach(canvas)
        return canvas
    }

    func updateUIView(_ canvas: PageCanvas, context: Context) { configure(canvas) }

    private func configure(_ canvas: PageCanvas) {
        canvas.apply(paper: model.preferences.paper, ruling: model.preferences.ruling)
        canvas.apply(tool: model.diary.tool, fingersWrite: model.preferences.fingersWrite)
    }
}

/// Shown when the diary is not sure what was written.
struct CorrectionView: View {
    let doubt: DiaryController.Doubt
    let diary: DiaryController
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                if let image = doubt.image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 200)
                        .blendMode(.multiply)
                        .accessibilityLabel("Your handwriting")
                }
                Text(doubt.reading.text.isEmpty ? "The diary could not make this out. What does it say?" : "Is this what you wrote?")
                    .font(Style.body).foregroundStyle(Style.control)
                TextEditor(text: $text)
                    .font(.system(.title3, design: .serif))
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Style.raised))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Style.divider))
                    .accessibilityIdentifier("correction")
                Text("Your handwriting stays on the page as it is.").font(.footnote).foregroundStyle(Style.faint)
            }
            .padding(24)
            .background(Style.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Keep writing") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ask the diary") { diary.resolve(doubt, as: text) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .toolbarBackground(Style.background, for: .navigationBar)
        }
        .onAppear { text = doubt.reading.text }
    }
}
