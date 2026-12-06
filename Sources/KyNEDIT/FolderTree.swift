import SwiftUI
import Foundation

/// Un nœud du volet latéral : volume ou sous-dossier, dont les enfants ne sont lus que lors du premier déploiement.
@MainActor @Observable
final class FolderTreeNode {
    let url: URL
    let displayName: String   // nom du volume pour une racine (peut différer de son dernier composant de chemin), sinon nom du dossier
    var children: [FolderTreeNode]?   // nil = pas encore lu
    init(url: URL, displayName: String? = nil) {
        self.url = url
        self.displayName = displayName ?? (url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent)
    }

    func loadChildrenIfNeeded() {
        guard children == nil else { return }
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        children = items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .filter { !MediaScanner.packages.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { FolderTreeNode(url: $0) }
    }
}

/// Une ligne de l'arbre : triangle de déploiement (lit les enfants à la demande), nom cliquable pour ouvrir ce dossier comme racine.
struct FolderRow: View {
    let node: FolderTreeNode
    let model: AppModel
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if let children = node.children {
                ForEach(children, id: \.url) { child in FolderRow(node: child, model: model) }
            }
        } label: {
            Text(node.displayName)
                .font(.system(size: 12)).lineLimit(1)
                .foregroundColor(model.root == node.url ? Socle.textStrong : Socle.text)
                .contentShape(Rectangle())
                .onTapGesture { model.open(node.url) }
        }
        .onChange(of: expanded) { _, isOn in if isOn { node.loadChildrenIfNeeded() } }
    }
}
