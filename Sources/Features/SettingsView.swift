import SwiftUI

/// Settings > Personalisation. All learning is local; the copy says so
/// explicitly and the destructive actions are confirmed.
struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showReset = false
    @State private var showDelete = false

    var body: some View {
        NavigationStack {
            Form {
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

                    if model.personalisationEnabled {
                        HStack {
                            Text("Learning your preferences")
                            Spacer()
                            Text("\(model.personalisationDecisionCount) trips")
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)

                        if model.isLearningPreferences {
                            Text("Learning your preferences: \(model.personalisationDecisionCount) trips. Until about \(PersonalisationPolicy.learningDisplayThreshold) decisions, the sensible/fastest ranking leads.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Suggestions now use what you choose from this area, at this time of day.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Off: the app uses the sensible/fastest ranking only.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Personalisation")
                } footer: {
                    Text("Choices are stored only on this phone, with the exact GPS fix rounded to about 150 m. Nothing is uploaded and there is no analytics. Turning personalisation off stops learning and ignores the learned model.")
                }

                Section {
                    Button("Reset what the app learned") {
                        showReset = true
                    }
                    Button("Delete my history", role: .destructive) {
                        showDelete = true
                    }
                } footer: {
                    Text("Reset clears the learned preferences but keeps the trip history for the list. Delete removes every stored decision, the old travel history and your recent searches from this phone.")
                }

                Section("Privacy") {
                    Text("The decision log keeps the options that were shown, which one you chose, the coarse origin/destination cell and the time. No names, addresses or exact coordinates are stored.")
                        .font(.caption)
                    Text("Recent searches are kept only on this iPhone, outside the widget and watch, for up to 72 hours (at most 30). They are removed by Delete my history.")
                        .font(.caption)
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
