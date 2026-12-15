import SwiftUI
import SMCore

/// Re-renders `content` with the simulated light output of `light` (steady or breathing).
struct LEDLight<Content: View>: View {
    let light: LightSpec
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        if light.pulses {
            TimelineView(.animation) { context in
                content(light.intensity(at: context.date.timeIntervalSinceReferenceDate))
            }
        } else {
            content(light.intensity(at: 0))
        }
    }
}

/// Status dot that shows the colour the key LED shows.
struct LEDDot: View {
    let light: LightSpec
    var size: CGFloat = 8

    var body: some View {
        LEDLight(light: light) { level in
            Circle()
                .fill(light.isLit ? PlasterTheme.color(light.rgb).opacity(max(level, 0.2)) : PlasterTheme.color(0x94A3B8))
                .overlay(Circle().stroke(PlasterTheme.line))
                .frame(width: size, height: size)
        }
    }
}
