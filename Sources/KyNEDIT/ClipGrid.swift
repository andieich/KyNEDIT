import SwiftUI
import AppKit

/// Cadence avec l'unité de la langue (« i/s », « fps », « f/s »).
func fpsText(_ f: Double) -> String {
    var t = String(format: "%.3f", f)
    while t.hasSuffix("0") { t.removeLast() }
    if t.hasSuffix(".") { t.removeLast() }
    return t + " " + L("unit.fps")
}

func formatDuration(_ s: Double) -> String {
    let t = Int(s.rounded()); let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}

func formatInfo(_ i: MediaInfo) -> String {
    var parts: [String] = []
    if i.width > 0 { parts.append("\(i.width)×\(i.height)") }
    if i.fps > 0 { parts.append(fpsText(i.fps)) }
    return parts.joined(separator: " · ")
}

/// Paramètres de la grille adaptative, partagés avec AppModel.gridColumns (même formule que l'algorithme
/// `.adaptive` de LazyVGrid) pour que haut/bas en vue grille saute exactement d'une rangée réelle.
enum ClipGridLayout {
    static let minWidth: CGFloat = 170
    static let maxWidth: CGFloat = 260
    static let spacing: CGFloat = 12
    static let padding: CGFloat = 16
    static func columns(for width: CGFloat) -> Int {
        let available = width - 2 * padding
        guard available > 0 else { return 1 }
        return max(1, Int((available + spacing) / (minWidth + spacing)))
    }
}

private struct GridContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct ClipGrid: View {
    let model: AppModel
    @State private var contentHeight: CGFloat = 0
    var body: some View {
        GeometryReader { outer in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    // Clic dans un espace vide de la grille (comme le Finder) : vide la sélection. Toujours au moins
                    // aussi haute que la zone visible (`outer.size.height`) ET que le contenu réel de la grille
                    // (`contentHeight`, mesuré ci-dessous) : sinon, une fois la grille plus haute que la zone visible
                    // (assez de clips pour défiler), cette zone ne couvrait que le haut du contenu et l'espace vide
                    // sous la dernière rangée partielle, une fois défilé jusque-là, ne réagissait plus au clic.
                    Color.clear.frame(maxWidth: .infinity, minHeight: max(outer.size.height, contentHeight))
                        .contentShape(Rectangle()).onTapGesture { model.deselectAll() }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: ClipGridLayout.minWidth, maximum: ClipGridLayout.maxWidth), spacing: ClipGridLayout.spacing)], spacing: ClipGridLayout.spacing) {
                        ForEach(model.clips) { c in ClipCard(clip: c, service: model.thumbs, selected: model.selection.contains(c.path), meta: model.meta[c.path])
                            .onTapGesture(count: 1) { model.click(c) }
                            .clipMenu(c, model) }
                    }.padding(ClipGridLayout.padding)
                        .background(GeometryReader { g in Color.clear.preference(key: GridContentHeightKey.self, value: g.size.height) })
                }
            }.onPreferenceChange(GridContentHeightKey.self) { contentHeight = $0 }
        }
    }
}

struct ClipCard: View {
    let clip: Clip
    let service: ThumbService
    var selected = false
    var meta: ClipMeta?
    @State private var loaded: Loaded?
    @State private var scrub = HoverScrub()
    @State private var hoverWidth: CGFloat = 200
    private var line1: String { loaded?.info.map { formatInfo($0) } ?? "" }
    private var line2: String { loaded?.info?.codec ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(Color(hex: 0x2A2A2A)).aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        if let cg = scrub.image {
                            thumbnailImage(Image(decorative: cg, scale: 1), aspect: CGFloat(cg.width) / CGFloat(max(cg.height, 1)))
                        } else if let d = loaded?.jpeg, let img = NSImage(data: d) {
                            thumbnailImage(Image(nsImage: img), aspect: img.size.height > 0 ? img.size.width / img.size.height : 16.0 / 9.0)
                        } else if loaded != nil {
                            Text(clip.ext.uppercased()).font(.system(size: 13, weight: .semibold)).foregroundColor(Socle.subtle)
                        }
                    }.clipped()
                    // Ligne rouge de survol façon DaVinci : indique où dans le clip la vignette affichée a été prise.
                    .overlay {
                        if scrub.image != nil {
                            GeometryReader { g in
                                Rectangle().fill(Color.red).frame(width: 2).position(x: g.size.width * scrub.fraction, y: g.size.height / 2)
                            }
                        }
                    }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p): if let d = loaded?.info?.duration { scrub.move(clip: clip, duration: d, fraction: p.x / hoverWidth) }
                        case .ended: scrub.end()
                        }
                    }
                    .background(GeometryReader { g in Color.clear.onAppear { hoverWidth = g.size.width }.onChange(of: g.size.width) { _, w in hoverWidth = w } })
                if clip.isRaw {
                    Text(L("raw.badge")).font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(Color(hex: 0x0369A1), in: RoundedRectangle(cornerRadius: 3))
                        .padding(5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                if let m = meta, m.rating > 0 || m.color > 0 {
                    HStack(spacing: 4) {
                        if m.color > 0 { Circle().fill(labelColors[m.color]).frame(width: 8, height: 8) }
                        if m.rating > 0 { Text(String(repeating: "★", count: m.rating)).font(.system(size: 10)).foregroundColor(Socle.action) }
                    }
                    .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                    .padding(5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if let i = loaded?.info, i.duration > 0 {
                    Text(formatDuration(i.duration)).font(.system(size: 10).monospacedDigit()).foregroundColor(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                        .padding(5)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.name).font(.system(size: 12)).foregroundColor(Socle.textStrong).lineLimit(1)
                Text(line1.nonEmpty ?? " ").font(.system(size: 11)).foregroundColor(Socle.subtle).lineLimit(1)
                Text(line2.nonEmpty ?? " ").font(.system(size: 11)).foregroundColor(Socle.subtle).lineLimit(1)
            }.padding(.horizontal, 8).padding(.vertical, 6)
        }
        .background(Socle.surface, in: RoundedRectangle(cornerRadius: 6))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color(hex: 0x0EA5E9) : .clear, lineWidth: 2))
        .task(id: clip.path) { loaded = await service.load(clip) }
    }

    /// La vignette remplit la case 16:9 (`.fill`, comme avant) sauf pour un clip vertical (`aspect < 1`) :
    /// la remplir aurait alors recadré l'image à une mince bande centrale, perdant tout son cadrage vertical
    /// (symptôme signalé : un clip vertical "apparaît comme un clip large" dans la grille). En `.fit` à la
    /// place, pour ces seuls clips-là : l'image entière reste visible, en colonnes de part et d'autre dans
    /// la case - comme la visionneuse (mini et plein écran, voir ClipSurface) affiche déjà ce même clip.
    @ViewBuilder private func thumbnailImage(_ image: Image, aspect: CGFloat) -> some View {
        image.resizable().aspectRatio(contentMode: aspect < 1 ? .fit : .fill)
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }
