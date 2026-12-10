import SwiftUI
import AVFoundation
import AppKit

struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> PlayerLayerView { let v = PlayerLayerView(); v.playerLayer.player = player; return v }
    func updateNSView(_ v: PlayerLayerView, context: Context) { v.playerLayer.player = player }
}

final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true; layer = CALayer(); layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect; layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    // `layout()` seul ne suffit pas : AppKit ne le rappelle pas de façon fiable à chaque redimensionnement
    // de cette vue imbriquée dans SwiftUI (vu : la sous-couche vidéo reste bloquée à sa toute première
    // taille, carrée, tant qu'aucun nouveau passage de mise en page n'est déclenché — d'où l'image qui
    // « ne remplit pas » le cadre). `setFrameSize` est en revanche toujours appelé par AppKit quand la
    // taille réelle de la vue change : on y resynchronise aussi la sous-couche, sans action implicite.
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); CATransaction.begin(); CATransaction.setDisableActions(true); playerLayer.frame = bounds; CATransaction.commit() }
    override func layout() { super.layout(); playerLayer.frame = bounds }
}

struct PlayerPanel: View {
    let model: AppModel
    private var p: PlayerModel { model.player }
    /// Propre à ce panneau, pas au `PlayerModel` partagé avec le plein écran - voir `ClipSurface.fitPercent`.
    @State private var fitPercent: Int?

