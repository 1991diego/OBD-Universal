import Foundation

enum OBDReply {
    static func lines(_ raw: String) -> [[UInt8]] {
        var result = [[UInt8]]()
        var expected = 0
        for line in raw.uppercased().split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == ">" || $0 == "\r\n" }) {
            var s = line.filter { !$0.isWhitespace }.replacingOccurrences(of: "SEARCHING...", with: "")
            if let colon = s.firstIndex(of: ":") {
                guard let n = Int(s[..<colon], radix: 16) else { continue }
                if n == 0 { expected = 0 }
                guard n == expected else { return [] }
                expected += 1
                s = String(s[s.index(after: colon)...])
            }
            guard !s.isEmpty, s.count % 2 == 0, s.allSatisfy({ $0.isHexDigit }) else { continue }
            var bytes = [UInt8]()
            var hex = s[...]
            while !hex.isEmpty {
                guard let b = UInt8(hex.prefix(2), radix: 16) else { return [] }
                bytes.append(b)
                hex = hex.dropFirst(2)
            }
            if line.contains(":"), !line.filter({ !$0.isWhitespace }).hasPrefix("0:"), !result.isEmpty {
                result[result.count - 1] += bytes
            } else { result.append(bytes) }
        }
        return result
    }

    static func valid(_ vin: String) -> Bool {
        vin.utf8.count == 17 && Set(vin).count > 1 &&
        vin.allSatisfy { "ABCDEFGHJKLMNPRSTUVWXYZ0123456789".contains($0) }
    }

    static func vin(_ raw: String) -> String? {
        var candidates = Set<String>()
        var parts = [UInt8]()
        var next = 1
        for row in lines(raw) where row.starts(with: [0x49, 2]) {
            let payload = Array(row.dropFirst(2))
            var bytes = payload
            if payload.count == 5 {
                guard Int(payload[0]) == next else { return nil }
                next += 1
                parts += payload.dropFirst()
                guard next == 6 else { continue }
                bytes = Array(parts.drop(while: { $0 == 0 }))
                parts = []; next = 1
            } else if payload.first == 1 { bytes.removeFirst() }
            guard let value = String(bytes: bytes, encoding: .ascii), valid(value) else { return nil }
            candidates.insert(value)
        }
        return candidates.count == 1 && parts.isEmpty ? candidates.first : nil
    }

    static func supported(_ raw: String, base: Int) -> Set<Int>? {
        var ids = Set<Int>()
        var found = false
        for row in lines(raw) where row.count >= 6 && row[0] == 65 && Int(row[1]) == base {
            found = true
            for i in 0..<32 where row[2 + i / 8] & (0x80 >> (i % 8)) != 0 { ids.insert(base + i + 1) }
        }
        return found ? ids : nil
    }

    static func faults(_ raw: String) -> [String]? {
        var codes = Set<String>()
        var found = false
        for row in lines(raw) where row.first == 0x43 {
            var data = Array(row.dropFirst())
            guard !data.isEmpty else { return nil }
            if data.count % 2 == 1 {
                let count = Int(data.removeFirst())
                guard data.count >= count * 2 else { return nil }
                data = Array(data.prefix(count * 2))
            }
            found = true
            for i in stride(from: 0, to: data.count, by: 2) {
                let a = Int(data[i]), b = Int(data[i+1])
                if a != 0 || b != 0 {
                    codes.insert(["P","C","B","U"][a >> 6] + String(format: "%02X%02X", a & 63, b))
                }
            }
        }
        return found ? codes.sorted() : nil
    }
}


enum ELMCheck {
    static func adapter(_ response: String) -> Bool {
        guard response.contains(">") else { return false }
        let id = response.uppercased().replacingOccurrences(of: "ATI", with: "")
        return ["ELM", "STN", "OBD", "VLINK", "VGATE", "V1.", "V2.", "V3.", "OK"].contains { id.contains($0) }
    }

    static func payload(_ response: String, pid: String) -> [UInt8]? {
        let marker = "41" + String(pid.suffix(2))
        for line in response.uppercased().components(separatedBy: .newlines) {
            let compact = line.filter { !$0.isWhitespace && $0 != ">" }.replacingOccurrences(of: "SEARCHING...", with: "")
            guard let range = compact.range(of: marker) else { continue }
            let prefix = compact[..<range.lowerBound]
            guard prefix.isEmpty || prefix == pid || ([2,3,5,8,10].contains(prefix.count) && prefix.allSatisfy({ $0.isHexDigit })) else { continue }
            var tail = compact[range.upperBound...]
            var bytes = [UInt8]()
            while tail.count >= 2, let b = UInt8(tail.prefix(2), radix: 16) {
                bytes.append(b)
                tail = tail.dropFirst(2)
            }
            if !bytes.isEmpty { return bytes }
        }
        return nil
    }
}
