import SwiftUI

/// Zone d'image du lecteur, partagée entre le panneau de l'explorateur et le plein écran : applique le zoom choisi
/// (ajuster, ou un pourcentage de la taille native avec défilement pour se déplacer dedans) et respecte « aperçu
/// désactivé » en montrant un repère neutre à la place de l'image.
struct ClipSurface: View {
    let model: AppModel
    private var p: PlayerModel { model.player }

    private var nativeSize: CGSize? {
        guard let i = model.selectedInfo, i.width > 0, i.height > 0 else { return nil }
        return CGSize(width: CGFloat(i.width), height: CGFloat(i.height))
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if !p.previewEnabled {
                    VStack(spacing: 8) {
                        Image(systemName: "eye.slash").font(.system(size: 22)).foregroundColor(Socle.subtle)
                        Text(L("player.preview.placeholder")).font(.system(size: 12)).foregroundColor(Socle.subtle)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if case .percent(let pct) = p.zoom, let native = nativeSize {
                    let size = CGSize(width: native.width * CGFloat(pct) / 100, height: native.height * CGFloat(pct) / 100)
                    ScrollView([.horizontal, .vertical]) {
                        content.frame(width: size.width, height: size.height)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                } else {
                    content.aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if p.usesBRAW {
            if let img = p.brawImage { Image(decorative: img, scale: 1).resizable() } else { Color.black }
        } else if p.playable {
            VideoSurface(player: p.player)
        } else {
            Text(L(p.clip?.isRaw == true ? "player.raw" : "player.unsupported")).font(.system(size: 12)).foregroundColor(Socle.subtle)
                .multilineTextAlignment(.center).padding(16)
        }
    }
}

/// Barre « Ajuster / pourcentages » façon Kyno, plus le bouton qui éteint/rallume l'aperçu.
struct ZoomControl: View {
    let model: AppModel
    private var p: PlayerModel { model.player }
    private static let presets = [25, 50, 75, 100, 200, 400, 800]

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button(L("zoom.fit")) { p.zoom = .fit }
                Divider()
                ForEach(Self.presets, id: \.self) { pct in Button("\(pct)%") { p.zoom = .percent(pct) } }
            } label: {
                HStack(spacing: 4) {
                    Text(p.zoom.label).font(.system(size: 11)).monospacedDigit()
                    Text("⌄").font(.system(size: 8)).foregroundColor(Socle.subtle)
                }
                .padding(.horizontal, 8).frame(height: 22)
                .background(Socle.control, in: RoundedRectangle(cornerRadius: 4))
                .foregroundColor(Socle.text)
            }.menuStyle(.borderlessButton)
            Image(systemName: p.previewEnabled ? "eye" : "eye.slash").font(.system(size: 11))
                .frame(width: 22, height: 22)
                .foregroundColor(p.previewEnabled ? Socle.text : Socle.subtle)
                .background(Socle.control, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle()).onTapGesture { p.previewEnabled.toggle() }
                .help(p.previewEnabled ? L("player.preview.on") : L("player.preview.off"))
        }
    }
}
