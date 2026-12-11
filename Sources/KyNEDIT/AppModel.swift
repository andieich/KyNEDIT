import AVFoundation
import SwiftUI
import AppKit

/// Colonnes de la vue liste. `name` est toujours affichée (pas dans le menu de choix) ; les autres se
/// montrent/cachent et servent aussi de clé de tri, pour la grille comme pour la liste (`AppModel.sorted`).
enum ListColumn: String, CaseIterable, Identifiable {
    case name, kind, size, date, rating, label, tags, resolution, frameRate, codec, duration, iso, shutter, aperture
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .name: "list.name"; case .kind: "list.type"; case .size: "list.size"; case .date: "list.date"
        case .rating: "list.rating"; case .label: "list.label"; case .tags: "list.tags"
        // Réutilisent les clés déjà traduites de l'inspecteur/des filtres (même sens) plutôt que d'en dupliquer de nouvelles.
        case .resolution: "info.resolution"; case .frameRate: "filter.fps"; case .codec: "info.codec"; case .duration: "info.duration"
        case .iso: "info.iso"; case .shutter: "info.shutter"; case .aperture: "info.aperture"
        }
    }
}

/// Champs filtrables du panneau « à la Lightroom » (voir `AppModel.fieldFilters`). Pas de note/étiquette
/// ici : elles gardent leurs propres contrôles dédiés (étoiles, pastilles de couleur), déjà adaptés à leur
/// nature (un seuil minimum pour la note, pas un ensemble de valeurs comme les autres).
enum FilterField: String, CaseIterable, Identifiable {
    case resolution, frameRate, codec, iso, shutter, aperture, tags
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .resolution: "info.resolution"; case .frameRate: "filter.fps"; case .codec: "info.codec"
        case .iso: "info.iso"; case .shutter: "info.shutter"; case .aperture: "info.aperture"; case .tags: "inspector.tags"
        }
    }
}

