import SwiftUI
import SMCore

/// Replica of the real 4x4 device. Light = plaster, dark = graphite variant (design 2.1).
struct DeviceView: View {
    @ObservedObject var vm: ConfigViewModel
    @Environment(\.colorScheme) private var scheme
    var dimmed = false

    private var dark: Bool { scheme == .dark }
    private var ring: Color { vm.light(for: .ring).isLit ? PlasterTheme.color(vm.light(for: .ring).rgb) : Color.gray.opacity(0.5) }

    var body: some View {
        ZStack {
            acrylicCase
            plate.padding(26)
        }
        .frame(width: 440, height: 440)
        .opacity(dimmed ? 0.5 : 1)
        .accessibilityElement(children: .contain)
    }

    private var acrylicCase: some View {
        RoundedRectangle(cornerRadius: 44)
            .fill(LinearGradient(colors: [Color.white.opacity(dark ? 0.10 : 0.75),
                                          ring.opacity(dark ? 0.28 : 0.22)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: 44).stroke(ring.opacity(0.5), lineWidth: 1.5))
            .shadow(color: ring.opacity(0.55), radius: 19)
            .shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: 15, y: 10)
            .overlay(selectionOutline(vm.selection == .ring, radius: 44, outset: 5))
            .contentShape(RoundedRectangle(cornerRadius: 44))
            .onTapGesture { vm.select(.ring) }
            .accessibilityElement()
            .accessibilityLabel(ConfigStrings.ringTitle)
            .accessibilityAddTraits(.isButton)
    }

    private var plate: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: dark ? [Color(white: 0.15), Color(white: 0.09)]
                                                  : [Color(red: 0.984, green: 0.976, blue: 0.957), Color(red: 0.945, green: 0.925, blue: 0.882)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.black.opacity(dark ? 0.4 : 0.08)))
                .shadow(color: .black.opacity(dark ? 0.6 : 0.2), radius: 3, y: 2)
            screws
            Text("↑").font(.system(size: 13)).foregroundStyle(silk).offset(y: -190)
            Text(ConfigStrings.deviceBrand).font(.system(size: 10)).tracking(0.4).foregroundStyle(silk)
                .rotationEffect(.degrees(-90)).offset(x: -165, y: 20)
            Text("Let's build").font(.system(size: 9)).tracking(0.4).foregroundStyle(silk).offset(y: 189)
            grid.padding(.init(top: 34, leading: 42, bottom: 30, trailing: 30))
        }
        .contentShape(Rectangle())
        .onTapGesture { }   // swallows taps so only the acrylic border selects the ring
    }

    private var silk: Color { dark ? Color(white: 0.66) : Color(white: 0.35) }

    private var screws: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                Circle().fill(dark ? Color(white: 0.5) : Color(white: 0.2)).frame(width: 9, height: 9)
                    .offset(x: i % 2 == 0 ? -178 : 178, y: i < 2 ? -178 : 178)
            }
        }
    }

    private var grid: some View {
        VStack(spacing: 10) {
            ForEach(0..<DeviceLayout.rows, id: \.self) { r in
                HStack(spacing: 10) {
                    ForEach(0..<DeviceLayout.columns, id: \.self) { c in
                        cell(DeviceLayout.grid[r][c])
                    }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ control: ControlID) -> some View {
        let selected = vm.selection == control
        Button { vm.select(control) } label: {
            ZStack {
                face(control)
                if vm.editor.isCustomized(control) {
                    Circle().fill(PlasterTheme.accent).frame(width: 11, height: 11)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .shadow(radius: 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .offset(x: 5, y: -5)
                        .accessibilityHidden(true)
                }
            }
            .overlay(selectionOutline(selected, radius: control == .knob ? 40 : 12, outset: 3))
        }
        .buttonStyle(KeyPressStyle())
        .accessibilityLabel(ConfigStrings.title(for: control))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder private func face(_ control: ControlID) -> some View {
        switch control {
        case .knob: KnobFace()
        case .joystick: JoystickFace()
        case .touch: TouchFace(dark: dark)
        case .key(let i) where i < 6: AgentKeyFace(tag: String(format: "K%02d", i + 1), light: vm.light(for: control), dark: dark)
        case .key(let i): CommandKeyFace(symbol: DeviceLayout.symbolName(forKey: i) ?? "circle", light: vm.light(for: control))
        case .ring: EmptyView()
        }
    }

    private func selectionOutline(_ on: Bool, radius: CGFloat, outset: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius + outset)
            .stroke(PlasterTheme.accent, lineWidth: 3)
            .padding(-outset)
            .opacity(on ? 1 : 0)
    }
}

/// Plaster key press: the key drops 2 pt and loses its shadow.
struct KeyPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 2 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct AgentKeyFace: View {
    let tag: String
    let light: LightSpec
    let dark: Bool
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(dark ? LinearGradient(colors: [Color(white: 0.34), Color(white: 0.25)], startPoint: .top, endPoint: .bottom)
                           : LinearGradient(colors: [.white, Color(red: 0.945, green: 0.933, blue: 0.914)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(dark ? 0.5 : 0.12), radius: 4, y: 3)
            if light.isLit {
                let c = PlasterTheme.color(light.rgb)
                LEDLight(light: light) { level in
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(RadialGradient(colors: [c.opacity(dark ? 0.8 : 0.75), c.opacity(0.0)],
                                                 center: .center, startRadius: 0, endRadius: 46))
                        Circle().fill(c).frame(width: 14, height: 14).blur(radius: 1.5).shadow(color: c, radius: 8)
                    }
                    .opacity(level)
                }
            }
            Text(tag).font(.system(size: 9, weight: .bold)).tracking(0.5)
                .foregroundStyle(dark ? Color.white.opacity(0.7) : Color(white: 0.25).opacity(0.6)).padding(.leading, 8).padding(.top, 6)
        }
    }
}

private struct CommandKeyFace: View {
    let symbol: String
    let light: LightSpec
    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.996, blue: 0.984), Color(red: 0.937, green: 0.914, blue: 0.863)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.15), radius: 4, y: 3)
            Image(systemName: symbol).font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color(red: 0.165, green: 0.153, blue: 0.137))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if light.isLit {
                let c = PlasterTheme.color(light.rgb)
                LEDLight(light: light) { level in
                    Capsule().fill(c).frame(height: 3).padding(.horizontal, 10).offset(y: 2).shadow(color: c, radius: 4)
                        .opacity(level)
                }
            }
        }
    }
}

