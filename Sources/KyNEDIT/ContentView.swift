import SwiftUI
import AppKit

enum Tab: CaseIterable { case explorer, atelier, convert, offload, exports, performance
    var key: String { switch self { case .explorer: "tab.explorer"; case .atelier: "tab.atelier"; case .convert: "tab.convert"; case .offload: "tab.offload"; case .exports: "tab.exports"; case .performance: "tab.performance" } }
}

struct ContentView: View {
    @Bindable var model: AppModel
    private var tab: Tab { get { model.tab } nonmutating set { model.tab = newValue } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Color.clear.frame(width: 80, height: 1) // boutons de fenêtre (règle Socle : départ du nom à 104 px)
                Brand.text(Brand.name).font(.system(size: 13, weight: .semibold)).foregroundColor(Socle.textStrong)
                ForEach(Tab.allCases, id: \.self) { t in
                    Text(L(t.key) + (t == .exports && model.exports.pendingCount > 0 ? " (\(model.exports.pendingCount))" : "")).font(.system(size: 12))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(tab == t ? Socle.control : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundColor(tab == t ? Socle.textStrong : Socle.muted)
                        .onTapGesture { tab = t }
                }
                Spacer()
                // Un interrupteur par panneau annexe de l'Explorateur (pas pour la grille/liste elle-même,
                // voir AppModel.showSidebar et consorts) - n'a de sens que dans cet onglet, les autres n'ont
                // pas ces panneaux.
                if tab == .explorer {
                    panelToggle("sidebar.leading", active: model.showSidebar, help: L("panel.sidebar")) { withAnimation(.easeInOut(duration: 0.2)) { model.showSidebar.toggle() } }
                    panelToggle("sidebar.trailing", active: model.showInspector, help: L("panel.inspector")) { withAnimation(.easeInOut(duration: 0.2)) { model.showInspector.toggle() } }
                    panelToggle("rectangle.bottomthird.inset.filled", active: model.showPlayer, help: L("panel.player")) { withAnimation(.easeInOut(duration: 0.2)) { model.showPlayer.toggle() } }
                }
                TextField(L("search.placeholder"), text: $model.query).textFieldStyle(.plain)
                    .padding(.horizontal, 10).frame(height: 28).frame(maxWidth: 360)
                    .background(Socle.sunken, in: RoundedRectangle(cornerRadius: 5))
                if model.root != nil { button(L("action.open")) { model.chooseFolder() } }
            }
            .padding(.leading, 12).padding(.trailing, 18).frame(height: 52).background(Socle.surface)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { TrafficLights.zoomOrMinimize() }
            Divider().overlay(Socle.border)
            if tab == .performance { PerformanceView() }
            else if tab == .atelier { AtelierView(app: model) }
            else if tab == .convert { ConvertView(app: model) }
            else if tab == .offload { OffloadView(m: model.offload) }
            else if tab == .exports { ExportsView(queue: model.exports) }
            else {
                // Quatre panneaux indépendants (dossiers, grille/liste, inspecteur, lecteur), chacun avec sa
                // propre poignée NSSplitView plutôt qu'un seul calcul de largeur/hauteur partagé pour tout le
                // côté droit : c'était la cause du bug de rognage historique (voir git log) - `geo.size`, lu
                // côté SwiftUI à partir d'un seul GeometryReader couvrant tout, pouvait par moments ne plus
                // correspondre à ce qu'AppKit affichait réellement pour une partie de cette zone, un décalage
                // qu'aucune marge devinée ne couvrait de façon fiable. Ici, c'est AppKit lui-même qui possède
                // la position de chaque séparateur et la fait vivre, nativement synchronisée à la vraie taille
                // de son propre panneau - et chaque glisser est, de fait, celui du Finder (NSSplitView).
                HSplitView {
                    if model.showSidebar {
                        // layoutPriority : sans lui, un agrandissement de la FENÊTRE (zoom au lancement compris -
                        // contrairement à un glisser de poignée, déjà testé sans ce correctif) répartit l'espace
                        // en plus en gardant à peu près les proportions déjà à l'écran plutôt qu'en le donnant
                        // tout au panneau sans plafond (grille/liste) - un panneau de dossiers ouvert en
                        // conséquence bien plus large que `idealWidth`. Une priorité plus haute le fait tenir
                        // sa taille pendant qu'un agrandissement profite à l'autre côté, sans plafond lui.
                        // idealWidth = la largeur mémorisée (pas 220 en dur) : à la réinsertion de ce sous-
                        // panneau après un masquage (il disparaît de la hiérarchie plutôt que d'être replié,
                        // voir plus haut), SwiftUI calcule sa toute première position de poignée à partir de
                        // CE chiffre-là, pas de celui qu'on repositionne après coup via pinSidebarDefault() -
                        // sans ça, avec layoutPriority(1) ci-dessous, cette première passe lui donnait sa
                        // largeur maximale (480) d'emblée, et notre repositionnement NSSplitView différé
                        // n'arrivait qu'après, trop tard pour empêcher cette réapparition-là d'être vue trop
                        // large (symptôme observé : s'aggravait d'un aller-retour à l'autre, jusqu'au plafond).
                        Sidebar(model: model)
                            .frame(minWidth: 140, idealWidth: model.sidebarWidth ?? 220, maxWidth: 480)
                            .layoutPriority(1)
                    }
                    VSplitView {
                        HSplitView {
                            // Seul panneau sans plafond de largeur : lui seul absorbe un agrandissement ou un
                            // rétrécissement de la fenêtre, jamais le panneau de dossiers ni l'inspecteur -
                            // il peut toujours rétrécir jusqu'à son plancher plutôt que déborder (.clipped()).
                            GeometryReader { geo in
                                Group {
                                    // maxWidth/maxHeight : centre réellement le message "Ouvrir un dossier" dans
                                    // tout le panneau (GeometryReader, par défaut, n'aligne son contenu qu'en
                                    // haut à gauche) - ClipList, elle, gère déjà seule tout l'espace qu'on lui
                                    // donne et n'en a pas besoin.
                                    if model.root == nil { EmptyState(model: model).frame(maxWidth: .infinity, maxHeight: .infinity) }
                                    else { ClipList(model: model, availableWidth: geo.size.width) }
                                }.id(model.selected == nil)
                                // Largeur réelle de la grille (pour que haut/bas en vue grille sautent d'une
                                // vraie rangée, voir ClipGridLayout.columns) : son propre panneau la donne
                                // directement, plus besoin de soustraire la largeur d'un panneau voisin.
                                .onAppear { model.gridWidth = geo.size.width }
                                .onChange(of: geo.size.width) { _, w in model.gridWidth = w }
                            }
                            .clipped()
                            .frame(minWidth: 300, maxWidth: .infinity)
                            if model.showInspector, let sel = model.selected {
                                // layoutPriority : même correctif que le panneau de dossiers ci-dessus, pour la
                                // même raison - sans lui, l'inspecteur grandirait lui aussi lors d'un
                                // agrandissement de fenêtre plutôt que de laisser tout profiter à la grille/liste.
                                // idealWidth mémorisé : même correctif que pour le panneau de dossiers plus
                                // haut (voir le commentaire là-bas) pour la même réinsertion-après-masquage.
                                InspectorPanel(model: model, clip: sel)
                                    .frame(minWidth: 220, idealWidth: model.inspectorWidth ?? 276, maxWidth: 420)
                                    .layoutPriority(1)
                            }
                        }
                        .frame(minHeight: 200, maxHeight: .infinity)
                        if model.showPlayer && model.selected != nil {
                            // layoutPriority : pareil, à la verticale cette fois - sans lui, le lecteur grandirait
                            // lui aussi lors d'un agrandissement de fenêtre plutôt que de laisser tout profiter à
                            // la rangée grille/liste + inspecteur au-dessus de lui.
                            // idealHeight mémorisée : même correctif que pour le panneau de dossiers plus haut
                            // (voir le commentaire là-bas) pour la même réinsertion-après-masquage.
                            PlayerPanel(model: model)
                                .frame(minHeight: 220, idealHeight: model.playerHeight ?? 300, maxHeight: .infinity)
                                .layoutPriority(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Socle.bg)
            }
        }
        .background(Socle.bg)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear { model.installKeyMonitor() }
        .onAppear { if let a = ProcessInfo.processInfo.environment["KYNEDIT_ATELIER"] { model.atelier.add(urls: a.split(separator: ":").map { URL(fileURLWithPath: String($0)) }); model.tab = .atelier } }
        .sheet(isPresented: $model.showRename) { RenameSheet(model: model) }
        .onAppear { // au lancement : fenêtre à taille raisonnable, centrée dans l'écran
            DispatchQueue.main.async {
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
                TrafficLights.install(w)
                // On laisse AppKit choisir lui-même la taille de la fenêtre (zoom(nil) = le même calcul natif que
                // le bouton vert / Fenêtre > Zoom) plutôt qu'une formule maison ("min(1466, 95 % de l'écran)") :
                // ce calcul est piloté par le contenu réel, donc fiable quels que soient l'écran et son échelle —
                // vérifié sur deux configurations d'écran différentes, sans jamais reproduire le rognage ci-dessus.
                w.zoom(nil)
            }
            pinSidebarDefault()
            // Même rattrapage qu'ailleurs (voir plus bas) : au tout premier lancement, la fenêtre et son
            // NSSplitView viennent tout juste d'être créés, la passe de mise en page corrective de SwiftUI
            // peut donc elle aussi survenir après ce premier fixage (symptôme observé : panneau de dossiers
            // bien plus large que 220 pt par défaut dès le lancement, avant même d'ouvrir un dossier).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { pinSidebarDefault() }
        }
        .onAppear { // ouverture automatique d'un dossier pour les essais (KYNEDIT_OPEN=/chemin)
            if let p = ProcessInfo.processInfo.environment["KYNEDIT_OPEN"] { model.open(URL(fileURLWithPath: p)) }
        }
        // Un agrandissement/rétrécissement de la FENÊTRE elle-même (pas un ré-affichage de panneau, déjà traité
        // plus haut) redistribuait lui aussi de travers entre panneaux voisins - layoutPriority côté SwiftUI ne
        // suffisant pas à lui seul ici (et NSSplitView.setHoldingPriority, lui, plante : « A SplitView managed
        // by a SplitViewController cannot have its holdingPriorities modified », le HSplitView de SwiftUI étant
        // justement piloté par un tel contrôleur). Le seul levier qui marche reste donc le nôtre : réaffirmer la
        // taille de chaque panneau nous-mêmes. Pendant un glisser de bordure, un correctif léger à chaque passe
        // (pas d'écho différé, un prochain passage arrivera de toute façon) ; une fois relâchée
        // (didEndLiveResizeNotification), le correctif complet avec délai de grâce, pour que la toute dernière
        // passe de mise en page d'AppKit ne vienne pas corrompre les tailles mémorisées après coup.
        .onAppear {
            DispatchQueue.main.async {
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
                guard windowResizeTokens.isEmpty else { return }
                windowResizeTokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: w, queue: .main) { _ in repinExplorer() })
                windowResizeTokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: w, queue: .main) { _ in repinExplorerWithGrace() })
            }
        }
        // Filet complémentaire, pour d'autres accrocs ponctuels d'AppKit après un changement de forme du contenu
        // (indépendant du rognage historique du panneau de dossiers, qui passe maintenant par un vrai NSSplitView -
        // voir plus haut) : on force un vrai passage de mise en page + affichage sur la vue de contenu, idempotent
        // donc sans risque à chaque changement, avec un court délai qu'on relance à chaque nouveau changement —
        // un seul passage après que les changements se sont arrêtés.
        .onChange(of: model.selected) { _, _ in scheduleNudge() }
        // Même souci qu'au lancement (voir plus haut, `findAllSplitViews`), mais pour les poignées qui
        // n'existent qu'une fois un clip sélectionné (lecteur, inspecteur) - on ne peut donc les fixer qu'à ce
        // moment-là, pas au lancement. Au changement plutôt qu'une seule fois pour de bon : rouvrir un panneau
        // replié, ou revenir sur cet onglet après être passé par un autre (voir plus bas), doit lui aussi
        // retrouver sa taille plutôt que celle, quelconque, où NSSplitView l'aurait laissé la dernière fois
        // qu'il existait.
        // Appels différés supplémentaires : même correctif que le changement d'onglet plus bas (repinExplorer),
        // pour la même raison - réinsérer un sous-panneau dans son NSSplitView (ici) reconstruit celui-ci tout
        // autant qu'un aller-retour d'onglet, et un seul passage de fixage immédiat pouvait encore se faire
        // écraser par la passe de mise en page corrective de SwiftUI juste après (symptôme observé : le
        // panneau de dossiers réapparaissait bien plus large que sa largeur mémorisée). Ici, le show/hide est
        // en plus animé (withAnimation 0,2 s, voir plus haut) : son cortège de passes de mise en page peut
        // déborder du délai de 0,2 s qui suffisait pour un aller-retour d'onglet (non animé), d'où ce troisième
        // appel, plus tardif, en filet de sécurité - chacun des trois repousse aussi le délai de grâce de
        // l'observateur (voir SplitObserverBag.observe plus bas), donc rien de tout cela ne se fait capter en
        // retour comme un vrai glisser de l'utilisateur.
        // Les trois repincent tout l'Explorateur (repinExplorerWithGrace, pas seulement leur propre panneau) :
        // masquer/afficher N'IMPORTE LEQUEL de ces panneaux change la largeur dont dispose le NSSplitView
        // dossiers/grille-inspecteur dans son ensemble, et AppKit peut redistribuer cette largeur-là tout de
        // travers à cette occasion - pas juste au panneau qui vient d'apparaître ou de disparaître, mais aussi
        // à ses voisins qui n'ont pourtant pas bougé (symptôme observé : replier le panneau de dossiers faisait
        // grandir l'inspecteur de toute la largeur libérée au lieu de la laisser à la grille/liste, pourtant
        // sans qu'on y touche). Repincer les trois à chaque fois règle ça pour tout le monde d'un coup.
        .onChange(of: model.showSidebar) { _, _ in repinExplorerWithGrace() }
        .onChange(of: model.showPlayer && model.selected != nil) { _, _ in repinExplorerWithGrace() }
        .onChange(of: model.showInspector && model.selected != nil) { _, _ in repinExplorerWithGrace() }
        // Même repincement complet (grâce + deux passes différées) pour tout déclencheur connu de layoutToken
        // (voir AppModel.layoutToken) - notamment la sortie du plein écran : le seul rattrapage qui existait
        // pour ce cas-là passait par le ±2 pt de nudgeMainWindow (voir FullScreenPlayer), un simple
        // redimensionnement de FENÊTRE qui ne déclenche qu'un repincement léger, sans grâce ni passe différée
        // (voir repinExplorer plus bas) - pensé pour un glisser de bordure CONTINU, où « un prochain passage
        // arrivera de toute façon ». Ici, un aller-retour ponctuel une seule fois : si la vraie passe de mise
        // en page corrective d'AppKit tarde (le fil principal occupé, par exemple, par l'application d'une
        // LUT au moment de quitter le plein écran), elle peut arriver après le délai de grâce de ce
        // repincement léger sans qu'aucun second passage ne vienne la rattraper - d'où le panneau de dossiers
        // parfois trop large après un plein écran, surtout juste après avoir appliqué une LUT.
        .onChange(of: model.layoutToken) { _, _ in repinExplorerWithGrace() }
        // `selectedInfo` arrive après coup (sondage du fichier lancé dans une tâche async, voir AppModel.select) -
        // quasiment toujours encore nil au moment où pinPlayerDefaults() s'exécute juste au-dessus, d'où ce
        // second appel une fois l'info réellement là pour rattraper le rapport natif du clip.
        .onChange(of: model.selectedInfo) { _, _ in pinPreviewAspect() }
        // L'onglet Explorateur n'est affiché que dans une des branches du if/else plus haut : en revenir
        // détruit entièrement l'arbre SwiftUI (et donc les NSSplitView AppKit en dessous) le temps d'un autre
        // onglet, sans qu'aucun des changements ci-dessus ne se produise entre-temps pour redéclencher un
        // repositionnement - d'où les tailles perdues au retour sur cet onglet.
        .onChange(of: model.tab) { _, t in
            guard t == .explorer else { return }
            repinExplorer()
            // Un aller-retour d'onglet reconstruit, lui, les QUATRE NSSplitView à la fois (pas une simple
            // sélection de clip, qui n'en touche qu'un ou deux) : SwiftUI met plus d'un passage de mise en
            // page à vraiment se stabiliser, et un second passage pris trop tôt peut encore retoucher la
            // position tout seul après notre fixage - un second appel, un peu plus tard, rattrape ce cas sans
            // rien changer au chemin (simple sélection) qui marchait déjà du premier coup.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if model.tab == .explorer { repinExplorer() } }
        }
    }

    /// Même chose que repinExplorer() ci-dessous, mais pour un masquage/affichage de panneau (voir les trois
    /// .onChange juste au-dessus) plutôt qu'un changement d'onglet : extendGrace sur les trois rôles d'abord,
    /// et de façon synchrone (voir SplitObserverBag.extendGrace pour pourquoi), puis le même rattrapage à deux
    /// crans (immédiat + différé) qu'un aller-retour d'onglet, pour la même raison - plus d'un passage de mise
    /// en page avant que tout se stabilise, un panneau voisin pouvant être retouché sans qu'on l'ait masqué
    /// ou affiché lui-même (voir le commentaire sur les .onChange).
    private func repinExplorerWithGrace() {
        splitObservers.extendGrace("sidebar")
        splitObservers.extendGrace("playerHeight")
        splitObservers.extendGrace("inspectorWidth")
        repinExplorer()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { repinExplorer() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { repinExplorer() }
    }

    private func repinExplorer() {
        pinSidebarDefault()
        if model.showPlayer && model.selected != nil { pinPlayerDefaults() }
        if model.showInspector && model.selected != nil { pinInspectorDefault() }
    }

    /// [0] : poignée dossiers/reste - à la largeur mémorisée (ou 220 pt par défaut, voir AppModel.sidebarWidth).
    private func pinSidebarDefault() {
        guard model.showSidebar else { return }
        DispatchQueue.main.async {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = w.contentView else { return }
            content.layoutSubtreeIfNeeded()
            guard let split = Self.findAllSplitViews(in: content).first else { return }
            // Bornes alignées sur le frame(minWidth:...maxWidth:) du panneau (voir plus haut) : une valeur
            // sauvegardée hors de ces bornes (p. ex. capturée pendant l'un des accrocs de mise en page que ce
            // fixage même sert à éviter) ne doit pas se figer pour de bon - se corriger d'elle-même au lancement
            // suivant plutôt que de rester scrogneugneu indéfiniment.
            let w2 = min(max(140, model.sidebarWidth ?? 220), 480)
            split.setPosition(w2, ofDividerAt: 0)
            // count > 1, pas > 0 : ce NSSplitView, contrairement à ceux des trois autres poignées, reste le
            // MÊME objet masqué ou non (voir plus haut, repinExplorer) - masquer le panneau de dossiers ne
            // fait disparaître QUE son sous-panneau à lui, pas tout ce NSSplitView ; une fois caché, subviews[0]
            // n'est donc plus le panneau de dossiers mais celui de la grille/liste à sa place, et une notification
            // de redimensionnement reçue à ce moment-là (le masquage lui-même en déclenche une) écrivait la
            // largeur, bien plus grande, de CE panneau-là dans sidebarWidth - d'où le panneau de dossiers
            // réapparaissant toujours plus large d'un aller-retour à l'autre jusqu'au plafond de 480 pt, un seul
            // cycle masquer/afficher y suffisant déjà.
            splitObservers.observe("sidebar", split) { if split.subviews.count > 1 { model.sidebarWidth = min(max(140, Double(split.subviews[0].frame.width)), 480) } }
        }
    }

    private func pinPlayerDefaults() {
        DispatchQueue.main.async {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = w.contentView else { return }
            content.layoutSubtreeIfNeeded()
            let splits = Self.findAllSplitViews(in: content)
            // [1] : la poignée verticale grille+inspecteur / lecteur - le lecteur à la hauteur mémorisée (ou
            // 300 pt par défaut) plutôt que ce que NSSplitView lui donnerait sinon (même souci qu'au lancement
            // pour le panneau de dossiers, en hauteur cette fois : sans plafond, voir ContentView, le lecteur
            // peut se retrouver bien plus grand que voulu).
            guard splits.count > 1 else { return }
            let split = splits[1]
            // Plancher aligné sur le frame(minHeight:...) du lecteur (voir plus haut) ; pas de plafond déclaré
            // côté vue, mais une valeur sauvegardée sous ce plancher (même accroc de mise en page que pour le
            // panneau de dossiers ci-dessus) ne doit pas non plus se figer.
            let h = max(220, model.playerHeight ?? 300)
            split.setPosition(max(0, split.bounds.height - h), ofDividerAt: 0)
            splitObservers.observe("playerHeight", split) { if split.subviews.count > 1 { model.playerHeight = max(220, Double(split.subviews[1].frame.height)) } }
        }
        pinPreviewAspect()
    }

    /// [3] : à l'intérieur du lecteur, aperçu/infos - à la largeur mémorisée si l'utilisateur l'a déjà réglée
    /// à la main (prioritaire, même sur un nouveau clip : une fois choisie, cette taille-là devient le nouveau
    /// défaut, comme le reste de la disposition), sinon à la largeur réelle du clip (son rapport natif × la
    /// hauteur qu'il vient de recevoir) pour qu'un premier affichage n'ait pas de bandes noires évitables, et
    /// à défaut (métadonnées pas encore chargées, voir l'onChange plus haut) à 400 pt.
    private func pinPreviewAspect() {
        DispatchQueue.main.async {
            guard model.showPlayer, model.selected != nil,
                  let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = w.contentView else { return }
            content.layoutSubtreeIfNeeded()
            let splits = Self.findAllSplitViews(in: content)
            guard splits.count > 3 else { return }
            let split = splits[3]
            let w2: CGFloat
            if let saved = model.previewWidth {
                w2 = max(60, saved)
            } else if let i = model.selectedInfo, i.width > 0, i.height > 0 {
                let aspect = CGFloat(i.width) / CGFloat(i.height)
                w2 = min(max(60, split.bounds.height * aspect), max(60, split.bounds.width - 280))
            } else {
                w2 = 400
            }
            split.setPosition(w2, ofDividerAt: 0)
            splitObservers.observe("previewWidth", split) { if split.subviews.count > 0 { model.previewWidth = max(60, Double(split.subviews[0].frame.width)) } }
        }
    }

    private func pinInspectorDefault() {
        DispatchQueue.main.async {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = w.contentView else { return }
            content.layoutSubtreeIfNeeded()
            let splits = Self.findAllSplitViews(in: content)
            // [2] : grille/inspecteur - l'inspecteur à sa largeur mémorisée (ou 276 pt par défaut) plutôt que
            // ce que NSSplitView lui donnerait sinon (même souci qu'au lancement, voir pinPlayerDefaults juste
            // au-dessus).
            guard splits.count > 2 else { return }
            let split = splits[2]
            // Bornes alignées sur le frame(minWidth:...maxWidth:) de l'inspecteur (voir plus haut), même raison
            // que pour le panneau de dossiers ci-dessus.
            let w2 = min(max(220, model.inspectorWidth ?? 276), 420)
            split.setPosition(max(0, split.bounds.width - w2), ofDividerAt: 0)
            splitObservers.observe("inspectorWidth", split) { if split.subviews.count > 1 { model.inspectorWidth = min(max(220, Double(split.subviews[1].frame.width)), 420) } }
        }
    }

    @State private var nudgeWorkItem: DispatchWorkItem?
    /// Un seul sac pour les quatre poignées : voir SplitObserverBag plus bas.
    @State private var splitObservers = SplitObserverBag()
    /// Juste pour ne les enregistrer qu'une fois (voir le .onAppear du redimensionnement de fenêtre plus haut).
    @State private var windowResizeTokens: [NSObjectProtocol] = []

    private func scheduleNudge() {
        nudgeWorkItem?.cancel()
        let item = DispatchWorkItem {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let v = w.contentView else { return }
            v.needsLayout = true
            v.layoutSubtreeIfNeeded()
            v.needsDisplay = true
            v.displayIfNeeded()
        }
        nudgeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    /// Tous les NSSplitView trouvés (parcours en profondeur, la vue elle-même d'abord), dans l'ordre où notre
    /// arbre de vues les empile : [0] dossiers/reste, [1] grille+inspecteur / lecteur, [2] grille/inspecteur,
    /// [3] aperçu/infos à l'intérieur du lecteur (les deux derniers n'existent qu'une fois un clip sélectionné)
    /// - pour fixer, par-dessus l'idée que s'en fait SwiftUI, la position initiale de chaque séparateur.
    private static func findAllSplitViews(in view: NSView) -> [NSSplitView] {
        var found: [NSSplitView] = []
        if let s = view as? NSSplitView { found.append(s) }
        for sub in view.subviews { found.append(contentsOf: findAllSplitViews(in: sub)) }
        return found
    }
}

/// Mémorise pour chaque poignée (nommée par rôle, pas par instance - voir plus bas) le jeton de son
/// observateur « didResizeSubviews » : prévient tout glisser de l'utilisateur, pour mémoriser la taille
/// qu'il vient de choisir (voir AppModel.sidebarWidth et consorts) sans attendre qu'il relâche la souris.
/// Par rôle, pas par instance de NSSplitView : chaque fois que l'Explorateur est reconstruit (changement
/// d'onglet, panneau replié puis rouvert), une poignée du même rôle existe sous un objet tout différent -
/// `observe` ne réabonne que si l'instance a effectivement changé, pour ne jamais empiler les observateurs
/// sur une poignée qui, elle, n'a pas bougé (un simple redimensionnement de fenêtre, par exemple).
///
/// Délai de grâce après chaque appel : NSSplitView prévient de CE redimensionnement-ci (le nôtre, celui
/// qu'on vient de lui imposer) comme de n'importe quel autre - pas moyen de distinguer, à la notification
/// seule, notre propre appel à `setPosition` d'un vrai glisser de l'utilisateur. Pire, le correctif de
/// cette session (le « lean toward max » d'une poignée externe) montre que SwiftUI peut, juste après, se
/// redonner la main et retoucher la position tout seul - une seconde notification, illégitime celle-là,
/// qu'on enregistrerait sinon comme si l'utilisateur l'avait voulue, écrasant pour de bon la bonne valeur
/// qu'on venait de fixer. Ignorer toute notification dans les 500 ms qui suivent un appel à `observe` -
/// bien plus qu'il n'en faut à SwiftUI pour se corriger, bien moins qu'un vrai glisser à la souris ne
/// prendrait pour démarrer juste après une sélection ou un changement d'onglet - couvre les deux sans rien
/// complexifier de plus.
@MainActor
final class SplitObserverBag {
    private var tokens: [String: (token: NSObjectProtocol, split: NSSplitView)] = [:]
    /// Instant jusqu'où ignorer les notifications de chaque rôle - voir plus bas pourquoi il faut le
    /// pouvoir repousser même quand l'observateur existe déjà.
    private var readyAt: [String: DispatchTime] = [:]
    func observe(_ role: String, _ split: NSSplitView, onChange: @escaping () -> Void) {
        // Repoussé à chaque appel, pas seulement à la création de l'observateur : un pin*Default() (voir
        // plus haut) rappelle cette méthode sur le MÊME NSSplitView à chaque réaffichage de panneau, pas
        // seulement au lancement - sans ce repoussement, le délai de grâce ne jouait qu'une fois pour de
        // bon dans toute la vie de l'app, et la correction de mise en page de SwiftUI qui suit notre propre
        // repositionnement forcé (juste après) se faisait capter et réécrire aussitôt dans les préférences,
        // ce qui faisait ressurgir le même panneau trop large à CHAQUE réaffichage passé le tout premier.
        readyAt[role] = DispatchTime.now() + 0.5
        if let existing = tokens[role], existing.split === split { return }
        if let existing = tokens[role] { NotificationCenter.default.removeObserver(existing.token) }
        let token = NotificationCenter.default.addObserver(forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: .main) { [weak self] _ in
            guard let self, let deadline = self.readyAt[role], DispatchTime.now() >= deadline else { return }
            onChange()
        }
        tokens[role] = (token, split)
    }
    /// Repousse le délai de grâce d'un rôle tout seul, sans toucher à son observateur - à appeler bien AVANT
    /// le pin*Default() qui suit (voir ses appelants) : réafficher un panneau réinsère son sous-panneau dans
    /// un NSSplitView déjà vivant (voir pinSidebarDefault), dont la toute première passe de mise en page lui
    /// donne souvent, le temps d'un instant, une largeur bien plus grande que prévu (la sienne entière, ou
    /// presque) avant de se stabiliser - et cette passe-là peut survenir avant même que notre pin*Default(),
    /// lui différé d'un cran (DispatchQueue.main.async), n'ait eu la main pour fixer le délai de grâce depuis
    /// observe(). Le fixer ici, de façon synchrone, dès le changement de visibilité, ferme cette fenêtre.
    func extendGrace(_ role: String, by seconds: Double = 0.8) {
        readyAt[role] = DispatchTime.now() + seconds
    }
}

func button(_ title: String, main: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.system(size: 12, weight: .semibold)).tracking(0.5).lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(height: 28)
            .background(main ? Socle.action : Socle.control, in: RoundedRectangle(cornerRadius: 5))
            .foregroundColor(main ? Socle.onAction : Socle.text)
    }.buttonStyle(.plain)
}

