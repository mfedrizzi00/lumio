import Foundation

// Toglie la posizione dai dati EXIF di un file (JPEG, HEIF, DNG) lavorando sui byte:
// la foto e gli altri dati restano identici, il file ha la stessa lunghezza
enum ExifLocation {
    static func removed(from data: Data) -> Data {
        var bytes = [UInt8](data)
        guard bytes.count > 16 else { return data }
        var found = false
        for i in 0..<(bytes.count - 8) {
            // l'inizio di un blocco TIFF, che contiene l'EXIF: II*0 oppure MM0*
            let little = bytes[i] == 0x49 && bytes[i + 1] == 0x49 && bytes[i + 2] == 0x2A && bytes[i + 3] == 0
            let big = bytes[i] == 0x4D && bytes[i + 1] == 0x4D && bytes[i + 2] == 0 && bytes[i + 3] == 0x2A
            if little || big, clean(&bytes, at: i, little: little) { found = true }
        }
        return found ? Data(bytes) : data
    }

    private static let sizes = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4]       // byte di ogni tipo TIFF

    private static func clean(_ b: inout [UInt8], at start: Int, little: Bool) -> Bool {
        func short(_ p: Int) -> Int { little ? Int(b[p]) | Int(b[p + 1]) << 8 : Int(b[p]) << 8 | Int(b[p + 1]) }
        func long(_ p: Int) -> Int { little ? short(p) | short(p + 2) << 16 : short(p) << 16 | short(p + 2) }
        // una tabella vera ha voci in ordine e di tipo noto: così non si toccano byte che le somigliano per caso
        func entries(_ table: Int) -> Int? {
            guard table >= start + 8, table + 2 <= b.count else { return nil }
            let n = short(table)
            guard n > 0, n < 400, table + 2 + n * 12 <= b.count else { return nil }
            var last = -1
            for k in 0..<n {
                let e = table + 2 + k * 12, tag = short(e)
                guard tag >= last, (1...13).contains(short(e + 2)) else { return nil }
                last = tag
            }
            return n
        }
        let first = start + long(start + 4)
        guard let n = entries(first), let k = (0..<n).first(where: { short(first + 2 + $0 * 12) == 0x8825 }) else { return false }
        let entry = first + 2 + k * 12, place = start + long(entry + 8)
        if let m = entries(place) {
            for j in 0..<m {
                let e = place + 2 + j * 12, size = sizes[short(e + 2)] * long(e + 4), at = start + long(e + 8)
                if size > 4, size < 4096, at + size <= b.count { for q in at..<(at + size) { b[q] = 0 } }
            }
            for q in place..<(place + 2 + m * 12) { b[q] = 0 }
        }
        // la voce che porta alla posizione sparisce: le successive salgono di un posto
        let end = first + 2 + n * 12, tail = min(4, b.count - end)
        for q in entry..<(end - 12 + tail) { b[q] = b[q + 12] }
        for q in (end - 12 + tail)..<(end + tail) { b[q] = 0 }
        let less = n - 1
        b[first] = UInt8(little ? less & 255 : less >> 8)
        b[first + 1] = UInt8(little ? less >> 8 : less & 255)
        return true
    }
}
