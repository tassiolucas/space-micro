# Design ↔ code mapping (Space Micro configuration window)

Source of truth: `app-config.md` (+ `app-config-mockup.html`). No Figma file yet.

| Design | Code |
|---|---|
| Tokens (light/dark pairs) | `mac/Sources/SpaceMicro/Config/PlasterTheme.swift` |
| DeviceView, KeyButton, Knob, Joystick, Touch | `Config/DeviceView.swift`; grid in `SMCore/DeviceLayout.swift` |
| ProfileSegmented, rename, "Usar no teclado" | `Config/ConfigWindow.swift` (`ProfileBar`), rules in `SMCore/ProfileEditor.swift` |
| StatusStrip, EffortMeter, ModePill | `Config/StatusStripView.swift`, `SMCore/StatusStrip.swift`, `SMCore/ColorPalette.swift` |
| ColorSwatchRow | `Config/ColorSection.swift`, swatches in `SMCore/ColorPalette.swift` |
| FunctionPicker | `Config/FunctionPicker.swift`, catalogue in `SMCore/FunctionCatalogue.swift` |
| Inspector | `Config/InspectorView.swift` |
| SlotsList | `Config/SlotsListView.swift` |
| pt-BR strings | `SMCore/ConfigStrings.swift` |
| LED output (keys, agents, ring) | `SMCore/KeyLights.swift` |
