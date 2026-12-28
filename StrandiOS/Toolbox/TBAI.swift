import SwiftUI
import PhotosUI
import Security
import UIKit
import StrandDesign

// MARK: - Settings

/// Models offered for AI estimates.
enum TBAIModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .opus: return "Claude Opus 5.5"
        case .sonnet: return "Claude Sonnet 5.5"
        case .haiku: return "Claude Haiku 5.5"
        }
    }

    var blurb: String {
        switch self {
        case .opus: return "Most accurate on mixed plates and portion sizes"
        case .sonnet: return "Nearly as good, faster and cheaper"
        case .haiku: return "Fastest, fine for simple foods or text-only"
        }
    }
}

/// The chosen model (not a secret, so UserDefaults is fine).
enum TBAISettings {
    private static let modelKey = "toolbox.ai.model"
    static var model: TBAIModel {
        get { UserDefaults.standard.string(forKey: modelKey).flatMap(TBAIModel.init(rawValue:)) ?? .opus }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modelKey) }
    }
}

/// The user's Anthropic API key, kept in the Keychain (this device only, not in backups).
enum TBAPIKeyStore {
    private static let service = "toolbox.anthropic"
    private static let account = "api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func get() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { return nil }
        return key
    }

    @discardableResult
    static func set(_ key: String) -> Bool {
        clear()
        var q = query
        q[kSecValueData as String] = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func clear() { SecItemDelete(query as CFDictionary) }

    /// The Coach's key, but only when the Coach saved it for Anthropic. A key saved for another
    /// provider (OpenAI, Gemini, a custom URL) is never sent to Anthropic.
    static var coachKey: String? {
        guard AIKeyStore.ownerProvider == AIProvider.anthropic.rawValue else { return nil }
        return AIKeyStore.read()
    }

    /// The key estimates use: the Toolbox's own key if one is saved, otherwise the Coach's Anthropic key.
    static var effectiveKey: String? { Self.get() ?? coachKey }
}

// MARK: - Estimator

/// One request to Anthropic's Messages API with a tool for the answer.
enum TBAnthropic {
    /// Sends one user turn and returns the tool's input. The tool isn't forced (newer models reject a forced
    /// tool_choice), so the prompt asks for it and a plain-text JSON answer containing `requiredKey` is
    /// accepted as a fallback.
    static func call(apiKey: String, model: TBAIModel, system: String, tool: String, toolDescription: String,
                     schema: [String: Any], content: [[String: Any]], requiredKey: String, maxTokens: Int = 4096,
                     what: String, refusal: String) async throws -> [String: Any] {
        let body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": maxTokens,
            "system": system,
            "tools": [["name": tool, "description": toolDescription, "input_schema": schema] as [String: Any]],
            "messages": [["role": "user", "content": content] as [String: Any]],
        ]

        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let reply: (Data, URLResponse)
        do {
            reply = try await URLSession.shared.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TBEstimateError(message: "Couldn't reach Anthropic. Check your internet connection.")
        }

