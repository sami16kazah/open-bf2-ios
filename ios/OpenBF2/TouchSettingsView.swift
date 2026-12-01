import SwiftUI

struct TouchSettingsView: View {
    @Binding var settings: TouchSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Visibility & Layout") {
                    Toggle("Show On-Screen Touch Controls", isOn: $settings.showTouchControls)
                    Toggle("Left-Handed Mirror Layout", isOn: $settings.leftHanded)
                    Toggle("Taptic Engine Haptics", isOn: $settings.hapticsEnabled)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Button Scale")
                            Spacer()
                            Text(String(format: "%.0f%%", settings.buttonScale * 100))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.buttonScale, in: 0.75...1.35, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Button Opacity")
                            Spacer()
                            Text(String(format: "%.0f%%", settings.buttonOpacity * 100))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.buttonOpacity, in: 0.30...1.0, step: 0.05)
                    }
                }

                Section("Aim & Look") {
                    Picker("ADS / Aim Style", selection: $settings.aimStyle) {
                        ForEach(TouchSettings.AimStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    Toggle("Drag FIRE Button to Aim", isOn: $settings.rightFireAim)
                    Toggle("Auto-ADS When Firing", isOn: $settings.autoFireZoomed)
                    Toggle("Invert Look Y-Axis", isOn: $settings.invertLookY)
                    Toggle("Invert Aircraft Pitch", isOn: $settings.invertFlightPitch)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Aim Sensitivity")
                            Spacer()
                            Text(String(format: "%.2fx", settings.aimSensitivity))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.aimSensitivity, in: 0.3...2.5, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Scoped Sensitivity Scale")
                            Spacer()
                            Text(String(format: "%.0f%%", settings.aimScopeScale * 100))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.aimScopeScale, in: 0.25...1.0, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Vertical Aim Scale")
                            Spacer()
                            Text(String(format: "%.0f%%", settings.aimYScale * 100))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.aimYScale, in: 0.5...1.3, step: 0.05)
                    }
                }

                Section {
                    Button("Reset Touch Controls to Defaults", role: .destructive) {
                        settings = TouchSettings.resetDefaults()
                    }
                }
            }
            .navigationTitle("Touch Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        settings.save()
                        dismiss()
                    }
                }
            }
            .onChange(of: settings) { _, newValue in
                newValue.save()
            }
        }
    }
}