/// Variante symbole seul de `button()` ci-dessus (même fond/coins), pour une action fréquente du lecteur
/// (marqueur, sous-clip) qui n'a plus la place pour son intitulé une fois la rangée resserrée - voir PlayerPanel.
func iconButton(_ systemName: String, main: Bool = false, help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: systemName).font(.system(size: 13, weight: .semibold))
            .frame(width: 36, height: 28)
            .background(main ? Socle.action : Socle.control, in: RoundedRectangle(cornerRadius: 5))
            .foregroundColor(main ? Socle.onAction : Socle.text)
    }.buttonStyle(.plain).help(help)
}

/// Bouton de barre d'outils pour montrer/cacher un panneau (voir AppModel.showSidebar et consorts) : symbole
/// seul, mis en évidence quand le panneau est affiché - même langage que les onglets juste à côté (fond plein
/// quand actif), pas le bouton texte `button()` ci-dessus qui n'a pas de variante symbole.
func panelToggle(_ systemName: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
    Image(systemName: systemName).font(.system(size: 13))
        .foregroundColor(active ? Socle.textStrong : Socle.muted)
        .frame(width: 28, height: 28)
        .background(active ? Socle.control : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .help(help)
}

struct EmptyState: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Text(L("empty.title")).font(.system(size: 15)).foregroundColor(Socle.textStrong)
            Brand.text(L("app.tagline")).foregroundColor(Socle.muted)
            button(L("action.open"), main: true) { model.chooseFolder() }
            Text(L("empty.note")).font(.system(size: 11)).foregroundColor(Socle.subtle)
        }
    }
}

