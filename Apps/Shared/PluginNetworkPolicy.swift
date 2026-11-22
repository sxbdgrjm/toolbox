import Darwin
import Foundation

/// 插件 `http` 动作的网络边界：只允许公网 http(s)，禁止本机/内网/特殊地址。
/// 不再依赖字符串前缀：数字地址统一走 `inet_pton`，再按字节判断。
enum PluginNetworkPolicy {
    static func isSafeRemoteURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        return isPublicHost(host)
    }

    static func isPublicHost(_ rawHost: String) -> Bool {
        var host = rawHost
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return false }

        if host == "localhost" || host.hasSuffix(".local") { return false }
        if host.contains("%") { return false } // IPv6 zone id

        // 1) 标准 IPv4 点分
        if let bytes = ipv4Bytes(host) {
            return !isPrivateIPv4(bytes)
        }

        // 2) IPv6（含 ::ffff:7f00:1 这类十六进制映射）
        if let bytes = ipv6Bytes(host) {
            return !isPrivateIPv6(bytes)
        }

        // 3) 数字/十六进制简写：127.1、2130706433、0x7f000001 等
        if looksLikeNumericHost(host) {
            return false
        }

        return true
    }

    // MARK: 解析

    private static func ipv4Bytes(_ host: String) -> [UInt8]? {
        var addr = in_addr()
        guard inet_pton(AF_INET, host, &addr) == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    private static func ipv6Bytes(_ host: String) -> [UInt8]? {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    private static func looksLikeNumericHost(_ host: String) -> Bool {
        if host.hasPrefix("0x") || host.hasPrefix("0X") { return true }
        let allowed = CharacterSet(charactersIn: "0123456789.")
        return host.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: 判断

    static func isPrivateIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return true }
        let a = bytes[0]
        let b = bytes[1]
        if a == 0 { return true }                          // 0.0.0.0/8
        if a == 10 { return true }                         // 10/8
        if a == 127 { return true }                        // loopback
        if a == 169 && b == 254 { return true }            // link-local
        if a == 172 && (16...31).contains(b) { return true } // 172.16/12
        if a == 192 && b == 168 { return true }            // 192.168/16
        if a == 100 && (64...127).contains(b) { return true } // CGNAT 100.64/10
        if a == 198 && (b == 18 || b == 19) { return true }   // 198.18/15
        if a >= 224 { return true }                        // multicast / reserved
        return false
    }

    private static func isPrivateIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }

        // IPv4-mapped: ::ffff:a.b.c.d 或 ::ffff:7f00:1
        if bytes[0..<10].allSatisfy({ $0 == 0 }),
           bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isPrivateIPv4(Array(bytes[12..<16]))
        }

        // :: 与 ::1
        let allZeroExceptLast = bytes[0..<15].allSatisfy { $0 == 0 }
        if allZeroExceptLast && (bytes[15] == 0 || bytes[15] == 1) { return true }

        // fe80::/10 link-local
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
        // fc00::/7 ULA
        if (bytes[0] & 0xFE) == 0xFC { return true }
        // ff00::/8 multicast
        if bytes[0] == 0xFF { return true }

        return false
    }
}