        let (data, response) = reply
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let apiMessage = ((json?["error"] as? [String: Any])?["message"] as? String) ?? ""
            switch status {
            case 401: throw TBEstimateError(message: "Your API key was rejected. Check it in Food → AI settings.")
            case 403: throw TBEstimateError(message: "This API key doesn't have access to \(model.label). Try another model in AI settings.")
            case 404: throw TBEstimateError(message: "\(model.label) wasn't found for this key. Try another model in AI settings.")
            case 429: throw TBEstimateError(message: "Too many requests right now. Wait a minute and try again.")
            case 400:
                let lower = apiMessage.lowercased()
                if lower.contains("credit") || lower.contains("billing") {
                    throw TBEstimateError(message: "Your Anthropic account is out of credit. Add some in the Anthropic console.")
                }
                throw TBEstimateError(message: "The request was rejected: \(apiMessage)")
            case 500...599: throw TBEstimateError(message: "Anthropic's servers had a problem. Try again shortly.")
            default: throw TBEstimateError(message: "Anthropic returned an error (\(status)) \(apiMessage)")
            }
        }

        if (json?["stop_reason"] as? String) == "refusal" { throw TBEstimateError(message: refusal) }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        if let input = blocks.first(where: { ($0["type"] as? String) == "tool_use" })?["input"] as? [String: Any] {
            return input
        }
        let text = blocks.compactMap { ($0["type"] as? String) == "text" ? $0["text"] as? String : nil }
            .joined(separator: "\n")
        if let obj = jsonObject(in: text), obj[requiredKey] != nil { return obj }
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        throw TBEstimateError(message: said.isEmpty ? "Couldn't read Claude's answer. Try again."
                                                    : "Claude didn't give \(what): \(said.prefix(300))")
    }

    /// The outermost `{…}` in `text` parsed as a JSON object, if there is one.
    private static func jsonObject(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}

struct TBItemEstimate: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var portion: String
    var grams: Double
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var sugar: Double
    var note: String
    /// The log line it goes on. Foods eaten together share one; each line logs as its own item.
    var group: String = ""
}

struct TBMealEstimate {
    var mealName: String
    var items: [TBItemEstimate]
    var notes: String
}

struct TBEstimateError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Sends meal photos and/or a description to Claude and gets back an itemised nutrition estimate.
enum TBPhotoEstimator {

    static let maxEdge: CGFloat = 1568   // larger images are downscaled by the API anyway

    private static let system = """
    You estimate nutrition for a personal food log from a meal photo, the user's description, or both.
    The user lives in Singapore, so hawker dishes, kopi and bubble tea are common, and local terms
    like "siew dai" (less sugar), "kosong" (no sugar) or "add rice" may appear.
    There may be several photos of the same meal from different angles - count each item only once.
    Identify each distinct food or drink and estimate its portion - from visual cues (plate and bowl
    size, utensils) when there is a photo, otherwise from typical servings - then give your best
    nutrition estimate for that portion. Sugar means total sugars.
    The user knows what they ate: when their description conflicts with the photo, follow the description.
    When something is ambiguous, choose the most likely option and state the assumption in notes.
    If there is no food or drink to estimate, return an empty items list and say so in notes.
    Also sort the items into log lines with the group field. Items eaten together as one dish, bowl
    or snack share a group (yogurt topped with blueberries; rice with the dishes on its plate); a food
    or drink eaten on its own gets its own group. Name each group the way the user would name it in
    their food log, and use exactly the same text for every item in it.
    Always answer by calling the record_meal tool, never with plain text, and do not ask questions.
    """

    private static let toolName = "record_meal"

    private static var mealSchema: [String: Any] {
        let num: [String: Any] = ["type": "number"]
        let item: [String: Any] = [
            "type": "object",
            "required": ["name", "portion", "grams", "kcal", "protein_g", "carbs_g", "fat_g", "sugar_g", "note", "group"],
            "properties": [
                "name": ["type": "string"],
                "group": ["type": "string", "description": "Name of the log line this item goes on; items eaten together share one"],
                "portion": ["type": "string", "description": "Estimated portion, e.g. \"1 plate\" or \"1 cup\""],
                "grams": num, "kcal": num, "protein_g": num, "carbs_g": num, "fat_g": num, "sugar_g": num,
                "note": ["type": "string", "description": "Assumptions about this item only, in one short sentence; empty if none"],
            ] as [String: Any],
        ]
        return [
            "type": "object",
            "required": ["meal_name", "items", "notes"],
            "properties": [
                "meal_name": ["type": "string", "description": "Short name for the whole meal"],
                "items": ["type": "array", "items": item] as [String: Any],
                "notes": ["type": "string", "description": "Assumptions made, in one or two sentences"],
            ] as [String: Any],
        ]
    }

