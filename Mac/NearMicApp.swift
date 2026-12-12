import SwiftUI
import CoreImage.CIFilterBuiltins
import ServiceManagement

final class Desktop: ObservableObject {
    @Published var state = Status()
    @Published var managing = false
    @Published var history = Array(repeating: 0.0, count: 25)
    let receiver = Receiver()
    init() {
        receiver.update = { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.state.activeDevice?.id != status.activeDevice?.id {
                    self.history = Array(repeating: 0, count: 25)
                }
                self.state = status
            }
        }
        receiver.meter = { [weak self] value in
            DispatchQueue.main.async {
                guard let self else { return }
                self.history = Array(self.history.dropFirst()) + [value]
            }
        }
        Transport.queue.async { [receiver] in receiver.start() }
    }
    func toggle() { Transport.queue.async { [receiver] in receiver.toggle() } }
    func forget(_ device: PairedDevice) { Transport.queue.async { [receiver] in receiver.forget(device.id) } }
    func select(_ device: PairedDevice) { Transport.queue.async { [receiver] in receiver.select(device.id) } }
    func setFallback(_ on: Bool) { Transport.queue.async { [receiver] in receiver.setFallback(on) } }
    func pair() {
        managing = true
        Transport.queue.async { [receiver] in receiver.beginPairing() }
    }
    func cancelPairing() { Transport.queue.async { [receiver] in receiver.cancelAdditionalPairing() } }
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
        if !state.paired { return "Pair an iPhone or iPad" }
        if !state.available { return "Mac input unavailable" }
        if !state.connected { return state.devices.contains(where: { $0.connected }) ? "Choose a microphone" : "Waiting for a device" }
        if state.muted { return "Muted on Mac" }
        if state.peer == .muted { return "Muted on device" }
        return state.live ? "Microphone live" : "Waiting for microphone"
    }

    var body: some Scene {
        Window("NearMic", id: "main") { DesktopView(model: model) }
            .windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
        MenuBarExtra {
            Text(menuStatus)
            Divider()
            ForEach(model.state.devices) { device in
                Button {
                    model.select(device)
                } label: {
                    if device.selected {
                        Label(device.name, systemImage: "checkmark")
                    } else {
                        Text(device.name + " · " + device.summary)
                    }
                }
                .disabled(!device.connected)
            }
            if model.state.paired {
                Button("Pair Another Device…") {
                    openWindow(id: "main")
                    NSApp.activate()
                    model.pair()
                }
                Divider()
            }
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
    @State private var forgetting: PairedDevice?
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
                             toggle: model.toggle, manage: { model.managing = true })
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
        .onChange(of: state.paired) { _, _ in model.managing = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !state.available { inputInstalled = Self.hasInput() }
        }
        .sheet(isPresented: $model.managing, onDismiss: model.cancelPairing) {
            if state.paired && state.pairing { pairingSheet } else { settings }
        }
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

    private var pairingSheet: some View {
        VStack(spacing: 14) {
            Text("Add a microphone").font(.title2.bold())
            Text("Scan with NearMic on your iPhone or iPad.")
                .foregroundStyle(.secondary)
            if let code = state.code {
                QRCode(code: code)
            } else if state.problem != nil {
                Text("Check Local Network access and try again.").frame(height: 253)
            } else {
                ProgressView().frame(height: 253)
            }
            Button("Cancel", action: model.cancelPairing).keyboardShortcut(.cancelAction)
        }
        .padding(20).frame(width: 346)
        .background(theme.base).foregroundStyle(theme.ink).preferredColorScheme(theme.scheme)
    }

    private func deviceRow(_ device: PairedDevice) -> some View {
        HStack(spacing: 10) {
            Button {
                model.select(device)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: device.isPad ? "ipad" : "iphone")
                        .font(.system(size: 18)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name).fontWeight(.medium).lineLimit(1)
                        Text(device.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if device.selected {
                        Image(systemName: "checkmark").foregroundStyle(theme.face)
                    } else if device.connected {
                        Text("Use").foregroundStyle(theme.face)
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!device.connected)
            .accessibilityLabel(device.name + ", " + device.summary)
            Button("Forget…", role: .destructive) { forgetting = device }
                .accessibilityLabel("Forget " + device.name)
        }.frame(height: 46)
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button("Done") { model.managing = false }.keyboardShortcut(.cancelAction)
            }.padding(.bottom, 12)
            if state.paired {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(state.devices) { device in deviceRow(device) }
                    }
                }.frame(height: CGFloat(min(2, state.devices.count)) * 46)
                Button(action: model.pair) {
                    Label("Pair Another Device", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }.padding(.vertical, 8)
                if state.devices.count > 1 {
                    Toggle(isOn: Binding(get: { state.fallback }, set: model.setFallback)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Automatic fallback").fontWeight(.medium)
                            Text("Use another ready mic if this one disconnects.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.switch).controlSize(.small).padding(.vertical, 8)
                }
            } else {
                Button("New Pairing Code") { model.retry(); model.managing = false }.padding(.vertical, 10)
            }
            Divider().padding(.vertical, 10)
            PalettePicker(theme: $theme).padding(.vertical, 6)
            Divider().padding(.vertical, 10)
            HStack {
                Text("Open at Login").fontWeight(.medium)
                Spacer()
                Toggle("Open at Login", isOn: loginBinding)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.frame(height: 32)
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .frame(width: 348)
        .background(theme.base)
        .foregroundStyle(theme.ink).tint(theme.face).preferredColorScheme(theme.scheme)
        .onAppear { login = SMAppService.mainApp.status == .enabled }
        .alert("Forget \(forgetting?.name ?? "device")?", isPresented: Binding(
            get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }
        ), presenting: forgetting) { device in
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) { model.forget(device) }
        } message: { _ in Text("Both devices will forget this pairing when online. Other pairings stay saved.") }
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
                Text("Pair a microphone").font(.system(size: 28, weight: .semibold, design: .rounded))
                Text("Scan this code with NearMic on your iPhone or iPad.")
                    .font(.system(size: 16)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(width: 265).padding(.top, 8)
                QRCode(code: code).padding(.vertical, 20)
                Label("Keep this code private", systemImage: "lock.fill")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Link("Get the iPhone and iPad app", destination: URL(string: "https://github.com/saphitv/nearmic/blob/main/docs/guide.md#iphone")!)
                    .font(.callout).padding(.top, 10)
            } else { ProgressView() }
            Spacer()
            Button("Settings") { model.managing = true }.buttonStyle(.plain).foregroundStyle(theme.face)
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