struct Sidebar: View {
    let model: AppModel
    var body: some View {
        // SubfoldersToggle hors du ScrollView, pas en première ligne de son contenu : sinon il défile avec
        // le reste et disparaît dès que l'arbre de dossiers dépasse la hauteur du panneau - toujours visible
        // en haut désormais, quelle que soit la position du défilement.
        VStack(alignment: .leading, spacing: 0) {
            SubfoldersToggle(model: model).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10)
            // Bug d'AppKit (pas le nôtre : reproduit même sans ScrollView à deux axes, par exemple en sélectionnant
            // un clip, ce qui fait apparaître l'inspecteur et le lecteur) : par moments le bord gauche de ce panneau
            // s'affiche rogné de quelques points, le temps d'un rafraîchissement — intermittent, pas lié de façon stable
            // à une marge précise (essayé jusqu'à 80 pt sans l'éliminer de façon fiable), donc vraisemblablement un
            // problème de composition d'image côté AppKit plutôt que notre mise en page. On n'en fait pas plus ici :
            // se rattraper tout seul semble être le comportement normal (prochain rafraîchissement).
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // N'apparaît que si au moins un favori existe : sinon une section vide n'apporterait rien,
                    // juste de la hauteur perdue pour qui n'en a jamais ajouté (voir AppModel.favoriteFolders).
                    if !model.favoriteFolders.isEmpty {
                        FavoritesHeader(model: model)
                        if model.favoritesExpanded {
                            ForEach(model.favoriteNodes, id: \.url) { node in FolderRow(node: node, model: model) }
                        }
                        Divider().padding(.vertical, 8)
                    }
                    Text(L("sidebar.volumes").uppercased()).font(.system(size: 10.5)).tracking(0.8)
                        .foregroundColor(Socle.subtle).padding(.bottom, 4)
                    ForEach(model.volumeNodes, id: \.url) { node in FolderRow(node: node, model: model) }
                }.padding(.horizontal, 12).padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Socle.surface)
    }
}