    /// JPEG base64 for one picked photo, downscaled so its longest edge is at most `maxEdge`.
    static func encode(_ image: UIImage) -> String? {
        let size = image.size
        let scale = min(1, maxEdge / max(size.width, size.height, 1))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)?.base64EncodedString()
    }

    static func estimate(apiKey: String, model: TBAIModel, images: [String], description: String?,
                         previous: TBMealEstimate? = nil, corrections: [String] = []) async throws -> TBMealEstimate {
        let desc = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDesc = !(desc ?? "").isEmpty
        guard !images.isEmpty || hasDesc else { throw TBEstimateError(message: "Add a photo or a description first.") }
        let photos = images.count > 1 ? "these \(images.count) photos of the same meal" : "this meal"
        let ask: String
        if !images.isEmpty && hasDesc { ask = "Estimate the nutrition for \(photos). My description of it:\n\(desc!)" }
        else if !images.isEmpty { ask = "Estimate the nutrition for \(photos)." }
        else { ask = "There's no photo. Estimate the nutrition from my description:\n\(desc!)" }
        var prompt = ask
        if let previous, !corrections.isEmpty {
            let lines = previous.items.map {
                "- [\($0.group)] \($0.name), \($0.portion): \(Int($0.kcal.rounded())) kcal, protein \(tbNum($0.protein)) g, carbs \(tbNum($0.carbs)) g, fat \(tbNum($0.fat)) g, sugar \(tbNum($0.sugar)) g"
            }.joined(separator: "\n")
            prompt += "\n\nYour previous estimate (\(previous.mealName)):\n\(lines)"
            prompt += "\n\nMy corrections, in order (the last one is newest):\n"
                + corrections.map { "- \($0)" }.joined(separator: "\n")
            prompt += "\n\nApply the corrections and return the full corrected estimate for the whole meal."
                + " Keep each item's group (in brackets) unless my corrections change it."
        }

        var content: [[String: Any]] = images.map { b64 -> [String: Any] in
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": b64]]
        }
        content.append(["type": "text", "text": prompt])

        let input = try await TBAnthropic.call(apiKey: apiKey, model: model, system: system, tool: toolName,
                                               toolDescription: "Record the itemised nutrition estimate for the meal.",
                                               schema: mealSchema, content: content, requiredKey: "items",
                                               what: "an estimate",
                                               refusal: "Claude couldn't do this one. Try other photos or rewording your description.")
        return parseMeal(input)
    }

    private static func number(_ v: Any?) -> Double { TBAnthropic.number(v) ?? 0 }

    private static func parseMeal(_ o: [String: Any]) -> TBMealEstimate {
        let raw = o["items"] as? [[String: Any]] ?? []
        let name = (o["meal_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Photo meal"
        // No group from the model: everything on one line under the meal's name, as before lines existed.
        let items = raw.map { x in
            TBItemEstimate(name: x["name"] as? String ?? "Item", portion: x["portion"] as? String ?? "",
                           grams: number(x["grams"]), kcal: number(x["kcal"]), protein: number(x["protein_g"]),
                           carbs: number(x["carbs_g"]), fat: number(x["fat_g"]), sugar: number(x["sugar_g"]),
                           note: x["note"] as? String ?? "",
                           group: (x["group"] as? String).map { $0.trimmingCharacters(in: .whitespaces) }
                               .flatMap { $0.isEmpty ? nil : $0 } ?? name)
        }
        return TBMealEstimate(mealName: name, items: items, notes: o["notes"] as? String ?? "")
    }
}

// MARK: - Screens

/// The system camera, returning one photo.
struct TBCameraPicker: UIViewControllerRepresentable {
    var onPhoto: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: TBCameraPicker
        init(_ parent: TBCameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPhoto(img) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

/// Photo and/or description in, itemised estimate out; correct it with follow-ups or by editing items,
/// then pick which items to log.
struct TBAIEstimateView: View {
    var day: Date
    /// Open the camera straight away (the "Snap a meal" shortcut).
    var startWithCamera = false
    /// Open the photo library straight away (the widget's Gallery button).
    var startWithGallery = false
    /// Photos already taken (the widget's Snap opens the camera first and lands here with them).
    var photos: [UIImage] = []
    /// Photos already picked from the library (the widget's Gallery), loaded on arrival.
    var photoPicks: [PhotosPickerItem] = []
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var picks: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var description = ""
    @State private var running = false
    @State private var task: Task<Void, Never>?
    @State private var result: TBMealEstimate?
    /// Follow-up corrections sent with every re-estimate, oldest first.
    @State private var corrections: [String] = []
    @State private var correction = ""
    @State private var editingItem: TBItemEstimate?
    @State private var meal: TBMeal = .forTime()
    @State private var included: Set<UUID> = []
    @State private var error: String?
    @State private var showSettings = false
    @State private var showCamera = false
    @State private var openedCamera = false
    @State private var showLibrary = false
    /// The text field being typed in, so the keyboard can be put away.
    @FocusState private var typing: Field?

    enum Field { case description, correction }

    private static let maxPhotos = 4

    private var hasKey: Bool { TBAPIKeyStore.effectiveKey != nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                if !hasKey {
                    Section {
                        Text("No Anthropic API key set.").font(.footnote).foregroundColor(.tbMuted)
                        Button("Open AI settings") { showSettings = true }
                    }
                    .listRowBackground(Color.tbCard)
                }

                Section {
                    if TBCameraPicker.isAvailable {
                        Button { showCamera = true } label: {
                            Label(images.isEmpty ? "Take photo" : "Take another photo", systemImage: "camera")
                        }
                        .disabled(images.count >= Self.maxPhotos)
                    }
                    PhotosPicker(selection: $picks, maxSelectionCount: Self.maxPhotos, matching: .images) {
                        Label(images.isEmpty ? "Choose from photos" : "Choose from photos instead", systemImage: "photo.on.rectangle")
                    }
                    if !images.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                                    Image(uiImage: img).resizable().scaledToFill()
                                        .frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(alignment: .topTrailing) {
                                            Button { images.remove(at: i) } label: {
                                                Image(systemName: "xmark.circle.fill").font(.system(size: 20))
                                                    .symbolRenderingMode(.palette)
                                                    .foregroundStyle(Color.tbText, Color.tbBg.opacity(0.7))
                                            }
                                            .buttonStyle(.plain)
                                            .padding(4)
                                            .accessibilityLabel("Remove photo")
                                        }
                                }
                            }
                        }
                    }
                    TextField("Describe it (optional), e.g. chicken rice, extra chicken, less rice",
                              text: $description, axis: .vertical)
                        .lineLimit(2...5)
                        .focused($typing, equals: .description)
                } header: { Text("Meal") }
                .listRowBackground(Color.tbCard)

                Section {
                    Button {
                        corrections = []
                        run(refining: false)
                    } label: {
                        HStack {
                            if running { ProgressView().padding(.trailing, 6) }
                            Text(running ? "Estimating…" : (result == nil ? "Estimate" : "Estimate again")).font(.headline)
                        }
                    }
                    .disabled(running || !hasKey || (images.isEmpty && description.trimmingCharacters(in: .whitespaces).isEmpty))
                    if running {
                        Button("Cancel", role: .cancel) { task?.cancel(); running = false }
                    }
                }
                .listRowBackground(Color.tbCard)

                if let error {
                    Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear)
                }

                if let result {
                    Section {
                        if result.items.isEmpty {
                            Text("No food found.").foregroundColor(.tbMuted)
                        } else {
                            mealSummary(result)
                        }
                        Picker("Meal", selection: $meal) {
                            ForEach(TBMeal.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                        }
                    } footer: {
                        if !result.items.isEmpty {
                            Text("Each line below is logged as its own item. Move foods between lines, or tap a line's name to rename it.")
                        }
                    }
                    .listRowBackground(Color.tbCard)
                    .id("result")

                    // The lines the foods will be logged as.
                    let lines = TBFoodGrouping.order(result.items, line: \.group)
                    ForEach(lines, id: \.self) { line in
                        let onLine = result.items.filter { $0.group == line }
                        Section {
                            ForEach(onLine) { item in
                                itemRow(item, lines: lines, alone: onLine.count == 1)
                            }
                        } header: {
                            TBLineHeader(name: line,
                                         kcal: onLine.filter { included.contains($0.id) }.reduce(0) { $0 + $1.kcal }) {
                                rename(line, to: $0)
                            }
                        }
                        .listRowBackground(Color.tbCard)
                    }

                    // What the AI said: its assumptions about portions and what it couldn't see.
                    if !result.notes.isEmpty {
                        Section {
                            Label {
                                Text(result.notes).font(.subheadline).foregroundColor(.tbText)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "sparkles").foregroundColor(.tbGold)
                            }
                        } header: { Text("AI notes") }
                        .listRowBackground(Color.tbCard)
                    }

                    Section {
                        ForEach(Array(corrections.enumerated()), id: \.offset) { _, c in
                            Label(c, systemImage: "arrow.turn.down.right").font(.subheadline).foregroundColor(.tbMuted)
                        }
                        TextField("e.g. only half the rice, no topping", text: $correction, axis: .vertical)
                            .lineLimit(1...3)
                            .focused($typing, equals: .correction)
                        Button {
                            let c = correction.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !c.isEmpty else { return }
                            corrections.append(c)
                            correction = ""
                            run(refining: true)
                        } label: {
                            Label(running ? "Updating…" : "Update estimate", systemImage: "arrow.triangle.2.circlepath")
                                .font(.headline)
                        }
                        .disabled(running || correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: { Text("Correct it") }
                    .listRowBackground(Color.tbCard)

                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            // Swipe the form down to put the keyboard away; the keyboard's Done does it too.
            .scrollDismissesKeyboard(.interactively)
            // When an estimate lands, bring it into view.
            .onChange(of: running) { _, now in
                guard !now, result != nil else { return }
                withAnimation { proxy.scrollTo("result", anchor: .top) }
            }
            }
            .navigationTitle("AI estimate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to log") { addToLog() }
                        .disabled(result == nil || included.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = nil }.fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showSettings) { TBAISettingsView() }
            .sheet(item: $editingItem) { item in
                TBEstimateItemEditView(item: item) { edited in
                    guard var r = result, let i = r.items.firstIndex(where: { $0.id == edited.id }) else { return }
                    r.items[i] = edited
                    result = r
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                TBCameraPicker { img in
                    if images.count < Self.maxPhotos { images.append(img) }
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showLibrary, selection: $picks, maxSelectionCount: Self.maxPhotos, matching: .images)
            .onChange(of: picks) { _, newPicks in loadPhotos(newPicks) }
            .onAppear {
                meal = store.mealForNextAdd ?? .forTime()
                if images.isEmpty, picks.isEmpty {
                    if !photos.isEmpty { images = photos } else if !photoPicks.isEmpty { picks = photoPicks }
                }
                if startWithGallery, !openedCamera {
                    openedCamera = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        showLibrary = true
                    }
                } else if startWithCamera, !openedCamera, TBCameraPicker.isAvailable {
                    openedCamera = true
                    // Wait for this sheet to finish sliding up; presenting during it is dropped.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        showCamera = true
                    }
                }
            }
        }
    }

    /// Tick to include it in the log; tap the rest of the row to edit it; the arrows move it to another line.
    private func itemRow(_ item: TBItemEstimate, lines: [String], alone: Bool) -> some View {
        HStack(alignment: .top) {
            Button { toggle(item.id) } label: {
                Image(systemName: included.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(included.contains(item.id) ? .tbGold : .tbMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(included.contains(item.id) ? "Included" : "Not included")
            Button { editingItem = item } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).foregroundColor(.tbText)
                        tbMacroText(item.portion, item.protein, item.carbs, item.fat, item.sugar).font(.caption).monospacedDigit()
                        if !item.note.isEmpty { Text(item.note).font(.caption2).foregroundColor(.tbMuted) }
                    }
                    Spacer()
                    Text("\(tbFmt0(item.kcal)) kcal").monospacedDigit().foregroundColor(.tbGold)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            TBMoveToLineMenu(current: item.group, lines: lines, alone: alone) { move(item, to: $0) }
        }
    }

    /// Moves a food to the end of another line, or onto a new line of its own at the bottom.
    private func move(_ item: TBItemEstimate, to line: String?) {
        guard var r = result, let i = r.items.firstIndex(where: { $0.id == item.id }) else { return }
        let taken = TBFoodGrouping.order(r.items, line: \.group)
        var moved = r.items.remove(at: i)
        moved.group = line ?? TBFoodGrouping.freshName(moved.name, taken: taken)
        if let line, let last = r.items.lastIndex(where: { $0.group == line }) {
            r.items.insert(moved, at: last + 1)
        } else {
            r.items.append(moved)
        }
        result = r
    }

    private func rename(_ line: String, to name: String) {
        guard var r = result else { return }
        for i in r.items.indices where r.items[i].group == line { r.items[i].group = name }
        result = r
    }

    private func toggle(_ id: UUID) {
        if included.contains(id) { included.remove(id) } else { included.insert(id) }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        Task { @MainActor in
            var loaded: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    loaded.append(img)
                }
            }
            images = loaded
        }
    }

    /// `refining` sends the current estimate and the corrections along, so Claude adjusts it.
    private func run(refining: Bool) {
        guard let key = TBAPIKeyStore.effectiveKey else { showSettings = true; return }
        error = nil
        running = true
        typing = nil
        let shots = images
        let desc = description
        let model = TBAISettings.model
        let previous = refining ? result : nil
        let fixes = refining ? corrections : []
        task = Task { @MainActor in
            do {
                let encoded = shots.compactMap { TBPhotoEstimator.encode($0) }
                let meal = try await TBPhotoEstimator.estimate(apiKey: key, model: model, images: encoded, description: desc,
                                                               previous: previous, corrections: fixes)
                guard !Task.isCancelled else { return }
                result = meal
                included = Set(meal.items.map(\.id))
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            running = false
        }
    }

    /// The meal as one row: name, item count, total calories and macros of the ticked items.
    private func mealSummary(_ result: TBMealEstimate) -> some View {
        let chosen = result.items.filter { included.contains($0.id) }
        let n = chosen.count
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(result.mealName).font(.headline).foregroundColor(.tbText)
                tbMacroText(n == result.items.count ? "\(n) item\(n == 1 ? "" : "s")" : "\(n) of \(result.items.count) items",
                            chosen.reduce(0) { $0 + $1.protein }, chosen.reduce(0) { $0 + $1.carbs },
                            chosen.reduce(0) { $0 + $1.fat }, chosen.reduce(0) { $0 + $1.sugar })
                    .font(.caption).monospacedDigit()
            }
            Spacer()
            Text("\(tbFmt0(chosen.reduce(0) { $0 + $1.kcal })) kcal")
                .font(.headline).monospacedDigit().foregroundColor(.tbGold)
        }
    }

    /// Logs each line of ticked items as its own item: a lone food as itself, several with their breakdown.
    private func addToLog() {
        guard let result else { return }
        let chosen = result.items.filter { included.contains($0.id) }
        guard !chosen.isEmpty else { return }
        for line in TBFoodGrouping.order(chosen, line: \.group) {
            let parts = chosen.filter { $0.group == line }.map {
                TBLogPart(name: $0.name, amount: $0.portion, kcal: $0.kcal, protein: $0.protein,
                          carbs: $0.carbs, fat: $0.fat, sugar: $0.sugar)
            }
            store.add(TBFoodGrouping.entry(name: line, parts: parts, meal: meal), on: day)
        }
        dismiss()
    }
}

