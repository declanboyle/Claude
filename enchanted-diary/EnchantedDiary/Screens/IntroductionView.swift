import DiaryCore
import SwiftUI

/// Four short pages, written by the diary itself.
struct IntroductionView: View {
    let model: AppModel
    @State private var step = 0
    @State private var connecting = false

    private static let steps: [(ink: String, plain: String)] = [
        ("Write to me as you would in any book.", "Use Apple Pencil, or a finger if you have none. Undo and the eraser wait at the top of the page, and step aside while you write."),
        ("When you want an answer, ask.", "Nothing is read until you tap “Ask the diary”. Take as long as you like."),
        ("I will write back, here, beneath your words.", "Tap the page to have a reply finished at once. When a page is full, the diary turns to the next."),
        ("I remember what you let me.", "The diary can look back at earlier pages, and asks before keeping a fact about you. You can read, delete or switch off its memory in Settings. Your pages stay on this iPad; the words you ask about are sent to an AI, which writes the replies."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack {
                Spacer()
                Button { finish() } label: { Text("Skip").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
            }
            Spacer()
            WrittenOut(text: Self.steps[step].ink).id(step)
            Text(Self.steps[step].plain).font(.system(.title3, design: .serif)).foregroundStyle(Style.control)
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            Spacer()
            HStack(spacing: 14) {
                Text("\(step + 1) of \(Self.steps.count)").font(.footnote).foregroundStyle(Style.faint)
                Spacer()
                if step < Self.steps.count - 1 {
                    Button("Continue") { step += 1 }.buttonStyle(.quiet)
                } else {
                    if model.preferences.connection == nil {
                        Button("Connect the diary") { connecting = true }.buttonStyle(.quiet)
                    }
                    Button("Begin writing") { finish() }.buttonStyle(.quiet)
                }
            }
        }
        .frame(maxWidth: 620)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: DiaryPaper.ivory.color))
        .sheet(isPresented: $connecting) {
            NavigationStack { ConnectionView(model: model, isSheet: true) { connecting = false } }
        }
    }

    private func finish() { model.preferences.hasSeenIntroduction = true }
}

/// Text that writes itself, in the diary's hand.
private struct WrittenOut: View {
    let text: String

    var body: some View {
        GeometryReader { proxy in
            let area = WritingArea(left: 4, right: proxy.size.width - 4, top: 0, bottom: 10_000)
            MovingPen(layout: ReplyInk(hand: .named(.correspondent), size: 58, penWidth: 2.3, seed: 5).layout(text, first: area, following: area))
        }
        .frame(height: 150)
        .accessibilityElement()
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Redraws only while there is something left to write.
private struct MovingPen: View {
    let layout: ReplyLayout
    @State private var began = Date.now
    @State private var isFinished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isStill = isFinished || reduceMotion
        TimelineView(.animation(paused: isStill)) { timeline in
            Canvas { context, _ in
                let time = isStill ? .infinity : timeline.date.timeIntervalSince(began) - 0.4
                context.withCGContext { cg in
                    for line in layout.lines { InkPainter.draw(line, until: time, color: DiaryInk.blueBlack.color, paper: DiaryPaper.ivory.color, in: cg) }
                }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(layout.duration + 0.5))
            isFinished = true
        }
    }
}