@MainActor @Observable
final class AppModel {
    let catalog = Catalog()
    let thumbs: ThumbService
    let player: PlayerModel
    let exports = ExportQueue()
    let convert = ConvertModel()
    let offload = OffloadModel()
    let atelier: AtelierModel
    var tab: Tab = .explorer
    var queueNote: String?   // retour après « Ajouter à la file » (disparaît seul)
    var selected: Clip?
    var selection: Set<String> = []
    var selectedInfo: MediaInfo?
    var exchangeMessage: (text: String, url: URL, nle: NLE)?
    var meta: [String: ClipMeta] = [:]
    var ratingMin = 0 { didSet { refresh() } }
    var colorFilter = 0 { didSet { refresh() } }
    /// Filtre toujours visible (à côté des étoiles/couleurs) : ne montrer que la vidéo, le reste (images, audio)
    /// comme avant une fois désactivé.
    var videoOnly = false { didSet { refresh() } }
    /// Filtres « à la Lightroom » : un ensemble de valeurs choisies par champ (vide = pas de filtre sur ce
    /// champ). Plusieurs valeurs dans un même champ se combinent en OU (ex. 1080p OU 4K), les champs entre
    /// eux en ET - comme le panneau de filtre par métadonnées de Lightroom. Remplace les anciens filtres à
    /// valeur unique (résolution par palier, cadence exacte, un seul mot-clé) : ceux-ci ne se combinaient
    /// pas entre eux et n'auraient pas pu couvrir les nouveaux champs (codec, ISO, obturation, ouverture)
    /// sans dupliquer le même mécanisme pour chacun.
    var fieldFilters: [FilterField: Set<String>] = [:] { didSet { refresh() } }
    /// Mots-clés connus sous le dossier ouvert, pour peupler le menu de filtre par mot-clé (recalculés à chaque `refresh()`).
    var availableTags: [String] = []
    /// Inclut les sous-dossiers du dossier ouvert (vue à plat) ; désactivé par défaut, seul le dossier courant est listé.
    var includeSubfolders = false { didSet { refresh() } }
    /// Vrai si au moins un filtre (hors recherche libre) est actif : affiche les puces et le bouton de réinitialisation.
    var filtersActive: Bool { ratingMin > 0 || colorFilter > 0 || videoOnly || fieldFilters.values.contains { !$0.isEmpty } }
    /// Remet à zéro tous les filtres (note, étiquette, et chaque champ de `fieldFilters`) en un geste. La
    /// recherche libre (barre du haut) n'en fait pas partie : elle n'est pas affichée parmi les puces de filtre.
    func resetFilters() { ratingMin = 0; colorFilter = 0; videoOnly = false; fieldFilters = [:] }
    /// Valeur(s) de `clip` pour `field`, sous la forme affichée (celle montrée dans la colonne liste /
    /// l'inspecteur) : c'est aussi ce qui sert de clé de filtre, pour que cliquer une valeur du panneau de
    /// filtre et lire la même valeur dans une colonne désignent sans ambiguïté la même chose. Plusieurs
    /// valeurs seulement pour les mots-clés (un clip peut en avoir plusieurs) ; vide si pas encore sondé.
    func filterValues(_ field: FilterField, _ clip: Clip) -> [String] {
        let i = infoCache[clip.path]
        switch field {
        case .resolution: return (i?.width ?? 0) > 0 ? ["\(i!.width)×\(i!.height)"] : []
        case .frameRate: return (i?.fps ?? 0) > 0 ? [fpsText(i!.fps)] : []
        case .codec: return (i?.codec.isEmpty == false) ? [i!.codec] : []
        case .iso: return i?.iso.map { [$0] } ?? []
        case .shutter: return i?.shutter.map { [$0] } ?? []
        case .aperture: return i?.aperture.map { [$0] } ?? []
        case .tags: return metaFor(clip).tags
        }
    }
    /// Valeurs distinctes présentes sous le dossier pour `field`, avec leur nombre de clips - pour peupler
    /// le panneau de filtre. Compté sur les clips qui passent déjà tous les AUTRES filtres actifs (mais pas
    /// celui-ci), comme Lightroom : le nombre montré reste celui qu'on obtiendrait en choisissant cette
    /// valeur-là, pas celui d'avant tout filtre.
    func facetCounts(_ field: FilterField) -> [(value: String, count: Int)] {
        let scoped = baseClips.filter { clip in
            for (f, values) in fieldFilters where f != field && !values.isEmpty {
                if Set(filterValues(f, clip)).isDisjoint(with: values) { return false }
            }
            return true
        }
        var counts: [String: Int] = [:]
        for clip in scoped { for v in filterValues(field, clip) { counts[v, default: 0] += 1 } }
        return counts.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
    }
    /// Visibilité des trois panneaux annexes de l'Explorateur (persistée) : le panneau grille/liste lui-même
    /// n'a pas d'interrupteur, rien d'autre ne resterait à l'écran si on l'éteignait aussi.
    var showSidebar = (UserDefaults.standard.object(forKey: "showSidebar") as? Bool) ?? true { didSet { UserDefaults.standard.set(showSidebar, forKey: "showSidebar") } }
    var showInspector = (UserDefaults.standard.object(forKey: "showInspector") as? Bool) ?? true { didSet { UserDefaults.standard.set(showInspector, forKey: "showInspector") } }
    var showPlayer = (UserDefaults.standard.object(forKey: "showPlayer") as? Bool) ?? true { didSet { UserDefaults.standard.set(showPlayer, forKey: "showPlayer") } }
    /// Dernière taille fixée à la main par l'utilisateur pour chacune des quatre poignées NSSplitView de
    /// l'Explorateur (persistée) : nil tant qu'il n'a jamais touché celle-là, et alors seulement ContentView
    /// retombe sur une valeur calculée par défaut (220/300/276, ou le rapport natif du clip pour l'aperçu).
    /// Réappliquée à chaque fois que le panneau concerné redevient visible - changement d'onglet compris,
    /// avant quoi NSSplitView, recréé de zéro, oubliait la taille voulue (voir ContentView.pin*).
    var sidebarWidth = UserDefaults.standard.object(forKey: "sidebarWidth") as? Double { didSet { UserDefaults.standard.set(sidebarWidth, forKey: "sidebarWidth") } }
    var inspectorWidth = UserDefaults.standard.object(forKey: "inspectorWidth") as? Double { didSet { UserDefaults.standard.set(inspectorWidth, forKey: "inspectorWidth") } }
    var playerHeight = UserDefaults.standard.object(forKey: "playerHeight") as? Double { didSet { UserDefaults.standard.set(playerHeight, forKey: "playerHeight") } }
    var previewWidth = UserDefaults.standard.object(forKey: "previewWidth") as? Double { didSet { UserDefaults.standard.set(previewWidth, forKey: "previewWidth") } }
    /// Hauteur du panneau de filtre « à la Lightroom » (persistée) : nil tant qu'elle n'a jamais été réglée
    /// à la main (voir ContentView.filterPanelResizeHandle), alors 150 pt par défaut - pas une poignée
    /// NSSplitView comme les quatre ci-dessus (ce panneau n'est pas un des quatre panneaux macro de
    /// l'Explorateur, juste un sous-élément du panneau grille/liste), donc une simple glissière SwiftUI suffit.
    var filterPanelHeight = UserDefaults.standard.object(forKey: "filterPanelHeight") as? Double { didSet { UserDefaults.standard.set(filterPanelHeight, forKey: "filterPanelHeight") } }
    /// Colonnes visibles de la vue liste (persistées) ; `name` n'y figure jamais, elle est toujours affichée.
    var visibleColumns: Set<ListColumn> = AppModel.loadVisibleColumns() { didSet { UserDefaults.standard.set(visibleColumns.map { $0.rawValue }, forKey: "visibleColumns") } }
    private static func loadVisibleColumns() -> Set<ListColumn> {
        guard let raw = UserDefaults.standard.array(forKey: "visibleColumns") as? [String] else { return [.kind, .size, .date] }
        return Set(raw.compactMap(ListColumn.init(rawValue:)))
    }
    /// Ordre des colonnes de la vue liste (persisté), glissées par leur en-tête comme dans le Finder ; `name`
    /// n'y figure jamais, elle est toujours première. Une colonne jamais vue dans les réglages sauvegardés
    /// (ajoutée depuis) s'ajoute à la fin, dans l'ordre déclaré par `ListColumn`.
    var columnOrder: [ListColumn] = AppModel.loadColumnOrder() { didSet { UserDefaults.standard.set(columnOrder.map { $0.rawValue }, forKey: "columnOrder") } }
    private static func loadColumnOrder() -> [ListColumn] {
        let all = ListColumn.allCases.filter { $0 != .name }
        guard let raw = UserDefaults.standard.array(forKey: "columnOrder") as? [String] else { return all }
        let saved = raw.compactMap(ListColumn.init(rawValue:)).filter { $0 != .name }
        return saved + all.filter { !saved.contains($0) }
    }
    /// Déplace `c` juste avant `target` dans l'ordre des colonnes (glisser-déposer de l'en-tête, comme le
    /// Finder) ; `name` n'est pas dans `columnOrder`, donc la déplacer elle-même ne fait rien (pas trouvée,
    /// le guard échoue), et la déposer sur elle la place en tête (plutôt qu'en fin, par défaut de `firstIndex`).
    func moveColumn(_ c: ListColumn, before target: ListColumn) {
        guard c != target, let from = columnOrder.firstIndex(of: c) else { return }
        columnOrder.remove(at: from)
        let to = target == .name ? 0 : (columnOrder.firstIndex(of: target) ?? columnOrder.count)
        columnOrder.insert(c, at: to)
    }
    /// Variante « juste après » : dépose à droite de la moitié de l'en-tête visé plutôt qu'à gauche, comme le
    /// Finder qui décide avant/après selon où le pointeur lâche la colonne dans l'en-tête cible. Déposer après
    /// `name` revient à déposer avant : il n'y a rien d'autre avant le début de `columnOrder`.
    func moveColumn(_ c: ListColumn, after target: ListColumn) {
        guard c != target, let from = columnOrder.firstIndex(of: c) else { return }
        columnOrder.remove(at: from)
        let to = target == .name ? 0 : ((columnOrder.firstIndex(of: target).map { $0 + 1 }) ?? columnOrder.count)
        columnOrder.insert(c, at: to)
    }
    /// Largeurs de colonnes de la vue liste, réglables à la souris (persistées), `name` comprise depuis qu'elle
    /// est devenue redimensionnable - `nil` tant qu'elle ne l'a jamais été (largeur flexible, espace restant).
    /// La largeur par défaut de `rating` (118) est volontairement généreuse : à 100 ou moins, les 5 étoiles
    /// passaient sur deux lignes dans la cellule. Les autres colonnes sont un peu plus larges que leur contenu
    /// le plus courant, pour que la marge avant le trait de séparation reste visible (sans quoi elle se
    /// confondait avec l'absence de marge, à largeur strictement ajustée au contenu).
    var columnWidths: [ListColumn: CGFloat] = AppModel.loadColumnWidths() { didSet { AppModel.saveColumnWidths(columnWidths) } }
    private static func defaultColumnWidth(_ c: ListColumn) -> CGFloat {
        switch c {
        case .name: 0; case .kind: 98; case .size: 98; case .date: 148; case .rating: 118; case .label: 66; case .tags: 168
        case .resolution: 100; case .frameRate: 76; case .codec: 150; case .duration: 90
        case .iso: 70; case .shutter: 90; case .aperture: 80
        }
    }
    /// `nil` pour `name` tant qu'elle n'a jamais été redimensionnée à la main : elle remplit alors l'espace
    /// restant (largeur flexible). Une fois glissée une fois, elle se fige comme les autres colonnes.
    func width(for c: ListColumn) -> CGFloat? { c == .name ? columnWidths[.name] : (columnWidths[c] ?? AppModel.defaultColumnWidth(c)) }
    /// Bornes de largeur, comme le Finder (qui refuse lui aussi de réduire ou d'étirer une colonne à l'infini) :
    /// en dessous de 40, une colonne devient inutilisable (en-tête tronqué, contenu illisible) ; au-dessus de
    /// 800, elle n'apporte plus rien d'utile et ne fait que pousser les colonnes suivantes hors du panneau.
    func setWidth(_ c: ListColumn, _ w: CGFloat) { columnWidths[c] = min(max(40, w), 800) }
    private static func loadColumnWidths() -> [ListColumn: CGFloat] {
        guard let raw = UserDefaults.standard.dictionary(forKey: "columnWidths") as? [String: Double] else { return [:] }
        var out: [ListColumn: CGFloat] = [:]
        for (k, v) in raw { if let col = ListColumn(rawValue: k) { out[col] = CGFloat(v) } }
        return out
    }
    private static func saveColumnWidths(_ widths: [ListColumn: CGFloat]) {
        var raw: [String: Double] = [:]
        for (k, v) in widths { raw[k.rawValue] = Double(v) }
        UserDefaults.standard.set(raw, forKey: "columnWidths")
    }
    /// Colonne de tri courante (persistée) ; change l'ordre de `clips`, grille et liste pareillement, sans
    /// nouvelle requête SQL puisqu'il ne s'agit que de réordonner ce qui est déjà chargé.
    var sortColumn: ListColumn = ListColumn(rawValue: UserDefaults.standard.string(forKey: "sortColumn") ?? "") ?? .name {
        didSet { clips = sorted(clips); UserDefaults.standard.set(sortColumn.rawValue, forKey: "sortColumn") }
    }
    var sortAscending = (UserDefaults.standard.object(forKey: "sortAscending") as? Bool) ?? true {
        didSet { clips = sorted(clips); UserDefaults.standard.set(sortAscending, forKey: "sortAscending") }
    }
    /// Trie une liste de clips selon `sortColumn`/`sortAscending` ; note, étiquette et mots-clés viennent de `meta`
    /// (pas de `Clip` lui-même), comme déjà lu ailleurs via `metaFor`.
    func sorted(_ list: [Clip]) -> [Clip] {
        let asc = sortAscending
        func cmp<T: Comparable>(_ a: T, _ b: T) -> Bool { asc ? a < b : a > b }
        switch sortColumn {
        case .name: return list.sorted { cmp($0.name.lowercased(), $1.name.lowercased()) }
        case .kind: return list.sorted { cmp($0.ext, $1.ext) }
        case .size: return list.sorted { cmp($0.size, $1.size) }
        case .date: return list.sorted { cmp($0.mtime, $1.mtime) }
        case .rating: return list.sorted { cmp(metaFor($0).rating, metaFor($1).rating) }
        case .label: return list.sorted { cmp(metaFor($0).color, metaFor($1).color) }
        case .tags: return list.sorted { cmp(metaFor($0).tags.joined(separator: ","), metaFor($1).tags.joined(separator: ",")) }
        // En-têtes pas encore lus (voir `infoCache`) : 0, toujours en dernier croissant - comme une taille ou
        // une date inconnue n'arriverait de toute façon jamais ici (`Clip` les a toujours).
        case .resolution: return list.sorted { cmp(infoCache[$0.path]?.height ?? 0, infoCache[$1.path]?.height ?? 0) }
        case .frameRate: return list.sorted { cmp(infoCache[$0.path]?.fps ?? 0, infoCache[$1.path]?.fps ?? 0) }
        case .codec: return list.sorted { cmp(infoCache[$0.path]?.codec ?? "", infoCache[$1.path]?.codec ?? "") }
        case .duration: return list.sorted { cmp(infoCache[$0.path]?.duration ?? 0, infoCache[$1.path]?.duration ?? 0) }
        case .iso: return list.sorted { cmp(Int(infoCache[$0.path]?.iso ?? "") ?? 0, Int(infoCache[$1.path]?.iso ?? "") ?? 0) }
        case .shutter: return list.sorted { cmp(infoCache[$0.path]?.shutter ?? "", infoCache[$1.path]?.shutter ?? "") }
        case .aperture: return list.sorted { cmp(infoCache[$0.path]?.aperture ?? "", infoCache[$1.path]?.aperture ?? "") }
        }
    }
    /// Vrai pendant que la visionneuse plein écran est ouverte : les flèches gauche/droite changent de clip au lieu d'avancer image par image.
    var fullScreen = false
    /// Bug d'AppKit qui rogne par moments les bords de la fenêtre (colonne de dossiers, inspecteur) après un
    /// changement de forme du contenu : seule une reconstruction complète des vues concernées (un changement
    /// d'identité SwiftUI, via `.id()`) s'est montrée fiable contre lui. Incrémenté à chaque déclencheur connu
    /// (redimensionnement du panneau, sélection, déploiement d'un dossier) pour forcer cette reconstruction.
    var layoutToken = 0
    private var probeTask: Task<Void, Never>?
    /// En-têtes déjà lus (durée/résolution/cadence/codec), par chemin : alimente les colonnes Résolution,
    /// Cadence, Codec et Durée de la vue liste sans sonder chaque clip au moment de l'affichage. Repeuplé en
    /// bloc (une seule requête, voir `refresh()`) à chaque rafraîchissement depuis ce que le catalogue connaît
    /// déjà, puis complété au fil de l'eau par `probeMissing()` pour les clips encore jamais sondés.
    var infoCache: [String: MediaInfo] = [:]

