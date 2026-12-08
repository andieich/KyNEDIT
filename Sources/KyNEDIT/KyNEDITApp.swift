import SwiftUI
import AppKit

@main
struct KyNEDITApp: App {
    // Au niveau de l'App (et non plus de ContentView) pour que les commandes du menu ci-dessous — qui s'exécutent
    // hors de la hiérarchie de ContentView — puissent y accéder directement, sans passer par une FocusedValue.
    @State private var model = AppModel()
    init() { HeadlessConvert.startIfRequested(); Snapshot.startIfRequested() }
    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                // minWidth : 1346, un plancher confortable pour la barre d'onglets + panneau de dossiers + grille/
                // liste + inspecteur ensemble, pas une valeur calculée. Avant le passage à un vrai NSSplitView
                // (HSplitView, voir ContentView) ce nombre devait aussi couvrir une marge de sécurité contre un
                // rognage AppKit du bord droit ; ce n'est plus le cas, mais on garde ce plancher tel quel - rien
                // ne demande de le réduire, et le réduire reste un changement à part, pas testé ici.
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
            // Finder range « Mettre à la corbeille » dans le menu Fichier ; on fait pareil plutôt que dans Édition.
            CommandGroup(after: .newItem) {
                Button(L("menu.delete")) { model.requestDelete() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!model.canDelete)
            }
            CommandGroup(after: .toolbar) {
                Button(L("menu.openFullScreen")) { model.openSelectedFullScreen() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(model.selected == nil || model.fullScreen)
            }
        }
    }
}
