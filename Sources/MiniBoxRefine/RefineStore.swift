import Foundation
import MiniBoxCore
import Observation

/// Persistent template catalog and recent refinement history scoped under `minibox.refine.*` (Rule R06).
@MainActor
@Observable
public final class RefineStore {
    public static let shared = RefineStore()

    public static let templatesKey = "minibox.refine.templates"
    public static let historyKey = "minibox.refine.history"
    public static let defaultEngineKey = "minibox.refine.defaultEngine"
    public static let maxHistoryItems = 100

    public private(set) var templates: [RefineTemplate] = []
    public private(set) var history: [RefineHistoryItem] = []
    public var globalEngineOverride: RefineEnginePreference? {
        didSet {
            if let globalEngineOverride {
                defaults.set(globalEngineOverride.rawValue, forKey: Self.defaultEngineKey)
            } else {
                defaults.removeObject(forKey: Self.defaultEngineKey)
            }
        }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.globalEngineOverride = defaults.string(forKey: Self.defaultEngineKey)
            .flatMap(RefineEnginePreference.init(rawValue:))
        loadTemplates()
        loadHistory()
    }

    public var builtInTemplates: [RefineTemplate] {
        templates
            .filter(\.isBuiltIn)
            .sorted { ($0.hotkeySlot ?? 99) < ($1.hotkeySlot ?? 99) }
    }

    public var customTemplates: [RefineTemplate] {
        templates.filter { !$0.isBuiltIn }
    }

    public func template(forSlot slot: Int) -> RefineTemplate? {
        builtInTemplates.first { $0.hotkeySlot == slot }
    }

    public func matchingTemplates(query: String) -> [RefineTemplate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return builtInTemplates + customTemplates
        }
        let needle = trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        return (builtInTemplates + customTemplates).filter { item in
            let haystack = [item.name, item.tagline, item.category.title]
                .joined(separator: " ")
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            return haystack.contains(needle)
        }
    }

    public func saveTemplate(_ template: RefineTemplate) {
        var cleaned = template
        cleaned.name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.tagline = template.tagline.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.systemPrompt = template.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.name.isEmpty, !cleaned.systemPrompt.isEmpty else { return }
        loadTemplates()

        if let idx = templates.firstIndex(where: { $0.id == cleaned.id }) {
            templates[idx] = cleaned
        } else {
            templates.append(cleaned)
        }
        persistTemplates()
    }

    public func deleteTemplate(id: String) {
        loadTemplates()
        guard let existing = templates.first(where: { $0.id == id }), !existing.isBuiltIn else { return }
        templates.removeAll { $0.id == id }
        persistTemplates()
    }

    public func resetBuiltIns() {
        let customs = customTemplates
        templates = RefineTemplate.builtIns + customs
        persistTemplates()
    }

    /// The Veto and the Apresentação have the same list: what the other one saved meanwhile must not be lost.
    public func reload() { loadTemplates(); loadHistory() }

    public func recordHistory(_ item: RefineHistoryItem) {
        loadHistory()
        history.insert(item, at: 0)
        if history.count > Self.maxHistoryItems {
            history = Array(history.prefix(Self.maxHistoryItems))
        }
        persistHistory()
    }

    public func removeHistory(_ id: UUID) {
        loadHistory()
        history.removeAll { $0.id == id }
        persistHistory()
    }

    public func clearHistory() {
        history = []
        defaults.removeObject(forKey: Self.historyKey)
    }

    // MARK: - Persistence

    private func loadTemplates() {
        if let data = defaults.data(forKey: Self.templatesKey),
           let decoded = try? JSONDecoder().decode([RefineTemplate].self, from: data),
           !decoded.isEmpty {
            // Merge any new built-ins added in newer app versions while preserving user edits & custom templates.
            var byID = Dictionary(uniqueKeysWithValues: decoded.map { ($0.id, $0) })
            var merged: [RefineTemplate] = RefineTemplate.builtIns.map { builtIn in
                if var edited = byID.removeValue(forKey: builtIn.id) {
                    edited.isBuiltIn = true
                    edited.hotkeySlot = builtIn.hotkeySlot
                    return edited
                }
                return builtIn
            }
            let remainingCustoms = decoded.filter { !$0.isBuiltIn && byID[$0.id] != nil }
            merged.append(contentsOf: remainingCustoms)
            templates = merged
        } else {
            templates = RefineTemplate.builtIns
        }
    }

    private func persistTemplates() {
        if let data = try? JSONEncoder().encode(templates) {
            defaults.set(data, forKey: Self.templatesKey)
        }
    }

    private func loadHistory() {
        if let data = defaults.data(forKey: Self.historyKey),
           let decoded = try? JSONDecoder().decode([RefineHistoryItem].self, from: data) {
            history = Array(decoded.prefix(Self.maxHistoryItems))
        } else {
            history = []
        }
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Self.historyKey)
        }
    }
}
