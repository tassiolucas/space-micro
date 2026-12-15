import Foundation

/// Transporte do teclado: HID vendor report 6 com 63 bytes de corpo.
/// Cada report = [2][len 1...61][len bytes de JSON]. Uma mensagem termina em "\n".
/// Mesmo formato do AI Micro Basic (main/protocol/protocol.cpp).
public enum Wire {
    public static let reportID: UInt8 = 6
    public static let reportSize = 63
    public static let fragmentSize = 61
    public static let jsonLimit = 4096

    /// Quebra uma mensagem JSON em reports de 63 bytes (sem o byte do report ID).
    public static func fragments(_ json: String) -> [[UInt8]] {
        var wire = Array(json.utf8)
        guard !wire.isEmpty, wire.count <= jsonLimit else { return [] }
        wire.append(UInt8(ascii: "\n"))
        var out: [[UInt8]] = []
        var offset = 0
        while offset < wire.count {
            let n = min(fragmentSize, wire.count - offset)
            var report = [UInt8](repeating: 0, count: reportSize)
            report[0] = 2
            report[1] = UInt8(n)
            report.replaceSubrange(2..<(2 + n), with: wire[offset..<(offset + n)])
            out.append(report)
            offset += n
        }
        return out
    }
}

/// Remonta mensagens a partir dos reports recebidos. Uma instância por aparelho/link.
public struct Deframer {
    private var buffer: [UInt8] = []
    public private(set) var errors = 0
    public init() {}

    /// Aceita o corpo de 63 bytes; tolera receber 64 bytes com o report ID na frente.
    public mutating func feed(_ bytes: [UInt8]) -> [String] {
        var body = bytes
        if body.count == Wire.reportSize + 1, body.first == Wire.reportID { body.removeFirst() }
        guard body.count >= 2, body[0] == 2, Int(body[1]) <= Wire.fragmentSize, body.count >= Int(body[1]) + 2 else {
            errors += 1
            buffer.removeAll()
            return []
        }
        var messages: [String] = []
        for byte in body[2..<(2 + Int(body[1]))] {
            if byte == UInt8(ascii: "\n") {
                if let text = String(bytes: buffer, encoding: .utf8), !text.isEmpty { messages.append(text) }
                buffer.removeAll()
            } else if buffer.count < Wire.jsonLimit {
                buffer.append(byte)
            } else {
                errors += 1
                buffer.removeAll()
            }
        }
        return messages
    }
}
