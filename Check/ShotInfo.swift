import Foundation

// Dati di scatto letti dai metadati del file: sono i valori usati davvero
enum ShotInfo {
    static func text(_ metadata: [String: Any]) -> String {
        let exif = metadata["{Exif}"] as? [String: Any] ?? [:]
        var parts: [String] = []
        if let iso = (exif["ISOSpeedRatings"] as? [NSNumber])?.first { parts.append("ISO \(iso.intValue)") }
        if let time = (exif["ExposureTime"] as? NSNumber)?.doubleValue, time > 0 {
            parts.append(Exposure.shutterLabel(time) + (time < 0.5 ? " s" : ""))
        }
        if let f = (exif["FNumber"] as? NSNumber)?.doubleValue { parts.append(String(format: "ƒ/%.1f", f)) }
        if let mm = (exif["FocalLenIn35mmFilm"] as? NSNumber)?.intValue { parts.append("\(mm) mm") }
        return parts.joined(separator: " · ")
    }
}
