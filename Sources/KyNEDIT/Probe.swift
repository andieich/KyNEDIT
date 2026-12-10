import Foundation
import AVFoundation
import ImageIO

struct MediaInfo: Sendable, Equatable {
    var duration: Double = 0
    var width = 0, height = 0
    var fps: Double = 0
    var codec = ""
    /// Réglages caméra au moment de la prise, déjà mis en forme pour l'affichage (ex. "8000", "1/250",
    /// "f2.8") : nil si le format ne les expose pas, selon le cas (voir `Prober.probe`) - EXIF pour une
    /// image, en-tête de clip pour le RAW (Blackmagic RAW seulement pour l'instant : le SDK RED R3D n'est
    /// pas installé sur cette machine pour vérifier ses propres clés), ou une recherche au mieux dans les
    /// métadonnées QuickTime/MP4 pour une vidéo ordinaire - là, absents la plupart du temps, la caméra
    /// n'écrivant généralement pas ces réglages hors d'un format RAW ou d'une image fixe.
    var iso: String?
    var shutter: String?
    var aperture: String?
}

enum Prober {
    /// Nom lisible d'un codec vidéo (code FourCC).
    static func codecName(_ fourCC: FourCharCode) -> String {
        let raw = String(format: "%c%c%c%c", (fourCC >> 24) & 255, (fourCC >> 16) & 255, (fourCC >> 8) & 255, fourCC & 255)
        switch raw {
        case "apco": return "ProRes Proxy"
        case "apcs": return "ProRes LT"
        case "apcn": return "ProRes 422"
        case "apch": return "ProRes 422 HQ"
        case "ap4h": return "ProRes 4444"
        case "ap4x": return "ProRes 4444 XQ"
        case "aprn", "aprh": return "ProRes RAW"
        case "avc1", "avc3": return "H.264"
        case "hvc1", "hev1": return "HEVC"
        case "mp4v": return "MPEG-4"
        case "jpeg", "mjpa": return "Motion JPEG"
        case "AVdn", "AVdh": return "DNxHD/HR"
        default: return raw.trimmingCharacters(in: .whitespaces)
        }
    }

    /// Vitesse d'obturation lisible (ex. "1/250") depuis sa durée en secondes (EXIF ExposureTime) : en
    /// fraction en dessous d'1 s, comme l'affichent les boîtiers photo, sinon en secondes.
    static func shutterText(_ seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        return seconds < 1 ? "1/\(Int((1 / seconds).rounded()))" : String(format: "%.1fs", seconds)
    }
    /// Ouverture lisible (ex. "f2.8") depuis le nombre-f (EXIF FNumber).
    static func apertureText(_ fNumber: Double) -> String? {
        guard fNumber > 0 else { return nil }
        return "f" + (fNumber == fNumber.rounded() ? String(format: "%.0f", fNumber) : String(format: "%.1f", fNumber))
    }

    /// Lit les en-têtes du fichier (sans décoder d'images). nil si le format n'est pas lisible par AVFoundation / ImageIO.
    static func probe(_ clip: Clip) async -> MediaInfo? {
        let url = URL(fileURLWithPath: clip.path)
        switch clip.kind {
        case .image:
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
            var i = MediaInfo()
            i.width = (p[kCGImagePropertyPixelWidth] as? Int) ?? 0
            i.height = (p[kCGImagePropertyPixelHeight] as? Int) ?? 0
            // EXIF : seul format où ISO/vitesse/ouverture sont quasi systématiquement présents (contrairement
            // à la vidéo ordinaire, voir plus bas) - lus ici plutôt que sondés séparément, cette propriété
            // ayant déjà tout le dictionnaire EXIF sous la main.
            if let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { i.iso = String(iso) }
                if let t = exif[kCGImagePropertyExifExposureTime] as? Double { i.shutter = shutterText(t) }
                if let f = exif[kCGImagePropertyExifFNumber] as? Double { i.aperture = apertureText(f) }
            }
            return i
        case .audio, .video:
            if clip.isRaw { return Raw.open(clip.path)?.mediaInfo }
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration), duration.isNumeric else { return await FFmpegTool.probe(clip.path) }
            var info = MediaInfo(duration: duration.seconds)
            if clip.kind == .video, let track = try? await asset.loadTracks(withMediaType: .video).first,
               let (size, fps, transform, descs) = try? await track.load(.naturalSize, .nominalFrameRate, .preferredTransform, .formatDescriptions) {
                let s = size.applying(transform)
                info.width = Int(abs(s.width).rounded()); info.height = Int(abs(s.height).rounded())
                info.fps = Double(fps)
                if let d = descs.first { info.codec = codecName(CMFormatDescriptionGetMediaSubType(d)) }
            }
            // Au mieux : la vidéo ordinaire (H.264/HEVC/ProRes grand public) n'embarque presque jamais ces
            // réglages (ce sont des notions d'EXIF photo, pas du conteneur vidéo) - mais certaines caméras
            // (notamment les boîtiers hybrides filmant en vidéo) les écrivent quand même, dans l'espace de
            // métadonnées QuickTime sous une clé à elles, jamais normalisée d'un fabricant à l'autre. On
            // cherche donc par le sens du nom de clé plutôt qu'une liste figée, sans garantie de résultat.
            if let items = try? await asset.load(.metadata) {
                for item in items {
                    guard let key = (item.key as? String) ?? (item.identifier?.rawValue), let value = try? await item.load(.stringValue) else { continue }
                    let k = key.lowercased()
                    if info.iso == nil, k.contains("iso") { info.iso = value }
                    else if info.shutter == nil, k.contains("shutter") || k.contains("exposuretime") { info.shutter = value }
                    else if info.aperture == nil, k.contains("aperture") || k.contains("fnumber") || k.contains("f-number") { info.aperture = value }
                }
            }
            return info
        }
    }
}