/// En-tête repliable du panneau Favoris (voir AppModel.favoriteFolders/favoritesExpanded) : même chevron que
/// FolderRow, pour que le geste de repli soit cohérent avec celui des dossiers eux-mêmes.
private struct FavoritesHeader: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundColor(Socle.subtle)
                .rotationEffect(.degrees(model.favoritesExpanded ? 90 : 0)).frame(width: 9)
            Text(L("sidebar.favorites").uppercased()).font(.system(size: 10.5)).tracking(0.8).foregroundColor(Socle.subtle)
        }
        .contentShape(Rectangle().inset(by: -3)).padding(.bottom, 4)
        .onTapGesture { model.favoritesExpanded.toggle() }
    }
}

/// Bouton « Sous-dossiers » du volet latéral : symbole seul par défaut (assez grand pour rester lisible),
/// avec son intitulé qui n'apparaît qu'au survol pour ne pas alourdir le haut du panneau.
private struct SubfoldersToggle: View {
    let model: AppModel
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: model.includeSubfolders ? "folder.fill" : "folder")
                .font(.system(size: 16))
                .foregroundColor(model.includeSubfolders ? Socle.accentText : Socle.subtle)
                .frame(width: 18)
            if hovering {
                Text(L("filter.subfolders")).font(.system(size: 11.5)).foregroundColor(Socle.muted).lineLimit(1)
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 2)
        .contentShape(Rectangle())
        .onTapGesture { model.includeSubfolders.toggle() }
        .onHover { hovering = $0 }
        .help(L("filter.subfolders"))
    }
}

private struct ListContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Hauteur naturelle (non tronquée par le défilement) de la colonne de facette la plus haute - voir `facetColumn`
/// et `filterPanelEffectiveHeight` : plusieurs colonnes la posent, on garde la plus grande des valeurs reçues.
private struct FacetContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Applique un modificateur seulement si `condition` est vraie, sans changer le type de la vue dans le cas
/// contraire (utile pour poser `.onDrag` sur toutes les colonnes d'en-tête sauf `name`).
extension View {
    @ViewBuilder func ifTrue<V: View>(_ condition: Bool, _ transform: (Self) -> V) -> some View {
        if condition { transform(self) } else { self }
    }
}