    /// Lit en arrière-plan les en-têtes des vidéos du dossier qui ne le sont pas encore (quelques-unes à la
    /// fois) : pour que les filtres de résolution/cadence les voient, mais aussi, depuis que la vue liste peut
    /// afficher ces colonnes, pour que celle-ci finisse par les montrer même sans qu'un filtre soit actif -
    /// plus seulement sur `heightMin`/`fpsFilter` comme avant. Déclenché à l'ouverture d'un dossier et à la fin
    /// de son analyse (voir `open`), jamais par `refresh()` lui-même (qui, lui, tourne à chaque frappe de
    /// recherche) pour ne pas relancer une passe de sonde à chaque filtre tapé.
    func probeMissing() {
        guard let root else { return }
        probeTask?.cancel()
        let catalog = catalog, path = root.path
        probeTask = Task {
            let todo = await catalog.unprobed(root: path)
            var done = 0
            await withTaskGroup(of: (String, MediaInfo)?.self) { g in
                var it = todo.makeIterator(), running = 0
                func next() { if let c = it.next() { running += 1; g.addTask { guard let i = await Prober.probe(c) else { return nil }; await catalog.saveInfo(i, path: c.path, mtime: c.mtime); return (c.path, i) } } }
                for _ in 0..<6 { next() }
                while running > 0 {
                    guard let result = await g.next() else { break }
                    running -= 1; done += 1
                    if let (p, i) = result { infoCache[p] = i }
                    if Task.isCancelled { g.cancelAll(); return }
                    next()
                    if done % 20 == 0 { refresh() }
                }
            }
            if !Task.isCancelled { refresh() }
        }
    }
    var focusTick = 0 // change à chaque sélection : le panneau lecteur reprend alors le clavier (sinon la recherche le garde)
    var gridMode = true
    /// Largeur réelle de ClipGrid (mise à jour par ContentView) et nombre de colonnes qui en découle, pour que
    /// haut/bas en vue grille sautent d'une vraie rangée (voir ClipGridLayout.columns).
    var gridWidth: CGFloat = 0
    var gridColumns: Int { ClipGridLayout.columns(for: gridWidth) }
    var root: URL?
    var clips: [Clip] = []
    /// `clips` avant application de `fieldFilters` (après recherche/note/étiquette, déjà poussées en SQL) :
    /// sert à calculer les décomptes du panneau de filtre (`facetCounts`), qui doivent refléter ce qui reste
    /// pour un champ une fois les AUTRES filtres appliqués, pas ce qui reste une fois CELUI-LÀ déjà appliqué.
    private var baseClips: [Clip] = []
    var query = "" { didSet { refresh() } }
    var scanning = false
    var scanned = 0
    var volumes: [URL] = []
    var volumeNodes: [FolderTreeNode] = []
    /// Dossiers favoris (persistés), dans l'ordre d'ajout. Des chemins, pas des signets : un volume externe
    /// débranché fait juste disparaître ses favoris de favoriteNodes (voir rebuildFavoriteNodes), sans qu'on
    /// perde l'entrée pour autant - elle revient dès qu'il est remonté.
    var favoriteFolders: [URL] = AppModel.loadFavoriteFolders() {
        didSet {
            UserDefaults.standard.set(favoriteFolders.map { $0.path }, forKey: "favoriteFolders")
            rebuildFavoriteNodes()
        }
    }
    private static func loadFavoriteFolders() -> [URL] {
        ((UserDefaults.standard.array(forKey: "favoriteFolders") as? [String]) ?? []).map { URL(fileURLWithPath: $0) }
    }
    /// Nœuds affichés dans le panneau Favoris (voir Sidebar.body) : reconstruits à chaque changement de
    /// favoriteFolders ou de volumes montés (voir reloadVolumes), filtrés sur l'existence réelle.
    var favoriteNodes: [FolderTreeNode] = []
    private func rebuildFavoriteNodes() {
        favoriteNodes = favoriteFolders.filter { FileManager.default.fileExists(atPath: $0.path) }.map { FolderTreeNode(url: $0) }
    }
    /// Replié/déployé du panneau Favoris (persisté), comme showSidebar et consorts ci-dessus.
    var favoritesExpanded = (UserDefaults.standard.object(forKey: "favoritesExpanded") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(favoritesExpanded, forKey: "favoritesExpanded") }
    }
    private var lastRefresh = 0
    private var scanTask: Task<Void, Never>?
    private var listTask: Task<Void, Never>?
    private var scanCounter = Int(Date().timeIntervalSince1970)

    /// Raccourcis clavier du lecteur : actifs quand un clip est ouvert et qu'aucun champ de texte n'a le clavier.
    func installKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let chars = e.charactersIgnoringModifiers ?? "", code = e.keyCode, flags = e.modifierFlags
            let handled: Bool = MainActor.assumeIsolated {
                if let self, self.tab == .atelier {   // l'atelier a ses propres touches
                    if (NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first)?.firstResponder is NSText { return false }
                    return self.atelier.handleKey(chars: chars, keyCode: code, flags: flags)
                }
                // ⌘A : passe par ce moniteur plutôt qu'un item de menu « Select All », qui ferait doublon avec
                // celui, standard, que le menu Édition ajoute déjà pour les champs de texte - les deux se
                // disputeraient alors le même raccourci. Avant la garde ci-dessous : contrairement aux autres
                // raccourcis de ce moniteur, celui-ci doit marcher même sans sélection préalable.
                if let self, self.tab == .explorer, flags.contains(.command), chars == "a" {
                    if (NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first)?.firstResponder is NSText { return false }
                    self.selectAll(); return true
                }
                guard let self, self.selected != nil, !flags.contains(.command) else { return false }
                if (NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first)?.firstResponder is NSText { return false }
                // Échap : quitte le plein écran s'il est ouvert, sinon vide la sélection (comme le clic sur un
                // espace vide de la grille) - complément clavier à ce geste, pour grille et liste pareillement.
                if code == 53 {
                    if self.fullScreen { self.closeFullScreen() } else { self.deselectAll() }
                    return true
                }
                if self.fullScreen {
                    switch code {
                    case 123, 126: self.previousClip(); return true  // flèche gauche/haut : clip précédent
                    case 124, 125: self.nextClip(); return true       // flèche droite/bas : clip suivant
                    default: break
                    }
                } else if self.gridMode {
                    // Vue grille : gauche/droite avancent d'une case dans l'ordre de lecture - comme `clips` est
                    // déjà dans cet ordre (même ordre que la grille, ligne par ligne), ça saute naturellement à la
                    // rangée suivante/précédente en bout de ligne, sans calcul de colonne. Haut/bas sautent d'une
                    // rangée entière (gridColumns cases, voir ClipGridLayout.columns).
                    switch code {
                    case 123: self.previousClip(); return true
                    case 124: self.nextClip(); return true
                    case 126: self.moveGrid(-self.gridColumns); return true
                    case 125: self.moveGrid(self.gridColumns); return true
                    default: break
                    }
                } else {
                    // Vue en liste : haut/bas parcourent les clips dans leur ordre d'affichage ; gauche/droite ne
                    // font rien (l'avance image par image se fait désormais uniquement via J/L, voir PlayerModel).
                    switch code {
                    case 126: self.previousClip(); return true
                    case 125: self.nextClip(); return true
                    case 123, 124: return true
                    default: break
                    }
                }
                if let sel = self.selected, let d = Int(chars), (0...8).contains(d) {
                    if d <= 5 { self.setRating(sel, d == 0 ? self.metaFor(sel).rating : d) } else { self.setColor(sel, d - 5) }
                    return true
                }
                return self.player.handleKey(chars: chars, shift: flags.contains(.shift))
            }
            return handled ? nil : e
        }
    }

    init() {
        thumbs = ThumbService(catalog: catalog); player = PlayerModel(catalog: catalog); atelier = AtelierModel(catalog: catalog); atelier.app = self
        reloadVolumes()
        rebuildFavoriteNodes()
        // Sans ça, une carte ou un disque branché après le lancement n'apparaît jamais dans la barre
        // latérale tant qu'on n'a pas relancé l'appli - reloadVolumes() n'était appelé qu'une fois, ici,
        // au démarrage.
        let nc = NSWorkspace.shared.notificationCenter
        for name: NSNotification.Name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.reloadVolumes() } }
        }
    }

    private var lastClickPath: String?
    private var lastClickTime: Date = .distantPast

    /// Clic sur une carte : simple = ce clip seul ; Cmd = ajoute ou retire ; Maj = plage depuis le clip précédemment sélectionné.
    /// Détecte nous-mêmes le double-clic (au lieu d'un TapGesture(count: 2) exclusif avant le simple clic) :
    /// sinon SwiftUI doit retenir chaque simple clic pendant tout l'intervalle de double-clic pour voir s'il est
    /// « promu » en double-clic, ce qui rendait la sélection à la souris nettement plus lente qu'au clavier.
    func click(_ clip: Clip) {
        let flags = NSEvent.modifierFlags
        let now = Date()
        if flags.intersection([.command, .shift]).isEmpty, clip.path == lastClickPath, now.timeIntervalSince(lastClickTime) < NSEvent.doubleClickInterval {
            lastClickPath = nil
            openFullScreen(clip)
            return
        }
        lastClickPath = clip.path; lastClickTime = now
        if flags.contains(.command) {
            if selection.contains(clip.path) { selection.remove(clip.path); if selected?.path == clip.path { selected = clips.first { selection.contains($0.path) } ?? nil; if selected == nil { deselect() } }; return }
            selection.insert(clip.path)
        } else if flags.contains(.shift), let a = selected, let i = clips.firstIndex(where: { $0.path == a.path }), let j = clips.firstIndex(where: { $0.path == clip.path }) {
            for c in clips[min(i, j)...max(i, j)] { selection.insert(c.path) }
        } else { selection = [clip.path] }
        select(clip)
    }

    func select(_ clip: Clip) {
        selected = clip; selection.insert(clip.path); focusTick += 1
        (NSApp.mainWindow ?? NSApp.windows.first)?.makeFirstResponder(nil) // la recherche lâche le clavier : les touches vont au lecteur
        Task { let info = await thumbs.load(clip).info; selectedInfo = info; await player.open(clip, info: info) }
    }

    /// Double-clic sur une carte : sélectionne le clip et ouvre la visionneuse plein écran.
    /// Remplace la sélection (comme les flèches en plein écran, voir plus bas) : sinon un double-clic alors que
    /// plusieurs cartes étaient déjà sélectionnées (Cmd/Maj-clic précédent) en laissait plusieurs cochées à la fois.
    func openFullScreen(_ clip: Clip) {
        selection = [clip.path]
        select(clip)
        fullScreen = true
        FullScreenPlayer.present(model: self)
    }
    func closeFullScreen() {
        fullScreen = false
        FullScreenPlayer.dismiss(model: self)
    }

    /// Cmd+F / menu « Ouvrir en plein écran » : le clip déjà sélectionné est déjà chargé dans le lecteur,
    /// contrairement à `openFullScreen(_:)` (double-clic sur une carte) il n'y a donc rien à resélectionner.
    func openSelectedFullScreen() {
        guard selected != nil, !fullScreen else { return }
        fullScreen = true
        FullScreenPlayer.present(model: self)
    }

    /// Flèches gauche/droite (+ haut/bas) en plein écran, et haut/bas en vue liste : clip précédent/suivant
    /// dans la liste affichée.
    /// Remplace la sélection (au lieu d'y ajouter) : sinon chaque flèche laisserait un clip de plus coché dans l'explorateur.
    func previousClip() {
        guard let sel = selected, let i = clips.firstIndex(where: { $0.path == sel.path }), i > 0 else { return }
        selection = [clips[i - 1].path]; select(clips[i - 1])
    }
    func nextClip() {
        guard let sel = selected, let i = clips.firstIndex(where: { $0.path == sel.path }), i < clips.count - 1 else { return }
        selection = [clips[i + 1].path]; select(clips[i + 1])
    }
    /// Haut/bas en vue grille : saute d'une rangée entière (même colonne). Rien ne se passe si la rangée visée
    /// n'a pas de case à cette colonne (dernière rangée incomplète, ou déjà en haut/bas).
    func moveGrid(_ delta: Int) {
        guard let sel = selected, let i = clips.firstIndex(where: { $0.path == sel.path }) else { return }
        let j = i + delta
        guard clips.indices.contains(j) else { return }
        selection = [clips[j].path]; select(clips[j])
    }

    /// Cmd+Suppr / menu « Supprimer » : demande confirmation (Entrée valide, comme `confirmReplace` dans
    /// AtelierView) puis met les clips sélectionnés à la corbeille — jamais une suppression définitive.
    var canDelete: Bool { !selection.isEmpty || selected != nil }

    func requestDelete() {
        let chosen = clips.filter { selection.contains($0.path) }
        let list = chosen.isEmpty ? (selected.map { [$0] } ?? []) : chosen
        guard !list.isEmpty else { return }
        let a = NSAlert()
        a.alertStyle = .critical
        a.messageText = list.count == 1 ? L("delete.title.one", list[0].name) : L("delete.title", list.count)
        a.informativeText = L("delete.body")
        a.addButton(withTitle: L("delete.ok"))
        a.addButton(withTitle: L("rename.cancel").capitalized)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        performDelete(list)
    }

    private func performDelete(_ list: [Clip]) {
        var removed: [Clip] = [], failedNames: [String] = []
        for c in list {
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: c.path), resultingItemURL: nil); removed.append(c) }
            catch { failedNames.append(c.name) }
        }
        if !removed.isEmpty {
            let paths = Set(removed.map { $0.path })
            clips.removeAll { paths.contains($0.path) }
            selection.subtract(paths)
            for p in paths { meta.removeValue(forKey: p) }
            if let sel = selected, paths.contains(sel.path) {
                if let next = clips.first(where: { selection.contains($0.path) }) { select(next) } else { deselect() }
            }
            let catalog = catalog
            Task { await catalog.forget(paths: Array(paths)) }
        }
        if !failedNames.isEmpty {
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = L("delete.error.title")
            a.informativeText = failedNames.joined(separator: ", ")
            a.addButton(withTitle: L("delete.error.ok"))
            a.runModal()
        }
    }

    // MARK: métadonnées
    func metaFor(_ clip: Clip) -> ClipMeta { meta[clip.path] ?? ClipMeta() }

    private func update(_ clip: Clip, _ change: (inout ClipMeta) -> Void, tags: Bool = false) {
        var m = metaFor(clip); change(&m); meta[clip.path] = m
        // Si la liste est triée sur un critère de métadonnées, reclasser tout de suite : sinon l'ordre affiché
        // resterait celui d'avant ce changement jusqu'au prochain filtre/tri.
        if sortColumn == .rating || sortColumn == .label || sortColumn == .tags { clips = sorted(clips) }
        let c = catalog, path = clip.path, rootPath = root?.path ?? ""
        Task {
            await c.saveMeta(path: path, rating: m.rating, color: m.color, note: m.note)
            if tags { await c.setTags(path: path, tags: m.tags); availableTags = await c.allTags(root: rootPath) }
        }
    }
    /// Note/label depuis l'inspecteur ou les raccourcis 0-8 : s'applique à tous les clips sélectionnés (pas
    /// seulement celui-ci) quand il fait partie d'une sélection multiple, comme `menuTargets` le fait déjà pour
    /// le menu contextuel. Le bascule-à-zéro se décide sur ce seul clip (l'« ancre »), puis s'applique pareil
    /// aux autres : sinon, avec des clips ayant déjà des notes différentes, le résultat serait incohérent.
    func setRating(_ clip: Clip, _ r: Int) {
        let newValue = metaFor(clip).rating == r ? 0 : r
        for target in menuTargets(clip) { update(target) { $0.rating = newValue } }
    }
    func setColor(_ clip: Clip, _ c: Int) {
        let newValue = metaFor(clip).color == c ? 0 : c
        for target in menuTargets(clip) { update(target) { $0.color = newValue } }
    }
    func setNote(_ clip: Clip, _ n: String) { update(clip) { $0.note = n } }
    /// Mots-clés : comme setRating/setColor, s'appliquent à tous les clips sélectionnés (menuTargets) quand ce
    /// clip fait partie d'une sélection multiple, pas seulement à lui - sinon un mot-clé ajouté depuis
    /// l'inspecteur pendant une sélection multiple ne touchait que le dernier clip cliqué.
    func addTag(_ clip: Clip, _ t: String) {
        let tag = t.trimmingCharacters(in: .whitespaces).lowercased()
        guard !tag.isEmpty else { return }
        for target in menuTargets(clip) { update(target, { if !$0.tags.contains(tag) { $0.tags.append(tag); $0.tags.sort() } }, tags: true) }
    }
    func removeTag(_ clip: Clip, _ t: String) {
        for target in menuTargets(clip) { update(target, { $0.tags.removeAll { $0 == t } }, tags: true) }
    }

    /// Ajoute un clip à la file d'export : ses sous-clips s'ils existent, sinon le clip entier (lus dans la base, pas dans le lecteur).
    func addExport(_ clip: Clip) {
        let catalog = catalog, lut = exports.useLUT ? player.lutURL?.path : nil
        Task { let subs = await catalog.subclips(path: clip.path); exports.add(clip: clip, subclips: subs, lutPath: lut) }
        noteQueued(1)
    }

    private func noteQueued(_ n: Int) {
        queueNote = L("exports.added", n)
        Task { try? await Task.sleep(for: .seconds(8)); queueNote = nil }
    }

    /// Tous les clips vidéo sélectionnés, dans l'ordre de la liste.
    func addSelectionToExport() { let list = clips.filter { selection.contains($0.path) && $0.kind == .video }; for c in list { addExport(c) }; noteQueued(list.count) }

    /// Envoie les clips sélectionnés (ou le clip ouvert) vers un logiciel de montage : écrit un FCPXML ou un XML Premiere dans le dossier de sortie.
    func sendToNLE(_ nle: NLE) {
        let chosen = clips.filter { selection.contains($0.path) }
        let list = chosen.isEmpty ? (selected.map { [$0] } ?? []) : chosen
        let catalog = catalog, thumbs = thumbs, meta = meta, dir = exports.outputDir
        let title = (root?.lastPathComponent ?? "kYNEDIT").replacingOccurrences(of: "/", with: "-")
        Task {
            let items = await Exchange.collect(list, catalog: catalog, thumbs: thumbs, meta: meta)
            guard !items.isEmpty else { exchangeMessage = (L("exchange.empty"), URL(fileURLWithPath: dir), nle); return }
            do {
                let url = try Exchange.write(items, for: nle, to: dir, title: title)
                exchangeMessage = (L("exchange.created", url.lastPathComponent), url, nle)
            } catch { exchangeMessage = (error.localizedDescription, URL(fileURLWithPath: dir), nle) }
        }
    }

    /// Ouvre le fichier d'échange dans le logiciel (action explicite de l'utilisateur) ; à défaut, dans le Finder.
    func openExchange() {
        guard let m = exchangeMessage else { return }
        let apps = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        if let name = apps.first(where: { n in m.nle.bundleHints.contains { n.hasPrefix($0) } }) {
            let appURL = URL(fileURLWithPath: "/Applications/" + name)
            let candidate = (try? FileManager.default.contentsOfDirectory(at: appURL, includingPropertiesForKeys: nil))?.first { $0.pathExtension == "app" } ?? appURL
            NSWorkspace.shared.open([m.url], withApplicationAt: candidate.pathExtension == "app" ? candidate : appURL, configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.activateFileViewerSelecting([m.url]) }
    }

    func deselect() { selected = nil; player.close() }

    /// Clic sur un espace vide de la grille (comme dans le Finder) : vide toute la sélection, pas seulement le clip actif.
    func deselectAll() { selection.removeAll(); deselect() }

    /// ⌘A : sélectionne tous les clips actuellement affichés (après filtres), comme dans le Finder.
    func selectAll() {
        guard !clips.isEmpty else { return }
        selection = Set(clips.map { $0.path })
        if selected == nil { select(clips[0]) }
    }

    func reloadVolumes() {
        // mountedVolumeURLs() peut rester bref instant en retard sur un éjecter qui vient de se produire (constaté :
        // le volume éjecté encore listé ici alors qu'un simple fileExists sur son chemin échoue déjà) - un filtre
        // par existence réelle du point de montage, plus rapide à se mettre à jour, l'exclut tout de suite plutôt
        // que d'attendre que cette liste-ci rattrape.
        volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey],
                                                        options: [.skipHiddenVolumes]) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        volumeNodes = volumes.map { v in
            let name = (try? v.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
            return FolderTreeNode(url: v, displayName: name)
        }
        // Le volet latéral se corrige tout seul (liste refaite à neuf ci-dessus), mais le dossier ouvert, lui,
        // ne passait par aucun chemin de ce genre : éjecter son volume en cours de route laissait l'en-tête et
        // la grille affichés comme avant, sur un dossier qui n'existe plus - jusqu'au prochain clic ailleurs.
        if let r = root, !FileManager.default.fileExists(atPath: r.path) {
            scanTask?.cancel(); scanTask = nil
            root = nil; clips = []; infoCache = [:]; selected = nil; selection = []
        }
        // Un favori sur un volume qui vient de (dé)monter doit (dis)paraître de favoriteNodes sans attendre
        // un changement de favoriteFolders lui-même, seul autre déclencheur de rebuildFavoriteNodes.
        rebuildFavoriteNodes()
    }

    /// Bascule `url` favori/non favori (menu contextuel du volet latéral, voir FolderRow) - comparaison sur
    /// le chemin standardisé pour que le même dossier atteint via deux chemins équivalents (symlink résolu,
    /// barre finale) compte comme un seul favori.
    func isFavorite(_ url: URL) -> Bool { favoriteFolders.contains { $0.standardizedFileURL == url.standardizedFileURL } }
    func toggleFavorite(_ url: URL) {
        let std = url.standardizedFileURL
        if let i = favoriteFolders.firstIndex(where: { $0.standardizedFileURL == std }) { favoriteFolders.remove(at: i) }
        else { favoriteFolders.append(std) }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// Déploie l'arbre du volet latéral jusqu'au dossier donné (et le sélectionne) : utilisé quand on ouvre un dossier
    /// via « Ouvrir un dossier », pour que l'explorateur de dossiers reflète tout de suite où on se trouve.
    func revealInTree(_ url: URL) {
        let target = url.standardizedFileURL
        guard let vol = volumeNodes.first(where: { target.path.hasPrefix($0.url.standardizedFileURL.path) }) else { return }
        vol.expanded = true
        var current = vol
        var accumulated = vol.url.standardizedFileURL
        let remainder = target.path.dropFirst(accumulated.path.count).split(separator: "/").map(String.init)
        for comp in remainder {
            current.loadChildrenIfNeeded()
            accumulated = accumulated.appendingPathComponent(comp)
            guard let child = current.children?.first(where: { $0.url.standardizedFileURL.path == accumulated.path }) else { break }
            child.expanded = true
            current = child
        }
    }

    func open(_ url: URL) {
        scanTask?.cancel()
        revealInTree(url)
        root = url; clips = []; infoCache = [:]; scanned = 0; lastRefresh = 0; scanning = true
        scanCounter += 1
        let id = scanCounter, catalog = catalog
        let metaRoot = url.path
        Task {
            meta = await catalog.allMeta(root: metaRoot)
            // La note/l'étiquette/les mots-clés arrivent après la première liste (base séparée) : si le tri en
            // dépend, reclasser une fois connus plutôt que de laisser l'ordre initial (tout à 0) jusqu'au prochain filtre.
            if sortColumn == .rating || sortColumn == .label || sortColumn == .tags { clips = sorted(clips) }
        }
        refresh() // affiche tout de suite ce que le catalogue connaît déjà
        probeMissing() // et sonde en arrière-plan ce qu'il ne connaît pas encore, pour les colonnes Résolution/Cadence/Codec/Durée
        scanTask = Task {
            let t0 = Date()
            let stats = await MediaScanner.scan(root: url, catalog: catalog, scanID: id) { n in
                Task { @MainActor in
                    self.scanned = n
                    if n - self.lastRefresh >= 5000 { self.lastRefresh = n; self.refresh() } // liste vivante pendant l'analyse
                }
            }
            scanning = false
            refresh()
            probeMissing() // de nouveaux fichiers ont pu apparaître pendant l'analyse
            if let out = ProcessInfo.processInfo.environment["KYNEDIT_THUMBS"] { // banc d'essai des vignettes (essais uniquement)
                let sample = Array(await catalog.list(root: url.path, query: "").filter { $0.kind == .video }.prefix(200))
                var lines = "clips vidéo testés : \(sample.count)\n"
                for pass in ["à froid (sonde + vignette)", "en-têtes en base, vignettes sur disque"] {
                    if pass.hasPrefix("en-têtes") { thumbs.clearMemory() }
                    let t = Date(); var ok = 0
                    await withTaskGroup(of: Bool.self) { g in
                        for c in sample { g.addTask { [thumbs] in await thumbs.load(c).jpeg != nil } }
                        for await r in g where r { ok += 1 }
                    }
                    let dt = Date().timeIntervalSince(t)
                    lines += String(format: "%@ : %d vignettes en %.2fs (%.1f ms/clip, %.0f clips/s)\n", pass, ok, dt, dt * 1000 / Double(max(sample.count, 1)), Double(sample.count) / dt)
                }
                var hist: [String: Int] = [:]; var shown = 0
                for c in sample {
                    let l = await thumbs.load(c)
                    if l.jpeg == nil {
                        let why = await thumbs.debugError(c, duration: l.info?.duration ?? 0)
                        hist["\(c.ext) | \(l.info?.codec ?? "?") | \(why)", default: 0] += 1
                        if shown < 3 { lines += "échec : \(c.name) (\(c.size / 1_000_000) Mo)\n"; shown += 1 }
                    }
                }
                for (k, v) in hist { lines += "\(v) × \(k)\n" }
                try? lines.write(toFile: out, atomically: true, encoding: .utf8)
            }
            if let out = ProcessInfo.processInfo.environment["KYNEDIT_BENCH"] { // banc d'essai (essais uniquement)
                let scanT = Date().timeIntervalSince(t0)
                let t1 = Date(); let all = await catalog.list(root: url.path, query: "")
                let listT = Date().timeIntervalSince(t1)
                let t2 = Date(); let hits = await catalog.list(root: url.path, query: "door")
                let searchT = Date().timeIntervalSince(t2)
                let walked = 0; let walkT = 0.0
                let line = String(format: "parcours seul (cache chaud)=%d en %.2fs | ", walked, walkT) + String(format: "fichiers=%d scan=%.2fs (index final %.2fs) liste(%d)=%.3fs recherche(door)=%d en %.3fs\n", stats.total, scanT, stats.finishSeconds, all.count, listT, hits.count, searchT)
                try? line.write(toFile: out, atomically: true, encoding: .utf8)
            }
        }
    }

    func refresh() {
        guard let root else { return }
        listTask?.cancel()
        let q = query, catalog = catalog, path = root.path, rMin = ratingMin, colorF = colorFilter, recursive = includeSubfolders, fields = fieldFilters, videosOnly = videoOnly
        listTask = Task {
            try? await Task.sleep(for: .milliseconds(120)) // regroupe les frappes
            if Task.isCancelled { return }
            // Résolution/cadence/codec/ISO/obturation/ouverture/mots-clés : plus poussés en SQL (voir
            // l'ancien `minHeight`/`fps`/`tag` ici) mais filtrés ci-dessous en Swift, sur `infoCache` - le
            // panneau « à la Lightroom » les combine librement, ce qu'une requête SQL à plusieurs valeurs
            // par champ aurait rendu bien plus lourd à construire pour un gain négligeable (quelques
            // centaines de clips par dossier tout au plus).
            async let listed = catalog.list(root: path, query: q, ratingMin: rMin, color: colorF, recursive: recursive)
            async let tags = catalog.allTags(root: path)
            // Repeuplé ici (une seule requête, tout ce que le catalogue sait déjà sous ce dossier) plutôt que
            // sondé clip par clip au moment de l'affichage : couvre aussi bien ce que `probeMissing()` vient
            // de lire que ce qu'une autre voie (ex. les vignettes de la grille) a pu écrire au catalogue.
            async let info = catalog.allInfo(root: path)
            let listedResult = await listed, newInfo = await info
            // Comme note/étiquette ci-dessus (poussées en SQL) : filtré avant `baseClips`, pour que les décomptes
            // du panneau de filtre reflètent eux aussi « vidéo seulement » une fois activé, pas juste la grille.
            let result = videosOnly ? listedResult.filter { $0.kind == .video } : listedResult
            if !Task.isCancelled {
                infoCache = newInfo
                baseClips = result
                let filtered = fields.values.allSatisfy(\.isEmpty) ? result : result.filter { clip in
                    fields.allSatisfy { field, values in values.isEmpty || !Set(filterValues(field, clip)).isDisjoint(with: values) }
                }
                clips = sorted(filtered)
                availableTags = await tags
            }
            if selected == nil, let name = ProcessInfo.processInfo.environment["KYNEDIT_SELECT"], let c = result.first(where: { $0.name.contains(name) }) {
                select(c) // sélection automatique pour les essais
                try? await Task.sleep(for: .seconds(1))
                if let n = Int(ProcessInfo.processInfo.environment["KYNEDIT_MULTI"] ?? "") { for c in result.filter({ $0.kind == .video }).prefix(n) { selection.insert(c.path) } } // essai : sélection multiple
                if let lut = ProcessInfo.processInfo.environment["KYNEDIT_LUT"] { player.applyLUT(URL(fileURLWithPath: lut)) }
                if let p = ProcessInfo.processInfo.environment["KYNEDIT_EXPORT"], let preset = ExportPreset(rawValue: p) { // essai d'export
                    if let d = ProcessInfo.processInfo.environment["KYNEDIT_OUT"] { exports.outputDir = d }
                    exports.preset = preset
                    if ProcessInfo.processInfo.environment["KYNEDIT_EXPORT_LUT"] != nil { exports.useLUT = true }
                    for _ in 0..<(Int(ProcessInfo.processInfo.environment["KYNEDIT_EXPORT_N"] ?? "") ?? 1) { addExport(c) }
                }
                if let pid = ProcessInfo.processInfo.environment["KYNEDIT_CONVERT"], let pr = Presets.builtin.first(where: { $0.id == pid }) { // essai de conversion
                    var st = pr.settings
                    if let lut = ProcessInfo.processInfo.environment["KYNEDIT_LUT"] { st.lutPath = lut }
                    if let f = ProcessInfo.processInfo.environment["KYNEDIT_CONVERT_FPS"], let v = Double(f) { st.fps = v }
                    if ProcessInfo.processInfo.environment["KYNEDIT_CONVERT_BURN"] != nil { st.burn = [BurnItem(field: .timecode, pos: .bl), BurnItem(field: .clipName, pos: .tl)] }
                    let out = ProcessInfo.processInfo.environment["KYNEDIT_OUT"] ?? exports.outputDir
                    let list = ProcessInfo.processInfo.environment["KYNEDIT_MULTI"] != nil ? result.filter { selection.contains($0.path) } : [c]
                    await exports.addConvert(clips: list, settings: st, outputDir: out, root: path, subclips: { _ in [] })
                }
                if let n = ProcessInfo.processInfo.environment["KYNEDIT_EXCHANGE"], let nle = NLE(rawValue: n) { // essai d'échange
                    if let d = ProcessInfo.processInfo.environment["KYNEDIT_OUT"] { exports.outputDir = d }
                    sendToNLE(nle)
                }
                if ProcessInfo.processInfo.environment["KYNEDIT_PLAY"] != nil { // essai : marqueur, entrée/sortie, sous-clip, lecture ×2
                    player.markIn = 0.5; player.markOut = 1.5; player.addSubclip(); player.seek(1); player.addMarker(); player.faster(); player.faster()
                }
            }
        }
    }

    // MARK: shotlist et images de marqueurs

    private func csv(_ f: [String]) -> String { f.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ";") }

    /// Liste de plans (CSV ouvrable dans Excel) des clips sélectionnés, ou de tous les clips affichés : métadonnées, mots-clés, marqueurs, sous-clips.
    func exportShotlist() {
        let chosen = clips.filter { selection.contains($0.path) }
        let list = (chosen.isEmpty ? clips : chosen).filter { $0.kind != .image }
        let catalog = catalog, meta = meta, thumbs = thumbs, dir = exports.outputDir
        let name = (root?.lastPathComponent ?? "kYNEDIT")
        Task {
            var lines = [csv([L("list.name"), L("info.path"), L("info.duration"), L("info.resolution"), L("unit.fps"), L("info.codec"), L("inspector.rating"), L("inspector.label"), L("inspector.tags"), L("inspector.note"), L("player.markers"), L("player.subclips")])]
            for c in list {
                let info = await thumbs.load(c).info
                let m = meta[c.path] ?? ClipMeta()
                let marks = await catalog.markers(path: c.path).map { "\(formatDuration($0.time)) \($0.label)" }.joined(separator: " | ")
                let subs = await catalog.subclips(path: c.path).map { "\($0.name) \(formatDuration($0.tin))-\(formatDuration($0.tout))" }.joined(separator: " | ")
                lines.append(csv([c.name, c.path, info.map { formatDuration($0.duration) } ?? "", info.map { "\($0.width)x\($0.height)" } ?? "", info.map { String(format: "%.3g", $0.fps) } ?? "", info?.codec ?? "",
                                  String(m.rating), m.color > 0 ? L("label.\(m.color)") : "", m.tags.joined(separator: ", "), m.note, marks, subs]))
            }
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)_shotlist.csv")
            try? ("\u{FEFF}" + lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// Une image JPEG par marqueur du clip, écrite dans le dossier de sortie.
    func exportMarkerStills(_ clip: Clip) {
        let catalog = catalog, dir = URL(fileURLWithPath: exports.outputDir, isDirectory: true)
        Task.detached {
            let marks = await catalog.markers(path: clip.path)
            guard !marks.isEmpty else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: clip.path)))
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            let base = (clip.name as NSString).deletingPathExtension
            for (i, m) in marks.enumerated() {
                guard let img = try? await gen.image(at: CMTime(seconds: m.time, preferredTimescale: 600)).image, let d = ThumbService.jpeg(img) else { continue }
                let label = m.label.isEmpty ? "" : "_" + m.label.replacingOccurrences(of: "/", with: "-")
                try? d.write(to: dir.appendingPathComponent(String(format: "%@_%02d%@.jpg", base, i + 1, label)))
            }
            await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([dir]) }
        }
    }

    // MARK: renommage par lot

    var showRename = false
    var renameTemplate = UserDefaults.standard.string(forKey: "renameTemplate") ?? "{name}_{n}" { didSet { UserDefaults.standard.set(renameTemplate, forKey: "renameTemplate") } }
    var renamePreview: [(old: String, new: String)] = []

    var renameTargets: [Clip] { let c = clips.filter { selection.contains($0.path) }; return c.isEmpty ? (selected.map { [$0] } ?? []) : c }

    func updateRenamePreview() {
        let targets = renameTargets, tpl = renameTemplate
        Task {
            var out: [(String, String)] = []
            for (i, c) in targets.enumerated() { out.append((c.name, await Self.renamed(c, tpl, i + 1))) }
            renamePreview = out
        }
    }

    nonisolated static func renamed(_ c: Clip, _ tpl: String, _ n: Int) async -> String {
        let meta = await SourceMeta.load(c)
        var st = ConvertSettings(); st.template = tpl.replacingOccurrences(of: "{n}", with: String(format: "%03d", n))
        let stem = Naming.name(template: st.template, clipName: (c.name as NSString).deletingPathExtension, meta: meta, settings: st).replacingOccurrences(of: st.codec.tag, with: "")
        return c.ext.isEmpty ? stem : stem + "." + (c.name as NSString).pathExtension
    }

    func applyRename() {
        let targets = renameTargets, preview = renamePreview, catalog = catalog
        guard targets.count == preview.count else { return }
        for (c, p) in zip(targets, preview) where p.new != c.name && !p.new.isEmpty {
            let old = URL(fileURLWithPath: c.path), new = old.deletingLastPathComponent().appendingPathComponent(p.new)
            guard !FileManager.default.fileExists(atPath: new.path), (try? FileManager.default.moveItem(at: old, to: new)) != nil else { continue }
            Task { await catalog.renamePath(from: c.path, to: new.path) }
        }
        showRename = false; selection = []
        if let root { Task { try? await Task.sleep(for: .milliseconds(300)); open(root) } }
    }
}

