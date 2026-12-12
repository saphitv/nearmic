import SwiftUI
import AVFoundation

final class Mobile: ObservableObject {
    @Published var state = Status()
    @Published var loaded = false
    @Published var history = Array(repeating: 0.0, count: 25)
    let sender = Sender(isPad: UIDevice.current.userInterfaceIdiom == .pad)
    init() {
        sender.update = { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.state = status
                self.loaded = true
                SessionActivity.shared.refresh(status, sender: self.sender)
            }
        }
        sender.meter = { [weak self] value in
            DispatchQueue.main.async {
                guard let self else { return }
                self.history = Array(self.history.dropFirst()) + [value]
            }
        }
        Transport.queue.async { [sender] in sender.start() }
    }
    func scan(_ invitation: Invitation) { Transport.queue.async { [sender] in sender.scan(invitation) } }
    func toggle() { Transport.queue.async { [sender] in sender.toggle() } }
    func soundPreferenceChanged() { Transport.queue.async { [sender] in sender.soundPreferenceChanged() } }
    func forget(_ mac: PairedMac) { Transport.queue.async { [sender] in sender.forget(mac.id) } }
    func resetScanner() { Transport.queue.async { [sender] in sender.resetScanner() } }
    func resume() { Transport.queue.async { [sender] in sender.resume() } }
}

@main
struct NearMicApp: App {
    @StateObject private var model = Mobile()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup {
            PhoneView(model: model)
                .onChange(of: phase) { _, value in if value == .active {
                    model.resume()
                    SessionActivity.shared.refresh(model.state, sender: model.sender)
                } }
        }
    }
}

struct PhoneView: View {
    @ObservedObject var model: Mobile
    @AppStorage("orbitTheme") private var theme = OrbitTheme.glacier
    @AppStorage("muteHaptics") private var haptics = true
    @AppStorage("showSession") private var showSession = true
    @AppStorage("muteSounds") private var sounds = false
    @State private var managing = false
    @State private var forgetting: PairedMac?
    @State private var adding = false
    @State private var cameraUnavailable = AVCaptureDevice.default(for: .video) == nil
    @Environment(\.scenePhase) var phase
    private var state: Status { model.state }
    func settings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    var body: some View {
        ZStack {
            OrbitBackdrop(theme: theme, live: state.live)
            if !model.loaded || state.pairing {
                ProgressView(state.pairing ? "Pairing with Mac…" : "Opening…")
            } else if state.paired && !adding {
                LiveControls(state: state, history: model.history, theme: theme,
                             toggle: model.toggle, manage: { managing = true })
                    .frame(maxHeight: 780)
                    .overlay(alignment: .top) {
                        if let problem = state.problem {
                            VStack(spacing: 8) {
                                Text(problem).multilineTextAlignment(.center)
                                if AVAudioApplication.shared.recordPermission == .denied {
                                    Button("Open Settings", systemImage: "arrow.up.forward.app", action: settings)
                                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                                } else {
                                    Button("Retry", action: model.resume)
                                }
                            }
                            .padding()
                        }
                    }
            } else {
                VStack(spacing: 0) {
                    if adding {
                        Button("Cancel") { adding = false; model.resetScanner() }
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 14)
                    }
                    Spacer()
                    scanner
                    Spacer()
                }.padding(.horizontal, 26)
                .frame(maxWidth: 540)
            }
        }
        .tint(theme.face).foregroundStyle(theme.ink)
        .preferredColorScheme(theme.scheme)
        .sensoryFeedback(trigger: state.muted) { _, muted in
            guard haptics else { return nil }
            return muted ? .impact(weight: .medium) : .selection
        }
        .onChange(of: showSession) { _, _ in
            SessionActivity.shared.refresh(state, sender: model.sender)
        }
        .onChange(of: sounds) { _, _ in model.soundPreferenceChanged() }
        .sheet(isPresented: $managing) {
            controls
                .presentationDetents([.height(557 + CGFloat(min(3, state.macs.count) - 1) * 60), .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(theme.base)
                .preferredColorScheme(theme.scheme)
        }
        .onChange(of: state.paired) { _, paired in
            if !paired { managing = false }
        }
        .onChange(of: phase) { _, value in
            if value == .active && cameraUnavailable && AVCaptureDevice.default(for: .video) != nil { cameraUnavailable = false }
        }
        .onChange(of: state.pairing) { wasPairing, pairing in
            if wasPairing && !pairing && state.scanIssue == nil { adding = false }
        }
    }

    private var scanner: some View {
        VStack(spacing: 0) {
            Text(adding ? "Add another Mac" : "Pair your Mac").font(.system(size: 34, weight: .bold, design: .rounded)).tracking(-1)
            Text("Open NearMic on your Mac and point the camera at its QR code.")
                .font(.body).lineSpacing(3).foregroundStyle(theme.ink.opacity(0.76))
                .multilineTextAlignment(.center).frame(maxWidth: 310).padding(.top, 10)
            Group {
                if cameraUnavailable {
                    VStack(spacing: 16) {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 58)).foregroundStyle(theme.face)
                        #if targetEnvironment(simulator)
                        Text("Use an iPhone or iPad").font(.headline).foregroundStyle(theme.ink)
                        Text("The simulator has no camera.")
                            .font(.subheadline).foregroundStyle(theme.ink.opacity(0.75))
                        #else
                        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                            Text("Camera access required").font(.headline).foregroundStyle(theme.ink)
                            Button("Open Settings", systemImage: "arrow.up.forward.app", action: settings)
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        } else {
                            Text("Camera unavailable").font(.headline).foregroundStyle(theme.ink)
                            Button("Retry") { cameraUnavailable = false }.foregroundStyle(theme.face)
                        }
                        #endif
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.scanIssue != nil || (!state.paired && state.problem != nil) {
                    Button("Scan again") { model.resetScanner(); model.resume() }.foregroundStyle(theme.face)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Scanner(found: model.scan) { cameraUnavailable = true }
                        .overlay { Image(systemName: "viewfinder").resizable().foregroundStyle(.white)
                            .fontWeight(.ultraLight).padding(28) }
                        .accessibilityLabel("Scan the pairing QR code")
                }
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 320)
            .background(theme.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 32))
            .clipShape(RoundedRectangle(cornerRadius: 32)).padding(.vertical, 28)
            if let error = state.scanIssue ?? state.problem {
                Text(error).font(.callout).multilineTextAlignment(.center)
            } else {
                Label("One scan. Then it connects automatically.", systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(theme.ink.opacity(0.76))
            }
        }
    }