struct ClipList: View {
    let model: AppModel
    /// Largeur réellement disponible pour la liste (déjà calculée par `ContentView`, qui en tient compte pour
    /// placer ce panneau) : transmise en paramètre plutôt que remesurée ici par un `GeometryReader` interne, dont
    /// le premier relevé peut arriver en retard d'une passe de mise en page AppKit juste après un changement de
    /// sélection (ce `GeometryReader` est alors entièrement recréé avec la vue, voir le `.id` au point d'appel) -
    /// ce qui a longtemps laissé le bouton Colonnes se repositionner correctement (lui, réactif en continu) tandis
    /// que Nom restait figée à l'ancienne largeur, plus large (calculée une seule fois, de travers).
    let availableWidth: CGFloat
    @State private var listContentHeight: CGFloat = 0
    /// Déplié/replié du panneau de filtre « à la Lightroom » (voir `filterPanel`) : état d'affichage pur,
    /// pas persisté - repart replié à chaque lancement, comme un menu plutôt qu'un panneau de réglage.
    @State private var showFilterPanel = false
    /// Hauteur naturelle (non tronquée) de la colonne de facette la plus haute, pour que le panneau se réduise
    /// à son contenu quand il y a peu de valeurs à filtrer (voir `filterPanelEffectiveHeight`) plutôt que de
    /// toujours occuper `model.filterPanelHeight ?? 150`, même pour une seule valeur par champ.
    @State private var facetContentHeight: CGFloat = 0
    /// Largeur occupée par Nom tant qu'elle n'a pas été redimensionnée à la main (`model.width(for: .name)`
    /// reste alors `nil`) : voir `recomputeAutoNameWidth`, qui explique pourquoi ce n'est PAS une simple mesure
    /// passive du rendu.
    @State private var autoNameWidth: CGFloat = 220
    /// Largeur de la colonne au début du glissement en cours, par colonne (vide hors glissement) : la base sur
    /// laquelle ajouter `translation.width`, pour ne pas accumuler l'écart à chaque rafraîchissement de la vue.
    @State private var dragStartWidths: [ListColumn: CGFloat] = [:]
    /// Somme des largeurs de colonnes visibles (Nom comprise) : sert à savoir si le contenu dépasse la largeur
    /// du panneau, pour activer le défilement horizontal plutôt que de laisser les dernières colonnes se faire
    /// couper hors champ (comme le Finder).
    private var totalColumnsWidth: CGFloat {
        let nameW = model.width(for: .name) ?? autoNameWidth
        let others = model.columnOrder.filter { model.visibleColumns.contains($0) }
            .reduce(CGFloat(0)) { $0 + (model.width(for: $1) ?? 90) }
        return nameW + others
    }
    /// Recalcule la largeur « automatique » de Nom tant qu'elle n'a pas été redimensionnée à la main, à partir
    /// de la largeur du panneau et de la somme des AUTRES colonnes visibles - mais seulement quand on nous
    /// appelle (taille du panneau, colonnes affichées), jamais en réaction au redimensionnement d'une AUTRE
    /// colonne. Avant, Nom se redimensionnait tout seul par simple mesure passive de ce qu'affichait le
    /// `HStack` flexible : glisser SIZE grandissait bien SIZE, mais rognait la place de Nom d'exactement
    /// autant, ce qui annulait presque le déplacement visible du bord sous la souris (elle semblait ne pas la
    /// suivre). En figeant Nom entre deux appels explicites, grandir une colonne grandit maintenant vraiment
    /// la largeur totale (défilement si besoin), sans toucher à Nom ni à rien avant elle - comme le Finder.
    private func recomputeAutoNameWidth(_ panelWidth: CGFloat) {
        guard model.columnWidths[.name] == nil else { return } // déjà fixée à la main, rien à recalculer
        let others = model.columnOrder.filter { model.visibleColumns.contains($0) }
            .reduce(CGFloat(0)) { $0 + (model.width(for: $1) ?? 90) }
        // 11 = marges leading(4) + trailing(7) communes à l'en-tête et aux lignes (voir leur `.padding` plus bas).
        autoNameWidth = max(150, panelWidth - 11 - others)
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .trailing, spacing: 6) {
                HStack {
                    // Nom du dossier + statut de scan : priorité de mise en page basse et tronqués sur une ligne,
                    // pour que ce soit eux qui cèdent la place quand la fenêtre est étroite - jamais les filtres
                    // (étoiles/labels) à droite, qui doivent toujours rester entièrement visibles.
                    Text(model.root?.lastPathComponent ?? "").font(.system(size: 12, weight: .semibold)).foregroundColor(Socle.textStrong)
                        .lineLimit(1).truncationMode(.middle).layoutPriority(-1)
                    Text(model.scanning ? L(model.scanned == 1 ? "scan.progress.one" : "scan.progress", model.scanned) : L(model.clips.count == 1 ? "scan.done.one" : "scan.done", model.clips.count))
                        .foregroundColor(Socle.muted).lineLimit(1).fixedSize().layoutPriority(-1)
                    Spacer(minLength: 8)
                    filters.layoutPriority(1)
                    HStack(spacing: 2) {
                        ForEach([true, false], id: \.self) { g in
                            Text(L(g ? "view.grid" : "view.list")).font(.system(size: 12))
                                .padding(.horizontal, 9).padding(.vertical, 3)
                                .background(model.gridMode == g ? Color(hex: 0x404040) : Socle.control, in: RoundedRectangle(cornerRadius: 4))
                                .foregroundColor(model.gridMode == g ? Socle.textStrong : Socle.text)
                                .onTapGesture { model.gridMode = g }
                        }
                    }.layoutPriority(1)
                }
                // Puces des filtres actifs (hors recherche libre), avec réinitialisation en un geste : visibles
                // seulement si au moins un filtre est actif, pour ne pas alourdir l'en-tête sinon.
                if model.filtersActive { activeFilterChips }
            }.padding(.horizontal, 16).padding(.vertical, 8)
            if showFilterPanel { Divider().overlay(Color(hex: 0x2E2E2E)); filterPanel; filterPanelResizeHandle }
            Divider().overlay(Color(hex: 0x2E2E2E))
            if model.gridMode {
                if model.clips.isEmpty && !model.scanning {
                    Text(L("empty.folder")).foregroundColor(Socle.subtle).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { ClipGrid(model: model) }
            } else {
            // Tout l'en-tête et les lignes vivent dans UN défilement horizontal commun (plutôt que l'en-tête
            // fixe + lignes seules à défiler avant) : sinon, élargir des colonnes au-delà de la largeur du
            // panneau coupait les dernières (KEYWORDS, Colonnes...) sans aucun moyen de les voir. `.frame`
            // en bas force le contenu à au moins la largeur du panneau (remplissage normal, comme avant) ou à
            // la somme des colonnes si elle dépasse (défilement, comme le Finder).
            GeometryReader { outerH in
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            listHeaderCell(.name)
                            ForEach(model.columnOrder.filter { model.visibleColumns.contains($0) }) { c in listHeaderCell(c) }
                        }
                        .overlay(alignment: .topLeading) { resizeHandles }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Mêmes marges que chaque ligne (EdgeInsets leading 4/trailing 7 plus bas) : sinon, la colonne
                        // Nom - de largeur flexible dans l'en-tête comme dans les lignes - n'obtient pas le même espace
                        // disponible dans les deux cas, et les colonnes fixes qui la suivent dérivent par rapport à l'en-tête.
                        .padding(EdgeInsets(top: 5, leading: 4, bottom: 5, trailing: 7))
                        // Comme le Finder : clic droit sur l'en-tête (sur une cellule ou l'espace vide à droite,
                        // le menu couvrant toute la rangée) pour choisir les colonnes affichées - remplace l'ancien
                        // bouton Colonnes flottant, qui se plaçait mal selon la langue/largeur de son libellé et
                        // demandait toute une plomberie (préférence de largeur, réservation d'espace) pour ça.
                        .contextMenu { columnToggles }
                        Divider().overlay(Color(hex: 0x2E2E2E))
                        if model.clips.isEmpty && !model.scanning {
                            Text(L("empty.folder")).foregroundColor(Socle.subtle).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            // ScrollView + LazyVStack plutôt qu'un `List` natif (NSTableView) : ce dernier capte tout clic
                            // dans son propre cadre, y compris sous la dernière rangée, et ne laisse jamais passer un clic
                            // vers une vue placée derrière lui - le même geste « espace vide » que ClipGrid y était donc
                            // sans effet. Même technique ici : un calque vide sous le contenu, au moins aussi haut que la
                            // zone visible et que le contenu réel (voir le commentaire équivalent dans ClipGrid).
                            GeometryReader { outerV in
                                ScrollView {
                                    ZStack(alignment: .topLeading) {
                                        Color.clear.frame(maxWidth: .infinity, minHeight: max(outerV.size.height, listContentHeight))
                                            .contentShape(Rectangle()).onTapGesture { model.deselectAll() }
                                        LazyVStack(spacing: 0) {
                                            ForEach(model.clips) { c in
                                                HStack(spacing: 0) {
                                                    // Hauteur fixe sur chaque cellule, pas seulement sur la ligne : `label` est
                                                    // un HStack vide quand le clip n'a pas d'étiquette (aucune hauteur propre),
                                                    // ce qui faisait des lignes plus basses que les autres avant que les
                                                    // traits de séparation (depuis supprimés ici) ne soient uniformes.
                                                    // Comme le Finder : pas de trait vertical dans le contenu, seulement
                                                    // dans l'en-tête - deux styles de trait différents (un court par
                                                    // cellule contre un continu sur toute la liste) étaient plus confus
                                                    // que pas de trait du tout.
                                                    listRowCell(.name, c).frame(height: rowCellHeight)
                                                    ForEach(model.columnOrder.filter { model.visibleColumns.contains($0) }) { col in
                                                        listRowCell(col, c).frame(height: rowCellHeight)
                                                    }
                                                }
                                                .font(.system(size: 12)).padding(EdgeInsets(top: rowVerticalPadding, leading: 4, bottom: rowVerticalPadding, trailing: 7))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(model.selection.contains(c.path) ? Socle.control : Color.clear)
                                                .contentShape(Rectangle())
                                                .onTapGesture(count: 1) { model.click(c) }
                                                .clipMenu(c, model)
                                            }
                                        }.background(GeometryReader { g in Color.clear.preference(key: ListContentHeightKey.self, value: g.size.height) })
                                    }
                                }.onPreferenceChange(ListContentHeightKey.self) { listContentHeight = $0 }
                            }
                        }
                    }
                    .frame(minWidth: max(availableWidth, totalColumnsWidth), minHeight: outerH.size.height, alignment: .topLeading)
                }
                .onAppear { recomputeAutoNameWidth(availableWidth) }
                .onChange(of: availableWidth) { recomputeAutoNameWidth($0) }
                .onChange(of: model.visibleColumns) { _ in recomputeAutoNameWidth(availableWidth) }
            }
            }
        }
    }
    private func filterLabel(_ t: String, active: Bool) -> some View {
        Text(t).lineLimit(1).frame(minWidth: 50)
            .font(.system(size: 11)).foregroundColor(active ? Socle.accentText : Socle.muted).padding(.horizontal, 8).frame(height: 24).background(Socle.control, in: RoundedRectangle(cornerRadius: 4))
    }
    private var filters: some View {
        HStack(spacing: 10) {
            // Résolution/cadence/codec/ISO/obturation/ouverture/mots-clés : un seul bouton qui déplie le
            // panneau « à la Lightroom » (voir `filterPanel`) plutôt qu'un menu par champ - ces champs se
            // combinent librement entre eux, ce qu'un menu à choix unique par champ ne permettait pas.
            Button { showFilterPanel.toggle() } label: { filterLabel(L("filter.panel"), active: showFilterPanel || model.fieldFilters.values.contains { !$0.isEmpty }) }
                .buttonStyle(.plain)
            StarRating(value: model.ratingMin, size: 13) { model.ratingMin = model.ratingMin == $0 ? 0 : $0 }
            ForEach(1...3, id: \.self) { c in
                Circle().fill(labelColors[c]).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(model.colorFilter == c ? Color.white : .clear, lineWidth: 1.5).padding(-3))
                    .contentShape(Rectangle().inset(by: -4)).onTapGesture { model.colorFilter = model.colorFilter == c ? 0 : c }
            }
            // Comme les étoiles/couleurs juste avant : toujours visible, pas replié dans le panneau de filtre -
            // ne montrer que la vidéo (images, audio comme avant une fois désactivé).
            Image(systemName: model.videoOnly ? "video.fill" : "video")
                .font(.system(size: 13)).foregroundColor(model.videoOnly ? Socle.accentText : Socle.subtle)
                .contentShape(Rectangle().inset(by: -4)).onTapGesture { model.videoOnly.toggle() }
                .help(L("filter.videosOnly"))
        }.padding(.trailing, 8)
    }

    /// Panneau de filtre « à la Lightroom » : une colonne par champ filtrable (voir `FilterField`), chacune
    /// listant ses valeurs distinctes sous le dossier avec leur nombre de clips - cliquer une valeur la
    /// bascule (OR au sein d'une colonne, AND entre colonnes, voir `AppModel.fieldFilters`). Repliable
    /// (bouton dans `filters`) pour ne pas occuper en permanence une bande de hauteur fixe au-dessus de la grille.
    @ViewBuilder private var filterPanel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 20) {
                ForEach(FilterField.allCases) { field in facetColumn(field) }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(height: filterPanelEffectiveHeight)
        .background(Socle.sunken)
        .onPreferenceChange(FacetContentHeightKey.self) { facetContentHeight = $0 }
    }

    /// Hauteur appliquée au panneau : celle choisie à la main si l'utilisateur a déjà glissé la poignée, sinon
    /// la hauteur naturelle du contenu (en-tête + lignes de la colonne la plus haute, voir `facetColumn`), bornée
    /// comme la poignée elle-même (80…400) - mais sans plancher en-dessous pour l'ajustement automatique : avec
    /// une poignée à 80, un dossier à une seule valeur par champ (comme la capture d'écran qui a motivé ce
    /// réglage) gardait un grand bandeau quasi vide au-dessus de la grille.
    private var filterPanelEffectiveHeight: CGFloat {
        if let h = model.filterPanelHeight { return h }
        let chrome: CGFloat = 40 // en-tête de colonne + interligne + padding vertical du panneau
        return min(facetContentHeight + chrome, 400)
    }

    @State private var filterPanelDragStart: CGFloat?
    /// Poignée de redimensionnement du panneau de filtre, à la souris comme les quatre panneaux macro de
    /// l'Explorateur (voir AppModel.filterPanelHeight) - mais en simple glissière SwiftUI plutôt qu'une
    /// poignée NSSplitView : ce panneau n'est pas l'un de ces quatre-là, juste un sous-élément de celui
    /// grille/liste, pas besoin de toute la machine SplitObserverBag/pin* pour lui seul.
    private var filterPanelResizeHandle: some View {
        Rectangle().fill(Color(hex: 0x2E2E2E)).frame(height: 1)
            .overlay(Rectangle().fill(Color.clear).frame(height: 7).contentShape(Rectangle()))
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { v in
                    let base = filterPanelDragStart ?? (model.filterPanelHeight ?? 150)
                    if filterPanelDragStart == nil { filterPanelDragStart = base }
                    model.filterPanelHeight = min(max(80, base + v.translation.height), 400)
                }
                .onEnded { _ in filterPanelDragStart = nil })
    }

    private func facetColumn(_ field: FilterField) -> some View {
        let counts = model.facetCounts(field)
        let selected = model.fieldFilters[field] ?? []
        return VStack(alignment: .leading, spacing: 4) {
            Text(L(field.titleKey).uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.5).foregroundColor(Socle.subtle)
            if counts.isEmpty {
                Text("–").font(.system(size: 11)).foregroundColor(Socle.subtle)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(counts, id: \.value) { entry in
                            let on = selected.contains(entry.value)
                            HStack(spacing: 6) {
                                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 10)).foregroundColor(on ? Socle.accentText : Socle.subtle)
                                Text(entry.value).font(.system(size: 11)).foregroundColor(Socle.text).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(entry.count)").font(.system(size: 10)).foregroundColor(Socle.subtle)
                            }
                            .contentShape(Rectangle()).onTapGesture { toggleFilterValue(field, entry.value) }
                        }
                    }
                    // Mesure la hauteur non tronquée des lignes (voir `filterPanelEffectiveHeight`) : posée ici,
                    // dans le contenu défilant, plutôt que sur la `ScrollView` elle-même, qui elle épouse toujours
                    // la hauteur qu'on lui offre au lieu de la sienne propre.
                    .background(GeometryReader { g in Color.clear.preference(key: FacetContentHeightKey.self, value: g.size.height) })
                }
            }
        }.frame(width: 170, alignment: .leading)
    }

    private func toggleFilterValue(_ field: FilterField, _ value: String) {
        var set = model.fieldFilters[field] ?? []
        if !set.insert(value).inserted { set.remove(value) }
        model.fieldFilters[field] = set.isEmpty ? nil : set
    }

    /// Une puce par valeur de filtre active (hors recherche libre), avec un bouton de réinitialisation globale à la fin.
    private var activeFilterChips: some View {
        HStack(spacing: 6) {
            ForEach(FilterField.allCases) { field in
                ForEach((model.fieldFilters[field] ?? []).sorted(), id: \.self) { v in chip(v) { toggleFilterValue(field, v) } }
            }
            if model.ratingMin > 0 { chip(String(repeating: "★", count: model.ratingMin)) { model.ratingMin = 0 } }
            if model.colorFilter > 0 { chip(L("label.\(model.colorFilter)")) { model.colorFilter = 0 } }
            if model.videoOnly { chip(L("filter.videosOnly")) { model.videoOnly = false } }
            Button(L("filter.reset")) { model.resetFilters() }.buttonStyle(.plain).font(.system(size: 11)).foregroundColor(Socle.accentText)
        }
    }
    private func chip(_ text: String, _ clear: @escaping () -> Void) -> some View {
        HStack(spacing: 4) { Text(text).lineLimit(1); Text("✕").foregroundColor(Socle.subtle) }
            .font(.system(size: 11)).foregroundColor(Socle.textStrong).padding(.horizontal, 7).frame(height: 20)
            .background(Socle.control, in: RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle()).onTapGesture(perform: clear)
    }

    /// Contenu du menu contextuel « Colonnes » (clic droit sur l'en-tête, vue liste uniquement) : case à cocher
    /// par colonne optionnelle ; `name` est toujours affichée, donc absente de la liste.
    @ViewBuilder private var columnToggles: some View {
        ForEach(ListColumn.allCases.filter { $0 != .name }) { c in
            Toggle(L(c.titleKey), isOn: Binding(
                get: { model.visibleColumns.contains(c) },
                set: { on in if on { model.visibleColumns.insert(c) } else { model.visibleColumns.remove(c) } }))
        }
    }

    /// Hauteur fixe d'une cellule d'en-tête (texte + éventuelle flèche de tri) : sans elle, la poignée de
    /// redimensionnement - un `Rectangle` sans hauteur propre - prend toute la hauteur proposée par le
    /// conteneur (potentiellement énorme, proposée par la ScrollView en dessous), ce qui gonflait tout l'en-
    /// tête ; c'est ce qui causait la colonne « beaucoup trop haute » remontée par l'utilisateur.
    private let headerCellHeight: CGFloat = 16
    /// Même principe que `headerCellHeight`, pour les lignes (police 12 au lieu de 10.5 - un peu plus haute).
    private let rowCellHeight: CGFloat = 16
    /// Espace laissé entre le texte d'une cellule et le trait de séparation à sa droite : sans lui, le texte
    /// (tronqué) touche directement la ligne, les deux se confondant presque visuellement.
    private let cellTrailingGap: CGFloat = 6
    /// Même chose côté gauche : sans lui, le texte d'une cellule (ex. TYPE) touche directement le trait de
    /// séparation de la colonne précédente - visible surtout dans l'en-tête, où le texte est court et collé
    /// au bord. Posé À L'INTÉRIEUR de la largeur fixe de la cellule (comme `cellTrailingGap`), pas en plus :
    /// le trait de séparation reste pile sur la largeur stockée, seul le texte démarre un peu plus loin.
    private let cellLeadingGap: CGFloat = 6
    /// Marge verticale d'une ligne, posée sur chaque cellule (avant son trait de séparation) plutôt que sur la
    /// ligne entière : voir le commentaire au point d'appel, dans le corps de la liste.
    private let rowVerticalPadding: CGFloat = 3

    /// En-tête de colonne : clic pour trier (inverse l'ordre si déjà active), glisser le texte pour réordonner
    /// la colonne - sauf `name`, qui comme dans le Finder reste toujours première et ne peut pas être
    /// déplacée (seule sa largeur bouge) ; elle n'a donc pas de poignée de glissement, pour ne pas suggérer
    /// une action qui ne fait rien. Elle reste une cible de dépose valide pour les autres colonnes.
    /// Le bord droit porte un trait vertical visible ; la poignée de redimensionnement elle-même est posée à
    /// part, par `resizeHandles`, voir son commentaire.
    @ViewBuilder private func listHeaderCell(_ c: ListColumn) -> some View {
        // Toujours concrète (jamais `nil`, même pour `name` non redimensionnée) : voir `recomputeAutoNameWidth`.
        // Un `.frame(width:)` unique et stable, posé une bonne fois pour toutes, évite l'ancien va-et-vient
        // entre `.frame(maxWidth: .infinity)` et `.frame(width:)` dont la moindre restructuration EN PLEIN
        // glissement réinitialisait le geste de redimensionnement (largeur erratique) - plus de mesure de
        // rendu posée en aval, plus de risque de se redessiner différemment pendant qu'on la glisse.
        let w: CGFloat = model.width(for: c) ?? autoNameWidth
        HStack(spacing: 3) {
            Text(L(c.titleKey).uppercased()).font(.system(size: 10.5)).tracking(0.6).lineLimit(1)
            if model.sortColumn == c { Text(model.sortAscending ? "▲" : "▼").font(.system(size: 7)) }
        }
        .foregroundColor(model.sortColumn == c ? Socle.accentText : Socle.subtle)
        .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap)
        .frame(width: w, height: headerCellHeight, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { if model.sortColumn == c { model.sortAscending.toggle() } else { model.sortColumn = c; model.sortAscending = true } }
        .ifTrue(c != .name) { view in view.onDrag { NSItemProvider(object: c.rawValue as NSString) } }
        .onDrop(of: [.text], isTargeted: nil) { providers, location in
            guard let provider = providers.first else { return false }
            // Comme le Finder : on dépose avant ou après la colonne visée selon la moitié de son en-tête
            // où le pointeur lâche - sinon, glisser une colonne vers la droite la pose toujours un cran
            // trop tôt (juste avant la cible, jamais après).
            let dropAfter = location.x > w / 2
            _ = provider.loadObject(ofClass: NSString.self) { reading, _ in
                guard let raw = reading as? String, let dragged = ListColumn(rawValue: raw) else { return }
                DispatchQueue.main.async {
                    if dropAfter { model.moveColumn(dragged, after: c) } else { model.moveColumn(dragged, before: c) }
                }
            }
            return true
        }
        .overlay(alignment: .trailing) { columnDivider }
    }

    /// Trait vertical visible (1pt) sur le bord droit d'une colonne, comme les lignes de séparation du Finder
    /// en vue liste ; purement visuel dans les lignes, posé sous la poignée de redimensionnement dans l'en-tête.
    // Largeur 1.5 plutôt que 1 : sur la colonne `name` (flexible, largeur continue plutôt qu'un nombre entier
    // de points), le trait tombait souvent sur une position non alignée à la grille de pixels et finissait
    // anti-aliasé sur deux pixels à faible opacité chacun - quasi invisible. Un peu plus large tolère ce flou.
    private var columnDivider: some View { Rectangle().fill(Socle.columnDivider).frame(width: 1.5) }

    /// Bord droit (cumulé) de chaque colonne visible, Nom comprise, dans l'ordre où elles sont dessinées -
    /// sert à poser chaque poignée de redimensionnement pile sur le trait qui sépare deux colonnes (voir
    /// `resizeHandles`), plutôt que dans la seule largeur de SA colonne, qui ne va pas jusqu'au trait lui-même.
    private var columnRightEdges: [(ListColumn, CGFloat)] {
        var x: CGFloat = 0
        return ([ListColumn.name] + model.columnOrder.filter { model.visibleColumns.contains($0) }).map { c in
            x += model.width(for: c) ?? autoNameWidth
            return (c, x)
        }
    }

    /// Une poignée par trait de séparation, posées toutes ensemble PAR-DESSUS toute la rangée d'en-tête (plutôt
    /// que chacune dans sa propre colonne, posée pile au bord de SA largeur) : une poignée pile sur la limite
    /// entre deux colonnes déborde forcément un peu sur la colonne suivante pour être vraiment centrée sur le
    /// trait - posée à l'intérieur de la colonne de gauche comme avant, elle restait coincée dans sa propre
    /// largeur et retombait avant le trait, décalée de la moitié de sa propre largeur (le symptôme signalé :
    /// le point de prise est perceptiblement à gauche du trait). Posées ici, au-dessus de tout, le débordement
    /// ne risque pas de se faire intercepter par la colonne suivante (son clic de tri, son dépôt de glisser).
    private var resizeHandles: some View {
        ForEach(columnRightEdges, id: \.0) { c, rightEdge in
            resizeHandle(c, fallback: c == .name ? autoNameWidth : 90)
                .offset(x: rightEdge - 5)
        }
    }

    /// Poignée de 10 pt, centrée sur le trait de séparation visible (voir `resizeHandles` pour son placement) :
    /// son glissement ajuste la largeur. Curseur de redimensionnement au survol : sans lui, rien ne signale que
    /// cette bande fine est prenable, ce qui la rendait quasi impossible à trouver à la souris même geste correct.
    private func resizeHandle(_ c: ListColumn, fallback: CGFloat) -> some View {
        Rectangle().fill(Color.clear).frame(width: 10, height: headerCellHeight).contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { v in
                    let base = dragStartWidths[c] ?? (model.width(for: c) ?? fallback)
                    if dragStartWidths[c] == nil { dragStartWidths[c] = base }
                    model.setWidth(c, base + v.translation.width)
                }
                .onEnded { _ in dragStartWidths[c] = nil })
            // Comme le Finder : double-cliquer la poignée ajuste la colonne au plus large de son contenu
            // (ou de son en-tête), au lieu de la laisser à une largeur arbitraire.
            .onTapGesture(count: 2) { model.setWidth(c, idealWidth(for: c)) }
    }

    /// Largeur qui montre, sans troncature, la plus longue valeur affichée dans `c` (ou son en-tête si plus
    /// large) - mesurée avec la police réellement utilisée, comme la case « ajuster au contenu » du Finder.
    private func idealWidth(for c: ListColumn) -> CGFloat {
        let rowFont = NSFont.systemFont(ofSize: 12)
        let headerFont = NSFont.systemFont(ofSize: 10.5)
        func width(_ s: String, _ f: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
        var maxContent: CGFloat = c == .label ? 9 : 0
        for clip in model.clips {
            let m = model.meta[clip.path]
            let i = model.infoCache[clip.path]
            let text: String
            switch c {
            case .name: text = clip.name
            case .kind: text = L("kind.\(clip.kind == .video ? "video" : clip.kind == .audio ? "audio" : "image")") + " · " + clip.ext.uppercased()
            case .size: text = ByteCountFormatter.string(fromByteCount: clip.size, countStyle: .file)
            case .date: text = Date(timeIntervalSince1970: clip.mtime).formatted(date: .abbreviated, time: .shortened)
            case .rating: text = (m?.rating ?? 0) > 0 ? String(repeating: "★", count: m?.rating ?? 0) : "–"
            case .label: text = ""
            case .tags: text = (m?.tags ?? []).joined(separator: ", ")
            case .resolution: text = (i?.width ?? 0) > 0 ? "\(i!.width)×\(i!.height)" : ""
            case .frameRate: text = (i?.fps ?? 0) > 0 ? fpsText(i!.fps) : ""
            case .codec: text = i?.codec ?? ""
            case .duration: text = (i?.duration ?? 0) > 0 ? PlayerModel.timecode(i!.duration, fps: (i?.fps ?? 0) > 0 ? i!.fps : 25) : ""
            case .iso: text = i?.iso ?? ""
            case .shutter: text = i?.shutter ?? ""
            case .aperture: text = i?.aperture ?? ""
            }
            maxContent = max(maxContent, width(text, rowFont))
        }
        let headerWidth = width(L(c.titleKey).uppercased(), headerFont) + (c != .name ? 10 : 0) // réserve la flèche de tri
        return max(maxContent, headerWidth) + cellLeadingGap + cellTrailingGap + 10
    }

    /// Contenu d'une cellule de ligne ; note/étiquette/mots-clés viennent de `model.meta`, comme dans ClipGrid.
    /// `lineLimit(1)` partout : une colonne redimensionnée trop étroite tronque le texte plutôt que de le
    /// passer sur plusieurs lignes (c'est ce qui faisait passer les 5 étoiles de la note sur deux lignes).
    @ViewBuilder private func listRowCell(_ c: ListColumn, _ clip: Clip) -> some View {
        let m = model.meta[clip.path]
        switch c {
        case .name:
            // Respecte une largeur fixée à la main (poignée de l'en-tête) comme les autres colonnes ; sinon
            // la largeur auto calculée par `recomputeAutoNameWidth` (voir ce commentaire pour le pourquoi :
            // plus de mesure passive du rendu ici, pour ne jamais restructurer la vue en plein glissement).
            Text(clip.name).lineLimit(1).foregroundColor(Socle.textStrong)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap)
                .frame(width: model.width(for: .name) ?? autoNameWidth, alignment: .leading)
                // Nom complet au survol, comme le Finder : utile surtout une fois la colonne tronquée, mais
                // ne coûte rien à offrir aussi quand elle ne l'est pas.
                .help(clip.name)
        case .kind:
            Text(L("kind.\(clip.kind == .video ? "video" : clip.kind == .audio ? "audio" : "image")") + " · " + clip.ext.uppercased())
                .lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .size:
            Text(ByteCountFormatter.string(fromByteCount: clip.size, countStyle: .file))
                .lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .date:
            Text(Date(timeIntervalSince1970: clip.mtime).formatted(date: .abbreviated, time: .shortened))
                .lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .rating:
            Text((m?.rating ?? 0) > 0 ? String(repeating: "★", count: m?.rating ?? 0) : "–")
                .lineLimit(1).foregroundColor(Socle.action)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .label:
            HStack(spacing: 0) { if let m, m.color > 0 { Circle().fill(labelColors[m.color]).frame(width: 9, height: 9) } }
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .tags:
            Text((m?.tags ?? []).joined(separator: ", ")).lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        // Les quatre suivantes viennent de `model.infoCache` (voir AppModel.probeMissing/refresh), pas de
        // `Clip` lui-même : vide tant que l'en-tête de ce clip n'a pas encore été lu, plutôt qu'un espace
        // réservé qui laisserait croire à une valeur réelle (ex. 0×0, 0 i/s).
        case .resolution:
            let i = model.infoCache[clip.path]
            Text((i?.width ?? 0) > 0 ? "\(i!.width)×\(i!.height)" : "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .frameRate:
            let i = model.infoCache[clip.path]
            Text((i?.fps ?? 0) > 0 ? fpsText(i!.fps) : "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .codec:
            Text(model.infoCache[clip.path]?.codec ?? "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .duration:
            let i = model.infoCache[clip.path]
            Text((i?.duration ?? 0) > 0 ? PlayerModel.timecode(i!.duration, fps: (i?.fps ?? 0) > 0 ? i!.fps : 25) : "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .iso:
            Text(model.infoCache[clip.path]?.iso ?? "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .shutter:
            Text(model.infoCache[clip.path]?.shutter ?? "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        case .aperture:
            Text(model.infoCache[clip.path]?.aperture ?? "").lineLimit(1).foregroundColor(Socle.muted)
                .padding(.leading, cellLeadingGap).padding(.trailing, cellTrailingGap).frame(width: model.width(for: c), alignment: .leading)
        }
    }
}


struct RenameSheet: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("rename.title")).font(.system(size: 13, weight: .semibold)).foregroundColor(Socle.textStrong)
            TextField("", text: $model.renameTemplate).textFieldStyle(.plain).padding(6).background(Socle.sunken, in: RoundedRectangle(cornerRadius: 4)).font(.system(size: 12))
                .onChange(of: model.renameTemplate) { _, _ in model.updateRenamePreview() }
            Text(L("rename.hint")).font(.system(size: 11)).foregroundColor(Socle.subtle)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.renamePreview.enumerated()), id: \.offset) { _, p in
                        HStack(spacing: 8) { Text(p.old).foregroundColor(Socle.muted); Text("→").foregroundColor(Socle.subtle); Text(p.new).foregroundColor(Socle.text) }.font(.system(size: 11)).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 200).padding(8).background(Socle.sunken, in: RoundedRectangle(cornerRadius: 4))
            HStack { Spacer(); button(L("rename.cancel")) { model.showRename = false }; button(L("rename.apply"), main: true) { model.applyRename() } }
        }.padding(20).frame(width: 560).background(Socle.surface).preferredColorScheme(.dark)
        .onAppear { model.updateRenamePreview() }
    }
}

