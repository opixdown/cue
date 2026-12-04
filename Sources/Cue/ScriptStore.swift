import Foundation

struct Script: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var text: String
    var updated = Date()
    var position = 0

    var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }

    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Untitled script" : t
    }
}

/// The script library, saved as JSON in Application Support/Cue.
@MainActor
final class ScriptStore: ObservableObject {
    @Published private(set) var scripts: [Script] = []
    @Published var selectedID: UUID? {
        didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: "selectedScript") }
    }

    private let fileURL: URL
    private var pendingSave: DispatchWorkItem?

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cue", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("scripts.json")

        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Script].self, from: data) {
            scripts = saved
        }
        if scripts.isEmpty { seed() }

        let savedID = UserDefaults.standard.string(forKey: "selectedScript").flatMap(UUID.init(uuidString:))
        selectedID = scripts.contains(where: { $0.id == savedID }) ? savedID : scripts.first?.id
    }

    var selected: Script? { scripts.first { $0.id == selectedID } }

    @discardableResult
    func add(title: String = "", text: String = "") -> UUID {
        let script = Script(title: title, text: text)
        scripts.insert(script, at: 0)
        selectedID = script.id
        scheduleSave()
        return script.id
    }

    func delete(_ id: UUID) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts.remove(at: index)
        if scripts.isEmpty { add() }
        if selectedID == id { selectedID = scripts[min(index, scripts.count - 1)].id }
        scheduleSave()
    }

    func update(_ id: UUID?, title: String? = nil, text: String? = nil, position: Int? = nil) {
        guard let id, let i = scripts.firstIndex(where: { $0.id == id }) else { return }
        var s = scripts[i]
        if let title { s.title = title }
        if let text { s.text = text }
        if let position { s.position = position }
        if title != nil || text != nil { s.updated = Date() }
        guard s != scripts[i] else { return }
        scripts[i] = s
        scheduleSave()
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let data = try? JSONEncoder().encode(scripts) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func seed() {
        // Carry over a script written in the first version of Cue.
        if let old = UserDefaults.standard.string(forKey: "script"), old != PrompterModel.sampleScript {
            scripts.append(Script(title: "My script", text: old))
        }
        scripts.append(Script(title: "Welcome to Cue", text: PrompterModel.sampleScript))
        saveNow()
    }
}
