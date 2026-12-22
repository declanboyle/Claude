import DiaryCore
import SwiftUI

@main
struct EnchantedDiaryApp: App {
    @State private var launch = Launch()

    var body: some Scene {
        WindowGroup {
            Group {
                switch launch.state {
                case .open(let model): RootView(model: model)
                case .failed(let reason): StorageFailureView(reason: reason) { launch.open() }
                }
            }
            .preferredColorScheme(.light)
            .tint(Style.control)
        }
    }
}

/// Opens storage. If that fails, nothing is deleted or replaced: the writer is told, and can try again.
@MainActor @Observable
final class Launch {
    enum State { case open(AppModel), failed(String) }
    private(set) var state = State.failed("")

    init() {
        #if DEBUG
        TestSupport.prepare()
        #endif
        open()
    }

    func open() {
        do {
            let model = AppModel(store: try DiaryStore(), preferences: Preferences())
            #if DEBUG
            TestSupport.configure(model)
            #endif
            state = .open(model)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

@MainActor @Observable
final class AppModel {
    enum Panel: String, Identifiable { case settings, connection, memory, transcript; var id: Self { self } }

    let store: DiaryStore
    let preferences: Preferences
    let diary: DiaryController
    var showsLibrary = false
    var panel: Panel?

    init(store: DiaryStore, preferences: Preferences) {
        self.store = store
        self.preferences = preferences
        diary = DiaryController(store: store, preferences: preferences)
    }
}

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if !model.preferences.hasSeenIntroduction {
                IntroductionView(model: model).transition(.opacity)
            } else if model.showsLibrary {
                LibraryView(model: model).transition(.opacity)
            } else {
                DiaryScreen(model: model).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.showsLibrary)
        .animation(.easeInOut(duration: 0.4), value: model.preferences.hasSeenIntroduction)
        .sheet(item: Bindable(model).panel) { panel in
            switch panel {
            case .settings: SettingsView(model: model)
            case .connection: NavigationStack { ConnectionView(model: model, isSheet: true) }
            case .memory: NavigationStack { MemoryView(model: model, isSheet: true) }
            case .transcript: TranscriptView(model: model)
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.diary.appWillLeave() } }
    }
}

struct StorageFailureView: View {
    let reason: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Text("The diary could not be opened").font(Style.title)
            Text("Your pages have not been changed. This can happen when the iPad is out of space or has just restarted.")
                .multilineTextAlignment(.center).foregroundStyle(Style.control)
            Text(reason).font(.footnote).foregroundStyle(Style.faint).multilineTextAlignment(.center)
            Button("Try again", action: retry).buttonStyle(.quiet)
        }
        .frame(maxWidth: 420).padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Style.background)
    }
}

/// The few colours and type choices shared by everything around the page.
enum Style {
    static let background = Color(uiColor: UIColor(hex: 0xF5F2EB))
    static let raised = Color(uiColor: UIColor(hex: 0xFCFAF5))
    static let text = Color(uiColor: UIColor(hex: 0x2B2926))
    static let control = Color(uiColor: UIColor(hex: 0x6B665E))
    static let faint = Color(uiColor: UIColor(hex: 0x7D786F))
    static let divider = Color(uiColor: UIColor(hex: 0xDFDAD0))
    static let title = Font.system(.title2, design: .serif)
    static let body = Font.system(.body, design: .serif)
}

struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.callout, design: .serif))
            .foregroundStyle(Style.text.opacity(isEnabled ? 0.85 : 0.35))
            .padding(.horizontal, 18).frame(minHeight: 44)
            .background(Capsule().fill(Style.raised.opacity(0.7)))
            .overlay(Capsule().strokeBorder(Style.control.opacity(0.35), lineWidth: 0.8))
            // A little beyond the outline: a near miss would otherwise leave a mark on the page.
            .contentShape(Rectangle().inset(by: -7))
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
extension ButtonStyle where Self == QuietButtonStyle { static var quiet: QuietButtonStyle { QuietButtonStyle() } }

#if DEBUG
/// Lets UI tests start from a known state. Not compiled into release builds.
@MainActor
enum TestSupport {
    static func prepare() {
        guard ProcessInfo.processInfo.arguments.contains("-test-reset") else { return }
        try? FileManager.default.removeItem(at: DiaryStore.folder)
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        try? Keychain.setToken(nil)
    }
    static func configure(_ model: AppModel) {
        guard ProcessInfo.processInfo.arguments.contains("-test-connected"), model.preferences.connection == nil,
              let connection = Connection(address: "http://127.0.0.1:8787", token: "ui-test-token-ui-test-token") else { return }
        model.preferences.hasSeenIntroduction = true
        do { try model.preferences.connect(connection) } catch { fatalError("keychain: \(error)") }
    }
}
#endif
