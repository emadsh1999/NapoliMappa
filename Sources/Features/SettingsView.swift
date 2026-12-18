import SwiftUI

/// Settings for reminders, on-device route preferences and the Privacy sheet.
/// All learning is local; destructive actions are confirmed.
struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showReset = false
    @State private var showDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Privacy") {
                    NavigationLink {
                        PrivacyView()
                    } label: {
                        Label("Privacy", systemImage: "hand.raised.fill")
                    }
                    .accessibilityIdentifier("settings-privacy-link")
                    Text("See what stays on this iPhone and exactly what leaves it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle(
                        "Trip reminders",
                        isOn: Binding(
                            get: { model.tripRemindersEnabled },
                            set: { model.setTripRemindersEnabled($0) }
                        )
                    )
                    Text("Remind me when to leave and when my vehicle is arriving, only for trips I am following.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("When you first follow a trip, iOS asks for notification permission. HowToGo uses it only for trip reminders you asked for: when to leave and when your vehicle is arriving. No marketing or other notifications are sent.")
                }

                Section {
                    Toggle(
                        "Personalise route suggestions",
                        isOn: Binding(
                            get: { model.personalisationEnabled },
                            set: { model.setPersonalisationEnabled($0) }
                        )
                    )

                    Text("When on, choices you make between suggested routes on this iPhone can move one option to the top. Every option stays in the list. When off, the sensible/fastest order is used and nothing new is learned.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Personalisation")
                } footer: {
                    Text("Choices are processed only on this iPhone, with the exact GPS fix rounded to about 150 m. Nothing is uploaded and there is no analytics.")
                }

                Section {
                    Button("Reset what the app learned") {
                        showReset = true
                    }
                    Button("Delete my history", role: .destructive) {
                        showDelete = true
                    }
                } footer: {
                    Text("Reset clears the learned preferences but keeps the trip history for the list. Delete removes every stored decision, the old travel history and your recent searches from this iPhone.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Reset what the app learned?",
                isPresented: $showReset,
                titleVisibility: .visible
            ) {
                Button("Reset learning", role: .destructive) {
                    model.resetPersonalisationLearning()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your trip history stays on this phone. New choices start teaching the model again.")
            }
            .confirmationDialog(
                "Delete all personalisation history?",
                isPresented: $showDelete,
                titleVisibility: .visible
            ) {
                Button("Delete history", role: .destructive) {
                    model.deletePersonalisationHistory()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes every stored decision, old travel history and recent search from this iPhone. It cannot be undone.")
            }
        }
    }
}

#Preview("Settings") {
    SettingsView(model: AppModel(preview: true))
}
