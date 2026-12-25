import AppKit
import MiniBoxCore
import SwiftUI

enum PrismModelSwitcherSearch {
    static let recentKey = "minibox.prism.recentModels"

    // Persist identifiers only. Always use the live catalog for credentials and availability.
    static func remember(_ profile: PrismProfile, defaults: UserDefaults = .standard) {
        let id = "\(profile.backend.rawValue):\(profile.model)"
        let previous = defaults.stringArray(forKey: recentKey) ?? []
        defaults.set([id] + previous.filter { $0 != id }.prefix(2), forKey: recentKey)
    }

    static func prioritize(_ rows: [Row], recent: [String], active: PrismProfile) -> [Row] {
        let current = "\(active.backend.rawValue):\(MiniBoxSplashTier.from(profile: active)?.defaultModelID ?? active.model)"
        var remaining = rows
        var first: [Row] = []
        // Return switches back to the previous model instead of reselecting the active one.
        for id in recent.filter({ $0 != current }) + recent.filter({ $0 == current }) {
            guard let index = remaining.firstIndex(where: { $0.id == id }) else { continue }
            var row = remaining.remove(at: index)
            row.isRecent = true
            first.append(row)
        }
        return first + remaining
    }

    enum Category: String, CaseIterable {
        case all = "Todos"
        case otherMac = "Outro Mac"
        case mac = "Neste Mac"
        case pi = "Pi"
        case cli = "CLIs"
        case cloud = "Nuvem"

        var title: String {
            switch self {
            case .all: L("Todos")
            case .otherMac: L("Outro Mac")
            case .mac: L("Neste Mac")
            case .pi, .cli: rawValue
            case .cloud: L("Nuvem")
            }
        }

        var sectionTitle: String {
            switch self {
            case .all: L("Todos")
            case .otherMac: L("\(MiniBoxPrivateEndpoint.preferredFlashProfile().map { MiniBoxAIOrder.name(of: $0) } ?? L("Outro Mac")) · Rede Privada")
            case .mac: L("Neste Mac · Local")
            case .pi: "Pi · CLI"
            case .cli: L("Outros CLIs")
            case .cloud: L("Nuvem · API")
            }
        }

        var symbolName: String {
            switch self {
            case .all: "square.grid.2x2"
            case .otherMac: "desktopcomputer"
            case .mac: "cpu"
            case .pi: "terminal"
            case .cli: "apple.terminal"
            case .cloud: "cloud"
            }
        }

        var accentColor: Color {
            switch self {
            case .all: MiniBoxTheme.Obsidian.muted
            case .otherMac: MiniBoxTheme.Focus.ring
            case .mac: MiniBoxTheme.PlaceAccent.snapshot.color
            case .pi: MiniBoxTheme.PlaceAccent.chat.color
            case .cli: MiniBoxTheme.Obsidian.muted
            case .cloud: MiniBoxTheme.PlaceAccent.radar.color
            }
        }
    }

    struct Row: Identifiable {
        let backend: MiniBoxAIBackend
        let model: MiniBoxModelOption
        var tier: MiniBoxSplashTier?
        var missingKey = false
        /// Only what is missing: the settings have no field for the key of most of these providers.
        var keyHint: String? { missingKey ? L("Falta a chave de \(backend.shortName)") : nil }
        var isRecent = false
        /// A server on another Mac of the user, such as a larger one. It is not a cloud.
        var isOwnServer = false
        /// Private deep-thinking Pi agentic loop (runs on this Mac in the open workspace, using another private Mac or local A3B Q4 offline).
        var isLocalDeepPi = false

        var id: String { "\(backend.rawValue):\(model.id)" }
        var category: Category {
            if isOwnServer { return .otherMac }
            if isLocalDeepPi || backend.isLocal { return .mac }
            if backend == .piCLI { return .pi }
            if backend.usesHTTP { return .cloud }
            return .cli
        }
        var provider: String { isOwnServer ? MiniBoxPrivateEndpoint.preferredFlashProfile().map { MiniBoxAIOrder.name(of: $0) } ?? L("Outro Mac") : isLocalDeepPi ? L("Neste Mac") : backend.shortName }
        var quant: String? { isLocalDeepPi ? "Q8→Q4" : MiniBoxAIProfile.quantTag(model.id) }
        var name: String { isOwnServer ? Self.shortName(model.id) : model.displayName }