// MARK: menu contextuel (clic droit sur une vignette ou une ligne)

extension AppModel {
    /// Cibles du menu : la sélection si le clip en fait partie, sinon ce clip seul (qui devient la sélection).
    func menuTargets(_ c: Clip) -> [Clip] {
        if selection.contains(c.path) { return clips.filter { selection.contains($0.path) } }
        selection = [c.path]; select(c)
        return [c]
    }
    func setRatingExact(_ clip: Clip, _ r: Int) { update(clip) { $0.rating = r } }
    func setColorExact(_ clip: Clip, _ c: Int) { update(clip) { $0.color = c } }
}

struct ClipMenu: ViewModifier {
    let clip: Clip
    let model: AppModel

    func body(content: Content) -> some View {
        content.contextMenu {
            let video = clip.kind == .video
            if video {
                Button(L("atelier.open")) { model.atelier.add(model.menuTargets(clip)); model.tab = .atelier }
                Button(L("menu.convert")) { model.convert.add(model.menuTargets(clip)); model.tab = .convert }
                Button(L("action.queue")) { for c in model.menuTargets(clip) where c.kind == .video { model.addExport(c) } }
                Menu(L("menu.nle")) { ForEach(NLE.allCases, id: \.self) { n in Button(n.title) { _ = model.menuTargets(clip); model.sendToNLE(n) } } }
                Divider()
            }
            Menu(L("inspector.rating")) {
                ForEach(0...5, id: \.self) { r in Button(r == 0 ? L("menu.none") : String(repeating: "★", count: r)) { for c in model.menuTargets(clip) { model.setRatingExact(c, r) } } }
            }
            Menu(L("inspector.label")) {
                Button(L("menu.none")) { for c in model.menuTargets(clip) { model.setColorExact(c, 0) } }
                ForEach(1...3, id: \.self) { k in Button(L("label.\(k)")) { for c in model.menuTargets(clip) { model.setColorExact(c, k) } } }
            }
            Divider()
            Button(L("rename.link")) { _ = model.menuTargets(clip); model.showRename = true }
            Button(L("export.shotlist")) { _ = model.menuTargets(clip); model.exportShotlist() }
            Divider()
            Button(L("menu.reveal")) { NSWorkspace.shared.activateFileViewerSelecting(model.menuTargets(clip).map { URL(fileURLWithPath: $0.path) }) }
            Button(L("menu.copypath")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.menuTargets(clip).map(\.path).joined(separator: "\n"), forType: .string)
            }
        }
    }
}
extension View { func clipMenu(_ c: Clip, _ model: AppModel) -> some View { modifier(ClipMenu(clip: c, model: model)) } }