    var body: some View {
        // HSplitView plutôt qu'un HStack nu : la zone d'image avait jusqu'ici une largeur fixe (400 pt), tout
        // le reste de la largeur du panneau allant de force à la colonne d'infos - sa propre poignée fait de
        // l'agrandissement de l'image un choix de l'utilisateur, plutôt qu'une largeur subie. La zone d'image
        // n'a pas de plafond (elle absorbe tout agrandissement du panneau, voir ContentView pour la même idée
        // appliquée à la grille/liste) ; la colonne d'infos, elle, tient sa taille via layoutPriority.
        HSplitView {
            // minWidth bas (pas de plancher confortable choisi au hasard) : un clip d'un format inhabituel
            // (vertical, carré) doit pouvoir se rétrécir jusqu'à son aspect réel, sans bandes noires qu'un
            // plancher plus haut aurait rendues impossibles à faire disparaître en glissant.
            ZStack { Color.black; ClipSurface(model: model, fitPercent: $fitPercent) }
                .frame(minWidth: 60, idealWidth: 400, maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(p.clip?.name ?? "").font(.system(size: 13, weight: .semibold)).foregroundColor(Socle.textStrong).lineLimit(1)
                    Spacer()
                    // Affichage et LUT à gauche d'Ajuster : les deux pilotent ce qui se voit dans l'image, Ajuster
                    // vient donc après eux plutôt qu'entre le nom du clip et eux - et ça libère la rangée de
                    // boutons plus bas pour les actions (marqueur, sous-clip, envoyer vers).
                    ViewMenu(model: model)
                    if p.lutName != nil {
                        Text(p.lutName!.count > 14 ? String(p.lutName!.prefix(14)) + "…" : p.lutName!)
                            .font(.system(size: 11)).foregroundColor(Socle.subtle).lineLimit(1)
                        Text(p.lutEnabled ? "●" : "○").font(.system(size: 13)).frame(width: 28, height: 28)
                            .foregroundColor(p.lutEnabled ? Socle.accentText : Socle.subtle)
                            .contentShape(Rectangle()).onTapGesture { p.toggleLUT() }
                            .help(p.lutEnabled ? L("player.lut.on") : L("player.lut.off"))
                    }
                    // Fermeture réservée au bouton de la barre d'outils (voir ContentView.panelToggle) : plus
                    // de croix ici, pour une seule façon de montrer/cacher le panneau plutôt que deux.
                    ZoomControl(model: model, fitPercent: $fitPercent)
                }
                HStack(spacing: 14) {
                    Text(p.timecode).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundColor(Socle.textStrong).fixedSize()
                    Text(p.rate == 0 ? "■" : String(format: "%@%.0f×", p.rate < 0 ? "◀ " : "▶ ", abs(p.rate))).foregroundColor(Socle.muted)
                    Spacer()
                    Text("\(L("player.in")) \(p.markIn.map { PlayerModel.timecode($0, fps: p.fps) } ?? "—")   \(L("player.out")) \(p.markOut.map { PlayerModel.timecode($0, fps: p.fps) } ?? "—")")
                        .font(.system(size: 11).monospacedDigit()).foregroundColor(Socle.subtle)
                }
                Timeline(model: p)
                // Défilement horizontal gardé par prudence (voir git log : c'est ce qui a résolu le rognage
                // historique) même si la rangée ne tient plus qu'à deux symboles et un seul bouton "envoyer
                // vers" maintenant - plus rien ici n'a de raison de réclamer plus large que le panneau, mais
                // rien n'empêcherait un nom de montage futur d'y repousser à nouveau.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        iconButton("bookmark", help: L("player.marker")) { p.addMarker() }
                        iconButton("scissors", main: true, help: L("player.subclip")) { p.addSubclip() }
                        Spacer(minLength: 4)
                        NLEMenu(model: model)
                    }
                }
                if let m = model.exchangeMessage {
                    HStack(spacing: 10) {
                        Text(m.text).font(.system(size: 11)).foregroundColor(Socle.muted).lineLimit(1).truncationMode(.middle)
                        if m.url.pathExtension == "fcpxml" || m.url.pathExtension == "xml" { button(L("exchange.open", m.nle.title.uppercased())) { model.openExchange() } }
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    list(L("player.markers"), p.markers.map { m in (m.id, "\(PlayerModel.timecode(m.time, fps: p.fps))  \(m.label)", { p.seek(m.time) }, { p.removeMarker(m) }) })
                    list(L("player.subclips"), p.subclips.map { c in (c.id, "\(PlayerModel.shortTimecode(c.tin, fps: p.fps)) → \(PlayerModel.shortTimecode(c.tout, fps: p.fps))  \(c.name)", { p.seek(c.tin) }, { p.removeSubclip(c) }) })
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
                // maxWidth retiré : un plafond ici bornait, de fait, le plancher que l'aperçu pouvait
                // atteindre en sens inverse (cette poignée ne fait que transférer l'espace entre les deux
                // côtés - rétrécir l'aperçu agrandit forcément cette colonne) et empêchait de rétrécir
                // l'aperçu assez pour faire disparaître les bandes noires d'un clip non 16:9.
                .frame(minWidth: 280, idealWidth: 420)
                .layoutPriority(1)
        }
        // minHeight/maxHeight : panneau indépendant maintenant (voir ContentView), avec sa propre poignée
        // VSplitView au-dessus de lui - une plage plutôt qu'une hauteur fixe pour que ce glisser fasse
        // réellement quelque chose.
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity).background(Socle.surface)
    }

    @ViewBuilder private func list(_ title: String, _ rows: [(Int64, String, () -> Void, () -> Void)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.system(size: 10.5)).tracking(0.8).foregroundColor(Socle.subtle)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rows, id: \.0) { r in
                        HStack { Text(r.1).font(.system(size: 11).monospacedDigit()).foregroundColor(Socle.text).lineLimit(1)
                            Spacer(minLength: 4); Text("✕").font(.system(size: 10)).foregroundColor(Socle.subtle).onTapGesture { r.3() } }
                            .contentShape(Rectangle()).onTapGesture { r.2() }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Contenu récursif du menu LUT : un item par .cube, un sous-menu par dossier de catégorie DaVinci.
struct LUTMenuContent: View {
    let nodes: [LUTNode]
    let onPick: (URL) -> Void
    var body: some View {
        ForEach(nodes) { n in
            if n.isFolder { Menu(n.name) { LUTMenuContent(nodes: n.children, onPick: onPick) } }
            else { Button(n.name) { onPick(n.url!) } }
        }
    }
}

struct Timeline: View {
    let model: PlayerModel
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, d = max(model.duration, 0.001)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Socle.sunken)
                ForEach(model.subclips) { s in
                    Rectangle().fill(Color(hex: 0x0EA5E9).opacity(0.35)).frame(width: max(2, w * (s.tout - s.tin) / d)).offset(x: w * s.tin / d)
                }
                if let a = model.markIn { Rectangle().fill(Color(hex: 0x38BDF8)).frame(width: 2).offset(x: w * a / d) }
                if let b = model.markOut { Rectangle().fill(Color(hex: 0x38BDF8)).frame(width: 2).offset(x: w * b / d) }
                ForEach(model.markers) { m in Rectangle().fill(Socle.action).frame(width: 2).offset(x: w * m.time / d) }
                Rectangle().fill(.white).frame(width: 2).offset(x: w * min(model.time, d) / d)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in model.scrub(Double(g.location.x / max(w, 1)) * d) }.onEnded { _ in model.endScrub() })
        }.frame(height: 36)
    }
}
