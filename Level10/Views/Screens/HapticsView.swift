import SwiftUI

struct HapticsButton: View {
    @State private var isShowingHaptics = false

    var body: some View {
        Button {
            isShowingHaptics = true
        } label: {
            Label("Haptics", systemImage: "waveform")
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundColor(.white)
                .padding(12)
        }
        .sheet(isPresented: $isShowingHaptics) {
            HapticsView()
        }
    }
}

struct HapticsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(MeldHaptic.preferenceKey) private var meldHaptic: MeldHaptic = .swellAndTap

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(MeldHaptic.allCases, id: \.self) { pattern in
                        HStack {
                            Button {
                                HapticManager.playMeld(pattern)
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pattern.title)
                                        Text(pattern.description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "play.circle")
                                }
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Preview \(pattern.title)")

                            Spacer()

                            if meldHaptic == pattern {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityLabel("Selected")
                            } else {
                                Button("Use") { meldHaptic = pattern }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("Use \(pattern.title)")
                            }
                        }
                    }
                } header: {
                    Text("Meld cue")
                } footer: {
                    Text("Plays when you or another player lays down a level. Tap a pattern to preview it.")
                }

                Section("Game cues") {
                    preview("Light impact", play: HapticManager.playLightImpact)
                    preview("Medium impact", play: HapticManager.playMediumImpact)
                    preview("Card selection", play: HapticManager.playSelectionChanged)
                    preview("Success", play: HapticManager.playSuccess)
                    preview("Warning", play: HapticManager.playWarning)
                    preview("Error", play: HapticManager.playError)
                }
            }
            .navigationTitle("Haptics")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func preview(_ title: String, play: @escaping () -> Void) -> some View {
        Button(action: play) {
            Label(title, systemImage: "play.circle")
        }
        .accessibilityLabel("Preview \(title)")
    }
}
