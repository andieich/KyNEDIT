import SwiftUI
import AppKit

@main
struct KyNEDITApp: App {
    init() { HeadlessConvert.startIfRequested(); Snapshot.startIfRequested() }
    var body: some Scene {
        WindowGroup {
            ContentView()
                // minWidth : 140 (largeur plancher du panneau de dossiers, voir ContentView) + 6 (poignée) + 1200
                // (marge de sécurité contre le rognage AppKit, même commentaire) — sous ce total, même la poignée
                // tirée à son minimum ne suffit plus à garder assez de place à droite, et le panneau du lecteur
                // (même rangée que l'inspecteur) peut se faire rogner son bouton de fermeture.
                .frame(minWidth: 1346, maxWidth: .infinity, minHeight: 640, maxHeight: .infinity)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1466, height: 1030)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("about.menu")) { AboutWindow.show() }
                Button(L("legal.menu")) { LegalWindow.show() }
            }
        }
    }
}