        /// "org/Qwen3.8-Flash-Next-GSQ-…-GGUF:IQ3_S" reads as "Qwen3.8 Flash Next".
        static func shortName(_ id: String) -> String {
            let build: Set<String> = ["gsq", "rco", "gguf", "mlx", "mtp", "uncensored", "abliterated", "aggressive"]
            let words = (id.split(separator: "/").last.map(String.init) ?? id).split(separator: ":").first.map(String.init) ?? id
            let kept = words.split(separator: "-").prefix { !build.contains($0.lowercased()) }
            return kept.isEmpty ? words : kept.joined(separator: " ")
        }

        init(backend: MiniBoxAIBackend, model: MiniBoxModelOption, missingKey: Bool = false) {
            self.backend = backend
            self.model = model
            self.missingKey = missingKey
        }

        init(tier: MiniBoxSplashTier) {
            self.init(backend: .splashLocal, model: .init(id: tier.defaultModelID, displayName: tier.displayName))
            self.tier = tier
        }

        static var localDeepPi: Row {
            var row = Row(
                backend: .piCLI,
                model: .init(id: MiniBoxAIProfile.localDeepPiModelID, displayName: L("Pi Agêntico"))
            )
            row.isLocalDeepPi = true
            return row
        }
    }

    // Keep provider and catalog order within each rank, including an unfiltered search.
    static func filter(_ rows: [Row], query: String, category: Category = .all) -> [Row] {
        let candidates = rows.filter { row in
            category == .all || row.category == category || (category == .pi && row.isLocalDeepPi)
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return candidates }
        return candidates.compactMap { row -> (Int, Row)? in
            let quant = row.quant?.lowercased() ?? ""
            let alias: String
            if row.isLocalDeepPi {
                alias = "profunda deep pi agentico loop q8 a3b q4 mac local pasta workspace"
            } else {
                switch row.category {
                case .otherMac: alias = "outro mac rede servidor"
                case .mac: alias = "mac local splash"
                case .pi: alias = "pi cli"
                case .cli: alias = "cli mcp"
                case .cloud: alias = "nuvem cloud api"
                case .all: alias = ""
                }
            }
            let names = [row.tier?.rawValue ?? (row.isLocalDeepPi ? "deep" : ""), row.provider.lowercased(), quant,
                         row.model.displayName.lowercased(), row.model.id.lowercased()]
            if names.contains(term) { return (0, row) }
            if names.contains(where: { !$0.isEmpty && $0.hasPrefix(term) }) { return (1, row) }
            // Prefix-only provider matches keep "pi" distinct from "API" and "Anthropic".
            let providerWords = (row.backend.displayName.lowercased() + " " + alias)
                .split { !$0.isLetter && !$0.isNumber }
            if (term.count >= 2 && !quant.isEmpty && quant.contains(term))
                || (term.count >= 3 && names.suffix(2).contains(where: { $0.contains(term) }))
                || providerWords.contains(where: { $0.hasPrefix(term) })
                || row.category.rawValue.lowercased().contains(term) || row.category.title.lowercased().contains(term) { return (2, row) }
            return nil
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

struct PrismModelCommandOverlay: View {
    private typealias Search = PrismModelSwitcherSearch
    private enum Field { case search, model, endpoint, command }

    @Environment(\.miniboxScale) private var metrics
    let window: ChatWindowState
    private var session: PrismCardSession { window.session }
    private func dismiss() { window.showModelSwitcherPopover = false }
    private let splash = MiniBoxSplashTierState.shared
    private let catalog = MiniBoxModelCatalog.shared

    @State private var connected: [MiniBoxCLI] = []
    @State private var query = ""
    @State private var category = Search.Category.all
    @State private var selection: String?
    @State private var custom: PrismProfile?
    @FocusState private var focus: Field?

    private var active: PrismProfile { session.effectiveProfile }
    /// The user's own server stays in the list also while another model is active.
    private let ownServer = MiniBoxPrivateEndpoint.preferredFlashProfile()

    private func profile(for backend: MiniBoxAIBackend) -> PrismProfile {
        if backend == active.backend {
            return session.resolvedExecutionProfile(for: session.chatMode.routingTier)
        }
        if backend == .openAICompatible, var server = ownServer {
            server.effort = active.effort
            return server
        }
        return PrismProfile(backend: backend, effort: active.effort)
    }

    private func state(for profile: PrismProfile) -> MiniBoxProviderModelsState {
        catalog.state(for: profile.backend, endpointURL: profile.endpointURL,
                      apiKey: profile.apiKey, apiKeyEnvVar: profile.apiKeyEnvVar)
    }

    private func refresh(_ backend: MiniBoxAIBackend, force: Bool) async {
        guard backend.usesHTTP else { return }
        let profile = profile(for: backend)
        await catalog.refreshModels(for: backend, endpointURL: profile.endpointURL,
                                    apiKey: profile.apiKey, apiKeyEnvVar: profile.apiKeyEnvVar, force: force)
    }

    private var piInstalled: Bool { MiniBoxCLI.resolve("pi") != nil }

    private var results: [Search.Row] {
        let providers: [MiniBoxAIBackend] = [
            .openAICompatible, .splashLocal, .ollama, .lmStudio, .piCLI, .codexCLI, .claudeCLI, .geminiCLI, .cursorCLI, .antigravityCLI, .customCLI,
            .openAI, .anthropic, .gemini, .grok, .openRouter
        ]
        var rows: [Search.Row] = []
        if splash.installedTiers.contains(.fast) {
            rows.append(Search.Row(tier: .fast))
            if piInstalled {
                rows.append(.localDeepPi)
            }
        }
        if splash.installedTiers.contains(.deep) && !piInstalled {
            rows.append(Search.Row(tier: .deep))
        }
        for backend in providers {
            let profile = profile(for: backend)
            let missing = backend.requiresAPIKey && !connected.contains { $0.cloud == backend } && profile.resolvedAPIKey() == nil
            var options = state(for: profile).models
            let isOwnServer = MiniBoxPrivateEndpoint.isRemote(profile)
            if backend == active.backend || isOwnServer, !profile.model.isEmpty, !options.contains(where: { $0.id == profile.model }) {
                options.insert(MiniBoxModelOption(id: profile.model), at: 0)
            }
            for model in options {
                if backend == .splashLocal, !splash.installedTiers.isEmpty {
                    var candidate = profile
                    candidate.model = model.id
                    if MiniBoxSplashTier.from(profile: candidate) != nil { continue }
                }
                var row = Search.Row(backend: backend, model: model, missingKey: missing)
                row.isOwnServer = isOwnServer
                rows.append(row)
            }
        }
        let filtered = Search.filter(rows, query: query, category: category)
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return filtered }
        return Search.prioritize(filtered, recent: UserDefaults.standard.stringArray(forKey: Search.recentKey) ?? [],
                                 active: active)
    }

    var body: some View {
        let rows = results
        let choices = rows.filter(canSelect)
        let selected = choices.first { $0.id == selection } ?? choices.first
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        VStack(spacing: 0) {
            searchHeader
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            filters
            if let draft = Binding($custom) {
                customEditor(draft)
            } else {
                modelList(rows, selected: selected?.id)
            }
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            effortStrip
            footer
        }
        .buttonStyle(.plain)
        .font(metrics.font(.callout))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // The popover glass of every panel: it follows Vidro, Fosco and Sólido.
        .background { ChatFloatingGlass() }
        .clipShape(shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
        .onAppear {
            focus = .search
            window.handleModelKey = handleKey
        }
        .onDisappear { window.handleModelKey = nil }
        .task { await splash.refresh() }
        .task { connected = await MiniBoxCLI.connected() }
        .task(id: active.backend) { await refresh(active.backend, force: false) }
        .task { if ownServer != nil { await refresh(.openAICompatible, force: false) } }
        .onChange(of: query) { selection = nil; custom = nil }
        .onExitCommand(perform: dismiss)
    }

    private func canSelect(_ row: Search.Row) -> Bool {
        row.tier == nil || splash.switchingTo == nil
    }

    private func handleKey(_ code: UInt16) -> Bool {
        // Return, keypad Enter, Down and Up. Read the live selection even during a catalog refresh.
        guard custom == nil, [36, 76, 125, 126].contains(code) else { return false }
        let choices = results.filter(canSelect)
        guard !choices.isEmpty else { return true }
        let index = choices.firstIndex { $0.id == selection } ?? 0
        if code == 36 || code == 76 {
            apply(choices[index])
        } else {
            let step = code == 125 ? 1 : -1
            selection = choices[(index + step + choices.count) % choices.count].id
        }
        return true
    }

    private var searchHeader: some View {
        HStack(spacing: metrics.space(9)) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("Buscar modelo, provedor ou CLI"), text: $query, prompt: Text(""))
                .textFieldStyle(.plain)
                .font(metrics.font(13, weight: .medium))
                .focused($focus, equals: .search)
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text(L("Buscar modelo ou origem… (outro mac, pi, codex, opus)"))
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.35)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            KeycapPill("Esc", compact: true)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                    .background(MiniBoxTheme.Obsidian.pressed, in: Circle()).contentShape(Circle())
            }.miniBoxIconLabel(name: L("Fechar"), shortcut: "Esc", side: .bottom)
        }
        .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(12))
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: metrics.space(6)) {
                ForEach(Search.Category.allCases, id: \.self) { group in
                    MiniBoxPopoverSegment(
                        group.rawValue,
                        selected: category == group,
                        accent: group == .all ? prismAccent : group.accentColor
                    ) {
                        category = group
                        selection = nil
                        custom = nil
                        focus = .search
                    }
                }
            }
            .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(8))
        }
    }

    private func modelList(_ rows: [Search.Row], selected: String?) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(4)) {
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let recent = rows.filter(\.isRecent)
                    let showsSplash = (category == .all || category == .mac) && !splash.installedTiers.isEmpty
                        && (rows.contains(where: { $0.tier != nil || $0.isLocalDeepPi }) || term == "fast" || term == "deep" || term == "profunda")
                    let nonRecent = rows.filter { row in
                        !row.isRecent && row.tier == nil && (!row.isLocalDeepPi || !showsSplash)
                    }
                    let splashSelected = recent.contains { $0.id == selected } ? nil : selected
                    let splashCardCount = (splash.installedTiers.contains(.fast) ? 1 : 0)
                        + ((splash.installedTiers.contains(.fast) && piInstalled) || splash.installedTiers.contains(.deep) ? 1 : 0)

                    if !recent.isEmpty {
                        recentStrip(recent, selected: selected).id("recent-models")
                    }

                    if category == .all && term.isEmpty {
                        let sections: [Search.Category] = [.otherMac, .mac, .pi, .cli, .cloud]
                        ForEach(sections, id: \.self) { section in
                            let items = nonRecent.filter { $0.category == section }
                            let includeSplash = section == .mac && showsSplash
                            if !items.isEmpty || includeSplash {
                                sectionHeader(section, count: items.count + (includeSplash ? splashCardCount : 0))
                                if includeSplash {
                                    splashStrip(selected: splashSelected).id("splash-tiers")
                                }
                                ForEach(items) { row in
                                    modelRow(row, selected: row.id == selected)
                                }
                            }
                        }
                    } else {
                        if showsSplash {
                            splashStrip(selected: splashSelected).id("splash-tiers")
                        }
                        ForEach(nonRecent) { row in
                            modelRow(row, selected: row.id == selected)
                        }
                    }
                    if rows.isEmpty {
                        Text(L("Nenhum modelo encontrado em \(category.title)"))
                            .foregroundStyle(.secondary).padding()
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, metrics.space(12)).padding(.bottom, metrics.space(8))
            }
            // The rows fade at the edges instead of being sliced by the divider.
            .mask { ChatScrollEdgeMask(height: metrics.space(12)) }
            .onChange(of: selected) { _, id in
                if let row = rows.first(where: { $0.id == id }) {
                    if row.isRecent { scroll.scrollTo("recent-models", anchor: .top) }
                    else if row.tier != nil || row.isLocalDeepPi { scroll.scrollTo("splash-tiers", anchor: .top) }
                    else { scroll.scrollTo(row.id) }
                }
            }
        }
    }

    private func sectionHeader(_ section: Search.Category, count: Int) -> some View {
        HStack(spacing: metrics.space(6)) {
            Image(systemName: section.symbolName)
                .font(metrics.iconFont(10, weight: .semibold))
                .foregroundStyle(section.accentColor)
            Text(section.sectionTitle)
                .font(metrics.font(11, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
            Spacer(minLength: 0)
            Text("\(count)")
                .font(metrics.font(10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
        }
        .padding(.horizontal, metrics.space(6))
        .padding(.top, metrics.space(8))
        .padding(.bottom, metrics.space(2))
    }

    private func recentStrip(_ rows: [Search.Row], selected: String?) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text(L("Recentes")).font(metrics.font(.caption)).foregroundStyle(.secondary)
            HStack(spacing: metrics.space(6)) {
                ForEach(rows) { row in
                    let quantSuffix = row.quant.map { " · \($0)" } ?? ""
                    let label = row.isLocalDeepPi
                        ? L("Pi Agêntico")
                        : row.tier.map { $0 == .fast ? L("Neste Mac · Qwen4 Q4") : L("Neste Mac · Qwen3.8 27B") }
                        ?? "\(row.provider) · \(row.name)\(quantSuffix)"
                    Button { apply(row) } label: {
                        HStack(spacing: metrics.space(4)) {
                            Image(systemName: row.category.symbolName)
                                .font(metrics.iconFont(10, weight: .semibold))
                                .foregroundStyle(row.category.accentColor)
                            Text(label).lineLimit(1).truncationMode(.middle)
                            if row.id == selected { Image(systemName: "return").accessibilityLabel(L("Enter para escolher")) }
                        }
                        .font(metrics.font(11, weight: .semibold))
                        .padding(.horizontal, metrics.space(8))
                        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(30))
                        .background(row.id == selected ? prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity) : MiniBoxTheme.Obsidian.pressed, in: Capsule())
                        .overlay(Capsule().strokeBorder(row.id == selected ? prismAccent.opacity(0.4) : .clear))
                    }
                    .disabled(!canSelect(row))
                    .miniBoxTooltip(row.id == selected ? label + L(" · Enter para escolher") : label)
                    .accessibilityAddTraits(row.id == selected ? .isSelected : [])
                }
            }
        }
        .padding(.bottom, metrics.space(4))
    }

    private func splashStrip(selected: String?) -> some View {
        let fastRow = Search.Row(tier: .fast)
        let fastInstalled = splash.installedTiers.contains(.fast)
        let fastResident = splash.activeTier == .fast && splash.switchingTo == nil && !active.isLocalDeepPiAgent
        let fastQuant = MiniBoxAIProfile.quantTag(MiniBoxSplashTier.fast.defaultModelID) ?? "Q4_K_M"

        let deepPiRow = Search.Row.localDeepPi
        let deepPiAvailable = fastInstalled && piInstalled
        let deepPiActive = active.isLocalDeepPiAgent

        return VStack(spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(8)) {
                Button { apply(fastRow) } label: {
                    MiniBoxPopoverCard(isSelected: selected == fastRow.id, accent: prismAccent) {
                        VStack(alignment: .leading, spacing: metrics.space(5)) {
                            HStack(spacing: metrics.space(5)) {
                                Image(systemName: "bolt.fill")
                                    .foregroundStyle(MiniBoxTheme.signalAmber)
                                Text(L("\(MiniBoxSplashTier.fast.displayName) · Direto"))
                                    .font(metrics.font(13, weight: .semibold))
                                Spacer(minLength: 0)
                                if fastResident {
                                    Circle().fill(MiniBoxTheme.signalGreen).frame(width: 7, height: 7)
                                        .accessibilityLabel(L("Modelo carregado neste Mac"))
                                }
                            }
                            Text(L("Neste Mac · \(fastQuant) · imediato · 1M ctx"))
                                .font(metrics.font(.caption)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(metrics.space(10))
                    }
                }
                .id(fastRow.id)
                .disabled(!fastInstalled || splash.switchingTo != nil)
                .miniBoxTooltip(fastResident ? L("Carregado neste Mac · ") + MiniBoxSplashTier.fast.summary : MiniBoxSplashTier.fast.summary)

                Button { apply(deepPiRow) } label: {
                    MiniBoxPopoverCard(isSelected: selected == deepPiRow.id || deepPiActive, accent: prismAccent) {
                        VStack(alignment: .leading, spacing: metrics.space(5)) {
                            HStack(spacing: metrics.space(5)) {
                                Image(systemName: "brain")
                                    .foregroundStyle(MiniBoxTheme.PlaceAccent.chat.color)
                                Text(L("Pi Agêntico"))
                                    .font(metrics.font(13, weight: .semibold))
                                Spacer(minLength: 0)
                                if deepPiActive {
                                    Circle().fill(MiniBoxTheme.signalGreen).frame(width: 7, height: 7)
                                        .accessibilityLabel(L("Motor Pi Agêntico ativo"))
                                }
                            }
                            Text(ownServer != nil ? L("Na pasta · várias etapas · só leitura") : L("A3B \(fastQuant) · várias etapas · só leitura"))
                                .font(metrics.font(.caption)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(metrics.space(10))
                    }
                }
                .id(deepPiRow.id)
                .disabled(!deepPiAvailable || splash.switchingTo != nil)
                .miniBoxTooltip(deepPiAvailable
                    ? L("Pi roda neste Mac na pasta aberta do Chat (lê o AGENTS.md e os arquivos, e não altera nem executa nada), com o seu outro Mac, ou com A3B \(fastQuant) neste quando ele não responde")
                    : L("Requer Pi CLI e Splash local instalados"))
            }
            Text(splash.statusMessage ?? (ownServer != nil
                ? L("Direto roda neste Mac · Pi Agêntico usa o seu outro Mac, ou A3B \(fastQuant) neste")
                : L("Neste Mac · mesmo A3B \(fastQuant), direto ou em loop agêntico")))
                .font(metrics.font(.caption)).foregroundStyle(.secondary)
        }
        .padding(.bottom, metrics.space(4))
    }

    private func modelRow(_ row: Search.Row, selected: Bool) -> some View {
        let backend = row.backend
        let current = backend == active.backend && row.model.id == active.model
            && (!row.isOwnServer || MiniBoxPrivateEndpoint.isRemote(active))
        let modelID = row.model.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = row.keyHint ?? (modelID.isEmpty ? row.provider : modelID)
        let symbol = row.category.symbolName
        let originTint = row.category.accentColor
        let badge = row.missingKey ? L("Sem chave") : current ? L("Ativo") : row.category.title
        return HStack(spacing: metrics.space(6)) {
            Button { apply(row) } label: {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: symbol)
                        .frame(width: metrics.icon(18))
                        .foregroundStyle(originTint)
                    if category == .all || category == .cli || category == .cloud {
                        Text(row.provider)
                            .font(metrics.font(12, weight: .medium))
                            .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    }
                    Text(row.name)
                        .font(metrics.font(13, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    if let quant = row.quant {
                        Text(quant)
                            .font(metrics.font(10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(originTint)
                            .padding(.horizontal, metrics.space(6))
                            .padding(.vertical, metrics.space(1))
                            .background(originTint.opacity(0.14), in: Capsule())
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                    if current { Image(systemName: "checkmark").foregroundStyle(MiniBoxTheme.signalGreen) }
                    Text(badge)
                        .font(metrics.font(10, weight: .semibold))
                        .foregroundStyle(row.missingKey ? MiniBoxTheme.signalAmber : current ? MiniBoxTheme.signalGreen : originTint)
                        .padding(.horizontal, metrics.space(8)).padding(.vertical, metrics.space(2))
                        .background((current ? MiniBoxTheme.signalGreen : originTint).opacity(0.14), in: Capsule())
                        .fixedSize()
                    if selected { Image(systemName: "return").foregroundStyle(.secondary).accessibilityLabel(L("Enter para escolher")) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(36))
                .contentShape(Rectangle())
            }
            .miniBoxTooltip(detail + (selected ? L(" · Enter para escolher") : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            if backend.usesHTTP {
                let loading = state(for: profile(for: backend)).isLoading
                Button { Task { await refresh(backend, force: true) } } label: {
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                    }
                }
                .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                .disabled(loading)
                .miniBoxIconLabel(name: loading ? L("Atualizando modelos de \(backend.shortName)…") : L("Atualizar modelos de \(backend.shortName)"))
            }
        }
        .padding(.horizontal, metrics.space(8))
        .background(selected ? prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity) : .clear,
                    in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
            .strokeBorder(selected ? prismAccent.opacity(0.4) : .clear))
    }

    private func apply(_ row: Search.Row) {
        if row.isLocalDeepPi {
            session.selectLocalDeepPiAgent()
        } else if let tier = row.tier {
            session.switchSplash(to: tier)
        } else {
            var next = profile(for: row.backend)
            next.model = row.model.id
            if (row.backend == .customCLI && next.customCommand.isEmpty)
                || (row.backend == .openAICompatible && active.backend != .openAICompatible && !row.isOwnServer) {
                edit(next)
                return
            }
            applyProfile(next)
        }
        dismiss()
    }

    private func applyProfile(_ profile: PrismProfile) {
        var next = profile
        if let tier = MiniBoxSplashTier.from(profile: next) {
            next.endpointURL = tier.endpointURL
        } else if next.backend == .splashLocal, next.model == "auto", MiniBoxSplashTier.from(profile: active) != nil {
            next.endpointURL = next.backend.defaultEndpointURL
        }
        session.setProfileOverride(next)
        Search.remember(next)
    }

    private func edit(_ profile: PrismProfile) {
        custom = profile.sanitizedForSessionStorage()
        focus = profile.backend == .customCLI ? .command : profile.backend == .openAICompatible ? .endpoint : .model
    }

    private func customEditor(_ draft: Binding<PrismProfile>) -> some View {
        let backend = draft.wrappedValue.backend
        return ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                Text(backend.displayName).font(metrics.font(.headline))
                if backend == .openAICompatible {
                    field("Endpoint URL", text: draft.endpointURL, target: .endpoint)
                } else if backend == .customCLI {
                    field(L("Comando CLI que lê stdin"), text: draft.customCommand, target: .command)
                }
                field(L("ID do modelo"), text: draft.model, target: .model)
            }
            .padding(.horizontal, metrics.space(14))
        }
        .onSubmit { finish() }
    }

    private func field(_ label: String, text: Binding<String>, target: Field) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(3)) {
            Text(label).font(metrics.font(.caption)).foregroundStyle(.secondary)
            MiniBoxPopoverCard {
                TextField(label, text: text).textFieldStyle(.plain)
                    .font(metrics.font(.mono)).padding(metrics.space(8))
                    .focused($focus, equals: target)
            }
        }
    }

    private func finish() {
        if var custom {
            custom.model = custom.model.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.endpointURL = custom.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.customCommand = custom.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !custom.model.isEmpty else { focus = .model; return }
            guard custom.backend != .customCLI || !custom.customCommand.isEmpty else { focus = .command; return }
            custom.effort = active.effort
            applyProfile(custom)
        }
        dismiss()
    }

    private var effortStrip: some View {
        let levels: [(PrismEffort, String)] = [(.low, PrismEffort.low.label), (.medium, PrismEffort.medium.label), (.high, PrismEffort.high.label), (.xhigh, PrismEffort.xhigh.label)]
        return HStack(spacing: metrics.space(6)) {
            Image(systemName: "brain").foregroundStyle(.secondary).miniBoxTooltip(L("Quanto pensar")).accessibilityLabel(L("Quanto pensar"))
            ForEach(levels, id: \.0) { effort, label in
                MiniBoxPopoverSegment(label, selected: active.effort == effort, accent: prismAccent) {
                    var profile = active
                    profile.effort = effort
                    session.setProfileOverride(profile)
                }
            }
        }
        .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(8))
    }

    private var footer: some View {
        HStack(spacing: metrics.space(9)) {
            Button {
                if custom == nil { edit(active) } else { custom = nil; focus = .search }
            } label: {
                Label(metrics.text > 1.35 ? "ID / URL" : L("ID / Endpoint customizado"),
                      systemImage: custom == nil ? "plus" : "minus")
            }
            Spacer(minLength: 0)
            if session.profileOverride != nil {
                Button(metrics.text > 1.35 ? L("Padrão") : L("Usar padrão de \(session.chatMode.title)")) {
                    session.setProfileOverride(nil)
                    custom = nil
                    focus = .search
                }
                .help(L("Remove a escolha manual e volta para o motor padrão do modo \(session.chatMode.title)"))
            }
            Button {
                let tier = session.chatMode.routingTier
                let current = session.resolvedExecutionProfile(for: tier)
                PrismConfigStore.shared.routing[tier] = current
                ToastHUD.shared.show(title: L("Padrão de \(session.chatMode.title) atualizado"), subtitle: current.badgeLabel,
                                     symbolName: "checkmark.circle.fill", accent: prismAccent)
            } label: { Image(systemName: "star") }
            .disabled(custom != nil)
            .miniBoxIconLabel(name: L("Salvar como padrão do modo \(session.chatMode.title)"))
            Button(L("Concluído"), action: finish).buttonStyle(ChatPrimaryButton()).help(L("Concluído (⌘M / Esc)"))
        }
        .font(metrics.font(12, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.5)
        .padding(.horizontal, metrics.space(14)).padding(.bottom, metrics.space(12))
    }
}