    private var controls: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("Macs").font(.title2.bold())
                    Spacer()
                    Button("Done") { managing = false }.fontWeight(.semibold)
                }
                ForEach(state.macs) { mac in
                    HStack(spacing: 12) {
                        Image(systemName: "desktopcomputer").font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mac.name).font(.headline)
                            Text(mac.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Forget") { forgetting = mac }
                            .font(.subheadline).frame(minHeight: 44)
                            .accessibilityLabel("Forget " + mac.name)
                    }
                }
                Button {
                    model.resetScanner()
                    managing = false
                    adding = true
                } label: {
                    Label("Add Mac", systemImage: "qrcode.viewfinder")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.ink.opacity(0.09), in: Capsule())
                }
                Divider()
                PalettePicker(theme: $theme)
                Divider()
                VStack(spacing: 5) {
                    Toggle(isOn: $showSession) {
                        Label("Live Activity", systemImage: "rectangle.inset.filled")
                    }.frame(minHeight: 44)
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        Toggle(isOn: $haptics) {
                            Label("Haptic Feedback", systemImage: "iphone.radiowaves.left.and.right")
                        }.frame(minHeight: 44)
                    }
                    Toggle(isOn: $sounds) {
                        Label("Mute & Unmute Sounds", systemImage: "speaker.wave.2")
                    }.frame(minHeight: 44)
                }
                .font(.body.weight(.medium))
                .tint(theme == .graphite ? Color.gray : theme == .pearl ? theme.face : theme.edge)
                Divider()
                Button(action: settings) {
                    HStack(spacing: 12) {
                        Image(systemName: "hand.raised").font(.body)
                        Text("App Permissions").fontWeight(.medium)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens NearMic permissions in iOS Settings.")
            }
            .padding(.horizontal, 24).padding(.top, 29).padding(.bottom, 10)
        }
        .foregroundStyle(theme.ink).tint(theme.face)
        .alert("Forget \(forgetting?.name ?? "Mac")?", isPresented: Binding(
            get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }
        ), presenting: forgetting) { mac in
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) { model.forget(mac) }
        } message: { _ in
            Text("Only this Mac will disconnect. Both devices will forget the pairing when online.")
        }
    }
}

private extension PairedMac {
    var summary: String {
        switch status {
        case .live: return "Selected"
        case .standby: return "Standby"
        case .muted: return "Muted"
        case .unavailable: return "Input unavailable"
        default: return "Offline"
        }
    }
}
