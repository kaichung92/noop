import SwiftUI
import UniformTypeIdentifiers
import StrandDesign

/// One file holding all Toolbox data (food log and My foods, gym, body), to move it to another device
/// or the Simulator. NOOP's own Backup & sync covers the strap data; this covers what it doesn't.
struct TBBackupFile: Codable {
    var version = 1
    var exported: Date
    var calories: Data?
    var gym: Data?
    var body: Data?

    static func current() -> TBBackupFile {
        TBBackupFile(exported: Date(),
                     calories: try? Data(contentsOf: TBCalorieStore.fileURL),
                     gym: try? Data(contentsOf: TBGymStore.fileURL),
                     body: try? Data(contentsOf: TBBodyStore.fileURL))
    }

    /// Adds Toolbox data to NOOP's full backup (More → Backup & sync) and restores it from there.
    static func registerWithNOOPBackup() {
        BackupExtras.export = {
            var out: [String: Data] = [:]
            if let d = try? Data(contentsOf: TBCalorieStore.fileURL) { out["toolbox-calories.json"] = d }
            if let d = try? Data(contentsOf: TBGymStore.fileURL) { out["toolbox-gym.json"] = d }
            if let d = try? Data(contentsOf: TBBodyStore.fileURL) { out["toolbox-body.json"] = d }
            return out
        }
        // A full restore relaunches NOOP, so writing the files is enough; the stores read them at launch.
        BackupExtras.restore = { extras in
            func put(_ name: String, _ url: URL) {
                if let d = extras[name] { try? d.write(to: url, options: .atomic) }
            }
            put("toolbox-calories.json", TBCalorieStore.fileURL)
            put("toolbox-gym.json", TBGymStore.fileURL)
            put("toolbox-body.json", TBBodyStore.fileURL)
        }
    }

    /// Writes each part back to its file and reloads the stores.
    @MainActor
    func restore() {
        func put(_ data: Data?, _ url: URL) { if let data { try? data.write(to: url, options: .atomic) } }
        put(calories, TBCalorieStore.fileURL)
        put(gym, TBGymStore.fileURL)
        put(body, TBBodyStore.fileURL)
        TBCalorieStore.shared.reloadFromDisk()
        TBGymStore.shared.reloadFromDisk()
        TBBodyStore.shared.reloadFromDisk()
    }
}

struct TBBackupView: View {
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var pending: TBBackupFile?
    @State private var message: String?

    var body: some View {
        List {
            Section("Export") {
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share Toolbox backup", systemImage: "square.and.arrow.up").foregroundColor(.tbGold)
                    }
                } else {
                    ProgressView()
                }
            }
            .listRowBackground(Color.tbCard)

            Section("Import") {
                Button { importing = true } label: {
                    Label("Restore from a Toolbox backup", systemImage: "square.and.arrow.down").foregroundColor(.tbGold)
                }
                if let message { Text(message).font(.footnote).foregroundColor(.tbMuted) }
            }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle("Toolbox backup")
        .onAppear(perform: prepareExport)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let data = try? Data(contentsOf: url),
                  let file = try? decoder.decode(TBBackupFile.self, from: data) else {
                message = "That file isn't a Toolbox backup."
                return
            }
            pending = file
        }
        .confirmationDialog("Replace this device's food, gym and body data with the backup?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("Replace", role: .destructive) {
                pending?.restore()
                message = pending.map { "Restored backup from \($0.exported.formatted(date: .abbreviated, time: .shortened))." }
                pending = nil
            }
        }
    }

    private func prepareExport() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(TBBackupFile.current()) else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NOOP-toolbox-\(f.string(from: Date())).json")
        try? data.write(to: url, options: .atomic)
        exportURL = url
    }
}
