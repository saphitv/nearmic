import SwiftUI

private extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

enum OrbitTheme: String, CaseIterable, Identifiable {
    case glacier = "Glacier", iris = "Iris", ember = "Ember", graphite = "Graphite", pearl = "Pearl"
    var id: String { rawValue }

    // Background, halo, highlight, face, lower edge, button label.
    private var colors: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) {
        switch self {
        case .glacier:  return (0x0A1122, 0x1C4071, 0xEBF7FF, 0x91C7FF, 0x5396FF, 0x102A50)
        case .iris:     return (0x171029, 0x49346E, 0xF5EBFF, 0xC8ACFF, 0x9B78F5, 0x301B56)
        case .ember:    return (0x201414, 0x663420, 0xFFF1D6, 0xFFB176, 0xFF7547, 0x4E200D)
        case .graphite: return (0x0E0F11, 0x33363B, 0xFFFFFF, 0xDFE3E9, 0x9EA7B3, 0x1B1E24)
        case .pearl:    return (0xF5F3EE, 0xD5D9DE, 0x535D6D, 0x292F3D, 0x101522, 0xFAFAFC)
        }
    }
    var base: Color { Color(rgb: colors.0) }
    var halo: Color { Color(rgb: colors.1) }
    var shine: Color { Color(rgb: colors.2) }
    var face: Color { Color(rgb: colors.3) }
    var edge: Color { Color(rgb: colors.4) }
    var label: Color { Color(rgb: colors.5) }
    var ink: Color { self == .pearl ? Color(rgb: 0x1C212C) : Color(rgb: 0xF8FAFF) }
    var scheme: ColorScheme { self == .pearl ? .light : .dark }
    var gradient: RadialGradient {
        RadialGradient(colors: [halo, base], center: .center, startRadius: 0, endRadius: 310)
    }
}

struct PalettePicker: View {
    @Binding var theme: OrbitTheme
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Color").fontWeight(.medium)
                Spacer()
                Text(theme.rawValue).foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                ForEach(OrbitTheme.allCases) { option in
                    Button { theme = option } label: {
                        Circle()
                            .fill(LinearGradient(colors: [option.shine, option.face, option.edge],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay {
                                if option == theme {
                                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(option.label)
                                }
                            }
                            .frame(width: 32, height: 32)
                            .overlay(Circle().stroke(theme.ink.opacity(option == theme ? 0.9 : 0.16),
                                                     lineWidth: option == theme ? 2 : 1).padding(-4))
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.rawValue)
                    .accessibilityAddTraits(option == theme ? .isSelected : [])
                }
            }
        }
    }
}

struct OrbitBackdrop: View {
    let theme: OrbitTheme
    let live: Bool

