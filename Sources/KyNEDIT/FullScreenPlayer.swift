import SwiftUI
import AppKit

/// Fenêtre plein écran ouverte par un double-clic sur un clip : une seule instance, réutilisée.
/// Les touches (I/O, JKL, flèches, échap) passent par le moniteur global de AppModel, pas par cette vue.
@MainActor
enum FullScreenPlayer {
    private static var window: NSWindow?
    private static var delegate: WindowCloseDelegate?

    static func present(model: AppModel) {
        if window == nil {
            let w = NSWindow(contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 720),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.backgroundColor = .black
            w.contentView = NSHostingView(rootView: FullScreenPlayerView(model: model))
            let d = WindowCloseDelegate(onClose: { model.fullScreen = false }, onExitedFullScreen: { w.close() })
            w.delegate = d; delegate = d
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        if window?.styleMask.contains(.fullScreen) == false { window?.toggleFullScreen(nil) }
    }

    /// Ferme la fenêtre : si elle est en plein écran natif, on attend la fin réelle de l'animation de sortie
    /// (windowDidExitFullScreen) avant de close() — un délai fixe arrive parfois avant la fin de l'animation système,
    /// ce qui laisse la fenêtre ouverte, redevenue flottante, au lieu de se fermer.
    static func dismiss(model: AppModel) {
        guard let w = window else { return }
        if w.styleMask.contains(.fullScreen) {
            w.toggleFullScreen(nil)
        } else {
            w.close()
        }
    }
}

private final class WindowCloseDelegate: NSObject, NSWindowDelegate {
    let onClose: @MainActor () -> Void
    let onExitedFullScreen: @MainActor () -> Void
    init(onClose: @escaping @MainActor () -> Void, onExitedFullScreen: @escaping @MainActor () -> Void) {
        self.onClose = onClose; self.onExitedFullScreen = onExitedFullScreen
    }
    func windowWillClose(_ notification: Notification) { MainActor.assumeIsolated { onClose() } }
    func windowDidExitFullScreen(_ notification: Notification) { MainActor.assumeIsolated { onExitedFullScreen() } }
}

struct FullScreenPlayerView: View {
    let model: AppModel
    private var p: PlayerModel { model.player }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if p.usesBRAW { if let img = p.brawImage { Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit) } }
            else if p.playable { VideoSurface(player: p.player) }
            else { Text(L(p.clip?.isRaw == true ? "player.raw" : "player.unsupported")).font(.system(size: 13)).foregroundColor(Socle.subtle) }
            VStack {
                Spacer()
                HStack(spacing: 14) {
                    Text(p.clip?.name ?? "").font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    Spacer()
                    Text("\(L("player.in")) \(p.markIn.map { PlayerModel.timecode($0, fps: p.fps) } ?? "—")   \(L("player.out")) \(p.markOut.map { PlayerModel.timecode($0, fps: p.fps) } ?? "—")")
                        .font(.system(size: 11).monospacedDigit()).foregroundColor(.white.opacity(0.7))
                    Text(p.timecode).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundColor(.white)
                }.padding(.horizontal, 18).padding(.vertical, 12).background(.black.opacity(0.5))
            }
            VStack {
                HStack { Spacer()
                    Text("✕").font(.system(size: 16)).foregroundColor(.white.opacity(0.8))
                        .padding(10).contentShape(Rectangle()).onTapGesture { model.closeFullScreen() }
                }
                Spacer()
            }
        }
    }
}
