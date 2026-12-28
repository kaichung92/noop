import SwiftUI
import UniformTypeIdentifiers
import StrandDesign

/// Which Toolbox screen the Toolbox tab pushes: Workouts, Calories, Body, or today's gym log; and Calories
/// or the gym log on another day, by its key.
enum TBToolboxScreen: Hashable {
    case gym, food, body, gymLog
    case foodDay(String), gymDay(String)
}

/// Opens one Toolbox screen with the shared stores in its environment.
struct TBToolboxScreenHost: View {
    let screen: TBToolboxScreen

    var body: some View {
        switch screen {
        case .gym:
            TBWorkoutsHomeView().environment(TBGymStore.shared)
        case .food: calories(on: nil)
        case .foodDay(let key): calories(on: TBDay.date(key))
        case .body:
            TBBodyView().environment(TBBodyStore.shared)
        case .gymLog:
            TBGymView(day: Date()).environment(TBGymStore.shared)
        case .gymDay(let key):
            TBGymView(day: TBDay.date(key) ?? Date()).environment(TBGymStore.shared)
        }
    }

    @ViewBuilder
    private func calories(on day: Date?) -> some View {
        if let app = AppModel.shared {
            TBFoodView(repo: app.repo, profile: app.profile, day: day).environment(TBCalorieStore.shared)
        } else {
            ProgressView()
        }
    }
}

/// Imports gym.json / body.json files copied off the Android Toolbox app.
struct TBImportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var results: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("gym.json and body.json from Android Toolbox").font(.footnote).foregroundColor(.tbMuted)
                    Button { picking = true } label: {
                        Label("Choose files", systemImage: "doc.badge.plus").foregroundColor(.tbGold)
                    }
                }
                .listRowBackground(Color.tbCard)
                if !results.isEmpty {
                    Section("Result") {
                        ForEach(results, id: \.self) { Text($0).font(.subheadline) }
                    }
                    .listRowBackground(Color.tbCard)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Import from Android")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .data], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { results = ["Couldn't open the files."]; return }
                results = urls.map(importFile)
            }
        }
    }

    private func importFile(_ url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else { return "\(name): couldn't read the file" }
        let lower = name.lowercased()
        if lower.contains("body") {
            return TBBodyStore.shared.importAndroid(data) ? "\(name): weigh-ins imported" : "\(name): not a Toolbox body file"
        }
        if lower.contains("gym") {
            return TBGymStore.shared.importAndroid(data) ? "\(name): workouts imported" : "\(name): not a Toolbox gym file"
        }
        // Unknown name: try both shapes.
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if json["entries"] != nil { return TBBodyStore.shared.importAndroid(data) ? "\(name): weigh-ins imported" : "\(name): couldn't read it" }
            if json["workouts"] != nil || json["exercises"] != nil {
                return TBGymStore.shared.importAndroid(data) ? "\(name): workouts imported" : "\(name): couldn't read it"
            }
        }
        return "\(name): not a Toolbox gym or body file"
    }
}