/// Règle Socle « Haut de la fenêtre » : boutons de fenêtre centrés sur l'axe de la rangée du haut (52 px), à 20 px du bord.
@MainActor enum TrafficLights {
    static let rowHeight: CGFloat = 52
    static func install(_ w: NSWindow) {
        place(w)
        for n in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification, NSWindow.didEndLiveResizeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { _ in MainActor.assumeIsolated { place(w) } }
        }
    }
    static func place(_ w: NSWindow) {
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let btns = kinds.compactMap { w.standardWindowButton($0) }
        guard btns.count == 3, let bar = btns[0].superview else { return }
        let step = btns[1].frame.minX - btns[0].frame.minX
        let h = btns[0].frame.height
        let y = bar.isFlipped ? rowHeight / 2 - h / 2 : bar.frame.height - rowHeight / 2 - h / 2
        for (i, b) in btns.enumerated() { b.setFrameOrigin(NSPoint(x: 20 + CGFloat(i) * max(step, 20), y: y)) }
    }
    /// Double-clic sur la rangée du haut : même geste que sur une vraie barre de titre, qui lit la préférence
    /// système (Réglages Système > Bureau et Dock > « Double-cliquer sur la barre de titre d'une fenêtre pour »).
    static func zoomOrMinimize() {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize" {
        case "Minimize": w.performMiniaturize(nil)
        case "None": break
        default: w.zoom(nil)
        }
    }
}
