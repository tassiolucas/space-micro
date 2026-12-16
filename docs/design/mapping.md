# Design ↔ code mapping (Space Micro configuration window and menu-bar panel)

Source of truth: `app-config.md` (+ `app-config-mockup.html`, `menubar-mockup.html`). No Figma file yet.

| Design | Code |
|---|---|
| Tokens (light/dark pairs) | `mac/Sources/SpaceMicro/Config/PlasterTheme.swift` |
| DeviceView, KeyButton, Knob, Joystick, Touch | `Config/DeviceView.swift`; grid in `SMCore/DeviceLayout.swift` |
| ProfileSegmented (window + compact panel variant) | `Config/ProfileSegmented.swift` |
| Rename, "Usar no teclado" | `Config/ConfigWindow.swift` (`ProfileBar`), rules in `SMCore/ProfileEditor.swift` |
| StatusStrip, EffortMeter, ModePill | `Config/StatusStripView.swift`, `SMCore/StatusStrip.swift`, `SMCore/ColorPalette.swift` |
| ColorSwatchRow | `Config/ColorSection.swift`, swatches in `SMCore/ColorPalette.swift` |
| FunctionPicker | `Config/FunctionPicker.swift`, catalogue in `SMCore/FunctionCatalogue.swift` |
| Inspector | `Config/InspectorView.swift` |
| SlotsList | `Config/SlotsListView.swift` |
| pt-BR strings | `SMCore/ConfigStrings.swift` |
| LED output (keys, agents, ring) | `SMCore/KeyLights.swift` |
| Live state adapter (status strip + panel) | `MenuBar/AppModel+MenuBar.swift` (`statusStrip`, `menuBarModel`) |

## Menu-bar panel (design section 5)

| Design | Code |
|---|---|
| Panel (320 pt, `MenuBarExtra(.window)`) | `MenuBar/MenuBarPanel.swift` (`MenuBarPanel`), scene in `App.swift` |
| Header (logo, name, connection dot + line) | `MenuBarPanel.swift` (`MenuBarHeader`, `StatusDot`) |
| Mini keyboard lights | `MenuBar/MenuBarComponents.swift` (`MiniDeviceView`), light per control from `SMCore/LightFrame.swift` (`light(for:)`) |
| Profile switcher | `Config/ProfileSegmented.swift` (`compact: true`) |
| "Agora" status card (IDE, model, ModePill, EffortMeter, last hook) | `MenuBarPanel.swift` (`MenuStatusCard`) on `RaisedCard` |
| Permission alert card | `MenuBarPanel.swift` (`MenuAlertCard`) |
| Plaster action row (hover/pressed) | `MenuBarComponents.swift` (`PlasterActionRow`, `PlasterRowButtonStyle`) |
| What each row/label shows | `SMCore/MenuBarModel.swift` (`MenuBarModel`, `MenuDiagnostic`, `MenuAlert`) |
| pt-BR strings | `SMCore/ConfigStrings.swift` (`MenuBarStrings`), `SMCore/EffortTrace.swift` (`EffortDiagnosticsStrings`) |