/// API key and model choice for AI estimates.
struct TBAISettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var saved = TBAPIKeyStore.get() != nil
    @State private var model = TBAISettings.model

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !saved && TBAPIKeyStore.coachKey != nil {
                        Label("Using your Coach's Anthropic key", systemImage: "checkmark.seal.fill").foregroundColor(.tbProteinC)
                    }
                    if saved {
                        HStack {
                            Label("API key saved", systemImage: "checkmark.seal.fill").foregroundColor(.tbProteinC)
                            Spacer()
                            Button("Remove", role: .destructive) { TBAPIKeyStore.clear(); saved = false }
                        }
                    }
                    SecureField(saved ? "Replace with a new key" : "sk-ant-…", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: { Text("Anthropic API key") }
                .listRowBackground(Color.tbCard)

                Section {
                    Picker("Model", selection: $model) {
                        ForEach(TBAIModel.allCases) { m in
                            VStack(alignment: .leading) {
                                Text(m.label)
                                Text(m.blurb).font(.caption).foregroundColor(.tbMuted)
                            }
                            .tag(m)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: { Text("Model") }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("AI settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !k.isEmpty { saved = TBAPIKeyStore.set(k) }
                        TBAISettings.model = model
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Edit one AI-estimated item before logging: name, portion (scales the nutrition) and nutrition.
struct TBEstimateItemEditView: View {
    @Environment(\.dismiss) private var dismiss
    let item: TBItemEstimate
    var onSave: (TBItemEstimate) -> Void

    @State private var name = ""
    @State private var portion = ""
    @State private var scale = 1.0
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var sugar = ""

    private static let scales: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    private func parse(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                }
                .listRowBackground(Color.tbCard)

                Section("Portion") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.scales, id: \.self) { s in
                                Button { apply(s) } label: {
                                    Text("×\(tbNum(s))").font(.subheadline.weight(.semibold)).monospacedDigit()
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(Capsule().fill(s == scale ? Color.tbGold : Color.tbCardAlt))
                                        .foregroundColor(s == scale ? .tbOnGold : .tbText)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    TextField("Portion", text: $portion)
                }
                .listRowBackground(Color.tbCard)

                Section("Nutrition") {
                    row("Calories", $kcal, "kcal")
                    row("Protein", $protein, "g")
                    row("Carbs", $carbs, "g")
                    row("Fat", $fat, "g")
                    row("Sugar", $sugar, "g")
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var e = item
                        e.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? item.name : name
                        e.portion = portion
                        e.kcal = parse(kcal) ?? item.kcal
                        e.protein = parse(protein) ?? 0
                        e.carbs = parse(carbs) ?? 0
                        e.fat = parse(fat) ?? 0
                        e.sugar = parse(sugar) ?? 0
                        e.grams = item.grams * scale
                        onSave(e)
                        dismiss()
                    }
                    .disabled(parse(kcal) == nil)
                }
            }
            .onAppear {
                name = item.name
                portion = item.portion
                apply(1)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, _ value: Binding<String>, _ unit: String) -> some View {
        TBFieldRow(title: title, text: value, unit: unit)
    }

    private func apply(_ s: Double) {
        scale = s
        portion = s == 1 ? item.portion : "\(tbNum(s)) × \(item.portion)"
        func f(_ v: Double) -> String { tbNum((v * s * 10).rounded() / 10) }
        kcal = tbNum((item.kcal * s).rounded())
        protein = f(item.protein); carbs = f(item.carbs); fat = f(item.fat); sugar = f(item.sugar)
    }
}