private struct KnobFace: View {
    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [Color(red: 0.953, green: 0.922, blue: 0.847), Color(red: 0.886, green: 0.851, blue: 0.765),
                                                   Color(red: 0.953, green: 0.922, blue: 0.847)], center: .center))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 3)
            Circle().stroke(Color(red: 0.965, green: 0.941, blue: 0.882), lineWidth: 4)
            Capsule().fill(Color(red: 0.165, green: 0.153, blue: 0.137)).frame(width: 5, height: 22)
                .offset(y: -22).rotationEffect(.degrees(40))
        }
        .padding(2)
    }
}

private struct JoystickFace: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color(red: 0.957, green: 0.941, blue: 0.902), Color(red: 0.867, green: 0.839, blue: 0.776)],
                                     startPoint: .top, endPoint: .bottom))
            Circle().fill(RadialGradient(colors: [Color(white: 0.33), Color(white: 0.07)], center: .topLeading,
                                         startRadius: 0, endRadius: 50))
                .padding(14).shadow(color: .black.opacity(0.4), radius: 4, y: 3)
        }
    }
}

private struct TouchFace: View {
    let dark: Bool
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.29), Color(white: 0.04)], center: .topLeading,
                                         startRadius: 0, endRadius: 60))
                .padding(8)
                .overlay(Circle().stroke(dark ? Color(white: 0.23) : Color(red: 0.937, green: 0.914, blue: 0.863), lineWidth: 3).padding(8))
                .shadow(color: .black.opacity(0.35), radius: 3, y: 3)
            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(PlasterTheme.warn).frame(width: 4, height: 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).offset(x: -4)
        }
    }
}
