import SwiftUI
import CoreImage.CIFilterBuiltins
import ServiceManagement

final class Desktop: ObservableObject {
    @Published var state = Status()
    @Published var history = Array(repeating: 0.0, count: 25)
    let receiver = Receiver()
    init() {
        receiver.update = { [weak self] status in DispatchQueue.main.async { self?.state = status } }
        receiver.meter = { [weak self] value in
            DispatchQueue.main.async {
                guard let self else { return }
                self.history = Array(self.history.dropFirst()) + [value]
            }
        }
        Transport.queue.async { [receiver] in receiver.start() }
    }
    func toggle() { Transport.queue.async { [receiver] in receiver.toggle() } }
    func forget() { Transport.queue.async { [receiver] in receiver.forget() } }
    func retry() { Transport.queue.async { [receiver] in receiver.listen() } }
}

@main
struct NearMicApp: App {
    @StateObject var model = Desktop()
    @Environment(\.openWindow) var openWindow

    private static let menuIcon: NSImage = {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.size = NSSize(width: 22, height: 22)
        return icon
    }()

    private var menuStatus: String {
        let state = model.state
        if state.problem != nil { return "Check NearMic settings" }
        if !state.paired { return "Pair your iPhone" }
        if !state.available { return "Mac input unavailable" }
        if !state.connected { return "Waiting for iPhone" }
        if state.muted { return "Muted on Mac" }
        if state.peer == .muted { return "Muted on iPhone" }
        return state.live ? "Microphone live" : "Waiting for microphone"
    }

    var body: some Scene {
        Window("NearMic", id: "main") { DesktopView(model: model) }
            .windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
        MenuBarExtra {
            Text(menuStatus)
            Divider()
            Button("Open NearMic") {
                openWindow(id: "main")
                NSApp.activate()
            }
            if model.state.paired { Button(model.state.muted ? "Unmute" : "Mute", action: model.toggle) }
            Divider()
            Button("Quit NearMic") { NSApp.terminate(nil) }
        } label: {
            Image(nsImage: Self.menuIcon)
                .renderingMode(.original)
                .accessibilityLabel("NearMic")
        }
    }
}

struct DesktopView: View {
    @ObservedObject var model: Desktop
    @AppStorage("orbitTheme") private var theme = OrbitTheme.glacier
    @State private var managing = false
    @State private var forget = false
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var settingsError = false
    @State private var inputInstalled = Self.hasInput()
    private static func hasInput() -> Bool {
        FileManager.default.fileExists(atPath: "/Library/Audio/Plug-Ins/HAL/NearMic.driver/Contents/MacOS/NearMic")
    }
    @State private var loginError = false
    private var state: Status { model.state }

    var body: some View {
        ZStack {
            OrbitBackdrop(theme: theme, live: state.live)
            if state.paired && state.available && state.problem == nil {
                LiveControls(state: state, history: model.history, theme: theme,
                             toggle: model.toggle, manage: { managing = true })
                    .overlay(alignment: .top) {
                        Text("NearMic")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .tracking(-0.45).padding(.top, 9)
                            .allowsHitTesting(false)
                    }
            } else {
                setup
            }
        }
        .frame(width: 390, height: state.paired && state.available ? 410 : 480)
        .foregroundStyle(theme.ink)
        .tint(theme.face)
        .preferredColorScheme(theme.scheme)
        .onChange(of: state.paired) { _, _ in managing = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !state.available { inputInstalled = Self.hasInput() }
        }
        .sheet(isPresented: $managing) { settings }
        .alert("Couldn’t open the input installer", isPresented: $settingsError) {
            Button("OK") {}
        }
    }