    var body: some View {
        ZStack {
            theme.base
            theme.gradient.opacity(live ? 1 : 0.27)
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

// Reuse the rolling 20 Hz meter samples. No render timer runs when audio stops.
private struct SignalRing: View {
    let history: [Double]
    let live: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let directions: [CGPoint] = (0..<104).map { tick in
        let angle = 2 * Double.pi * Double(tick) / 104
        return CGPoint(x: sin(angle), y: -cos(angle))
    }

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) * 0.49
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for (i, dir) in Self.directions.enumerated() {
                let phase = Double(i) * Double(history.count) / Double(Self.directions.count)
                let index = Int(phase)
                let fraction = phase - Double(index)
                var level = 0.0
                if live && !reduceMotion && !history.isEmpty {
                    let a = history[index], b = history[(index + 1) % history.count]
                    level = min(1, (a * (1 - fraction) + b * fraction) * 1.2)
                }
                let depth = live ? 0.055 + 0.23 * level : 0.035
                func point(_ distance: CGFloat) -> CGPoint {
                    CGPoint(x: center.x + dir.x * distance, y: center.y + dir.y * distance)
                }
                var path = Path()
                path.move(to: point(radius))
                path.addLine(to: point(radius * (1 - depth)))
                let alpha = live ? 0.54 + level * 0.46 : 0.4
                context.stroke(path, with: .color(color.opacity(alpha)),
                               style: StrokeStyle(lineWidth: max(1.6, radius * 0.017), lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

struct LiveControls: View {
    let state: Status
    let history: [Double]
    let theme: OrbitTheme
    let toggle: () -> Void
    let manage: () -> Void

    #if os(iOS)
    private var destination: String {
        let connected = state.macs.filter { $0.status != nil }.count
        let ready = state.macs.filter { $0.status == .live }.count
        if connected == 0 { return state.macs.count > 1 ? "Finding Macs…" : "Finding Mac…" }
        if state.standby { return "Select on Mac" }
        if state.peer == .unavailable { return "Input unavailable" }
        if !state.available { return "Microphone unavailable" }
        if ready == 0 { return state.peer == .muted ? "Muted on Mac" : "Input unavailable" }
        if !state.muted && ready < connected { return "\(ready) of \(connected) Macs live" }
        return connected == 1 ? "1 Mac" : "\(connected) Macs"
    }
    private let symbol = "laptopcomputer"
    private let maxDiameter: CGFloat = 356
    private let settingsLabel = "Manage Macs and color"
    #else
    private var destination: String {
        guard let device = state.activeDevice else {
            if state.devices.contains(where: { $0.connected }) { return "Choose microphone" }
            return state.devices.count == 1 ? "Finding " + state.devices[0].name + "…" : "Finding devices…"
        }
        if state.peer == .muted { return device.name + " muted" }
        if state.peer == .unavailable { return "Waiting for " + device.name }
        return device.name
    }
    private let symbol = "lock.fill"
    private let maxDiameter: CGFloat = 236
    private let settingsLabel = "Manage microphones and color"
    #endif

    private func dial(_ diameter: CGFloat) -> some View {
        let size = diameter * 0.57
        let live = state.live
        return ZStack {
            SignalRing(history: history, live: live, color: live ? theme.face : theme.ink)
            Button(action: toggle) {
                VStack(spacing: size * 0.062) {
                    Image(systemName: state.standby ? "pause" : state.muted ? "mic.slash" : "mic")
                        .font(.system(size: size * 0.325, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                    Text(state.standby ? "Standby" : state.muted ? "Unmute" : "Mute")
                        .font(.system(size: max(14, size * 0.105), weight: .semibold, design: .rounded))
                }
                .foregroundStyle(live ? theme.label : theme.ink)
                .frame(width: size, height: size)
                .background {
                    Circle().fill(theme.ink.opacity(0.09))
                    if live {
                        Circle().fill(RadialGradient(colors: [theme.shine, theme.face, theme.edge],
                            center: UnitPoint(x: 0.31, y: 0.14), startRadius: 0, endRadius: size * 0.98))
                            .shadow(color: theme.face.opacity(0.18), radius: size * 0.13)
                    }
                }
                .overlay(Circle().strokeBorder(theme.ink.opacity(0.2), lineWidth: 1))
                .overlay(Circle().stroke(theme.ink.opacity(0.15), lineWidth: 1).padding(-size * 0.055))
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(state.standby)
            .accessibilityLabel(state.standby ? "Standby" : state.muted ? "Unmute microphone" : "Mute microphone")
            .accessibilityValue(state.muted ? "Muted" : live ? "Live" : destination)
        }
        .frame(width: diameter, height: diameter)
    }

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            let diameter = min(maxDiameter, w * 0.84, h * 0.59)
            dial(diameter).position(x: w / 2, y: h * 0.46)
            Button(action: manage) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                    Text(destination).lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .opacity(0.68)
                }
                .font(.system(size: 16, weight: .medium))
                .padding(.horizontal, 19).frame(minHeight: 44)
                .background(theme.ink.opacity(0.085), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(destination + ". " + settingsLabel)
            .position(x: w / 2, y: h * 0.865)
        }
        .foregroundStyle(theme.ink)
    }
}