    private var loginBinding: Binding<Bool> {
        Binding(get: { login }, set: { value in
            do {
                if value { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                login = SMAppService.mainApp.status == .enabled
                if value && !login { loginError = true }
            } catch { loginError = true }
        })
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button("Done") { managing = false }.keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, 22)
            PalettePicker(theme: $theme).padding(.bottom, 16)
            Divider()
            HStack {
                Text("Open at Login").fontWeight(.medium)
                Spacer()
                Toggle("Open at Login", isOn: loginBinding)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.frame(height: 54)
            Divider()
            HStack(spacing: 9) {
                if state.paired {
                    Image(systemName: "iphone").font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iPhone").fontWeight(.medium)
                        Text(state.connected ? "Connected" : "Offline").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Forget…", role: .destructive) { forget = true }
                        .accessibilityLabel("Forget iPhone")
                } else {
                    Text("Pairing").fontWeight(.medium)
                    Spacer()
                    Button("New Code") { model.retry(); managing = false }
                }
            }.frame(height: 54).padding(.top, 4)
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
        .frame(width: 346)
        .background(theme.base)
        .foregroundStyle(theme.ink).tint(theme.face).preferredColorScheme(theme.scheme)
        .onAppear { login = SMAppService.mainApp.status == .enabled }
        .alert("Forget iPhone?", isPresented: $forget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) { model.forget() }
        } message: { Text("This Mac will disconnect and be removed from the iPhone when both apps are online. Other Macs stay connected.") }
        .alert("Check Login Items", isPresented: $loginError) {
            Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow NearMic in Login Items to start it when you sign in.") }
    }

    private var setup: some View {
        VStack(spacing: 0) {
            Spacer()
            if let problem = state.problem {
                Text(problem).multilineTextAlignment(.center).padding()
                Button("Retry", action: model.retry)
            } else if !state.available {
                Image(systemName: inputInstalled ? "restart" : "mic.badge.plus").font(.system(size: 55))
                    .foregroundStyle(theme.label).frame(width: 110, height: 110).background(theme.face, in: Circle())
                Text(inputInstalled ? "Restart your Mac" : "Add your microphone").font(.system(size: 26, weight: .semibold)).padding(.top, 24)
                Text(inputInstalled
                     ? "The NearMic input is installed. Restart your Mac and reopen NearMic to finish setup."
                     : "Install the NearMic input once, then restart your Mac and reopen NearMic.")
                    .font(.system(size: 16)).lineSpacing(4).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.top, 10).padding(.bottom, 28)
                Button {
                    guard let url = Bundle.main.url(forResource: "NearMicInput", withExtension: "pkg"),
                        NSWorkspace.shared.open(url) else { settingsError = true; return }
                } label: { Label(inputInstalled ? "Reinstall input" : "Install input", systemImage: "arrow.down.circle")
                    .font(.headline).foregroundStyle(theme.label)
                    .frame(width: 210, height: 44).background(theme.face, in: Capsule())
                    .opacity(inputInstalled ? 0.75 : 1) }.buttonStyle(.plain)
            } else if let code = state.code {
                Text("Pair your iPhone").font(.system(size: 28, weight: .semibold, design: .rounded))
                Text("Open NearMic on your iPhone and scan this code.")
                    .font(.system(size: 16)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(width: 265).padding(.top, 8)
                QRCode(code: code).padding(.vertical, 20)
                Label("Keep this code private", systemImage: "lock.fill")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Link("Get the iPhone app", destination: URL(string: "https://github.com/saphitv/nearmic/blob/main/docs/guide.md#iphone")!)
                    .font(.callout).padding(.top, 10)
            } else { ProgressView() }
            Spacer()
            Button("Settings") { managing = true }.buttonStyle(.plain).foregroundStyle(theme.face)
        }.padding(24)
    }

}

struct QRCode: View {
    let code: String
    var image: CIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
    }
    var body: some View {
        if let output = image, let cg = CIContext().createCGImage(output, from: output.extent) {
            Image(decorative: cg, scale: 1).interpolation(.none).resizable().frame(width: 205, height: 205)
                .padding(24).background(.white, in: RoundedRectangle(cornerRadius: 24))
                .accessibilityLabel("Pairing code")
        }
    }
}
