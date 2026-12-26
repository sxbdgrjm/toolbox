import Darwin
import Foundation

/// 插件 `http` 动作的网络边界：只允许公网 http(s)，禁止本机/内网/特殊地址。
/// 数字地址统一走 `inet_pton`；请求前再做一次 DNS 解析校验，降低域名指向内网的风险。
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
        if isInternalMappingDomain(host) { return false }

        if let bytes = ipv4Bytes(host) {
            return !isPrivateIPv4(bytes)
        }
        if let bytes = ipv6Bytes(host) {
            return !isPrivateIPv6(bytes)
        }
        if looksLikeNumericHost(host) {
            return false
        }
        return true
    }

    /// 请求前解析域名，任一 A/AAAA 记录为内网就拒绝。
    /// 注意：仍不能完全防御 DNS rebinding（解析与连接之间的二次解析）。
    static func resolvesToPublicHosts(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return false }

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else {
            return false
        }
        defer { freeaddrinfo(first) }

        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let info = pointer {
            var buffer = [CChar](repeating: 0, count: 1025)
            let status = getnameinfo(
                info.pointee.ai_addr,
                info.pointee.ai_addrlen,
                &buffer,
                socklen_t(buffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            if status != 0 { return false }
            let ip = String(cString: buffer)
            if !isPublicHost(ip) { return false }
            pointer = info.pointee.ai_next
        }
        return true
    }

    static func isInternalMappingDomain(_ host: String) -> Bool {
        let blocked = [
            "nip.io", "sslip.io", "xip.io", "localtest.me", "lvh.me",
            "localhost.localdomain", "metadata.google.internal", "traefik.me",
        ]
        if blocked.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return true
        }
        let internalSuffixes = [".internal", ".home.arpa", ".localdomain", ".lan"]
        return internalSuffixes.contains { host.hasSuffix($0) }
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
        let c = bytes[2]
        if a == 0 { return true }
        if a == 10 { return true }
        if a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        if a == 198 && (b == 18 || b == 19) { return true }
        // 特殊用途段：IETF 协议分配 / 文档示例 / 6to4 relay anycast
        if a == 192 && b == 0 && c == 0 { return true }   // 192.0.0.0/24
        if a == 192 && b == 0 && c == 2 { return true }   // 192.0.2.0/24 TEST-NET-1
        if a == 192 && b == 88 && c == 99 { return true } // 192.88.99.0/24
        if a == 198 && b == 51 && c == 100 { return true } // 198.51.100.0/24 TEST-NET-2
        if a == 203 && b == 0 && c == 113 { return true }  // 203.0.113.0/24 TEST-NET-3
        if a >= 224 { return true }
        return false
    }

    private static func isPrivateIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }
        let embedded = Array(bytes[12..<16])

        // IPv4-mapped ::ffff:a.b.c.d
        if bytes[0..<10].allSatisfy({ $0 == 0 }),
           bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isPrivateIPv4(embedded)
        }
        // IPv4-translated ::ffff:0:a.b.c.d (RFC 2765)
        if bytes[0..<8].allSatisfy({ $0 == 0 }),
           bytes[8] == 0xFF, bytes[9] == 0xFF,
           bytes[10] == 0, bytes[11] == 0 {
            return true
        }
        // 已弃用的 IPv4-compatible ::a.b.c.d 以及 :: / ::1
        if bytes[0..<12].allSatisfy({ $0 == 0 }) {
            return isPrivateIPv4(embedded)
        }

        // 6to4 2002::/16：内嵌 IPv4 位于 bytes[2..<6]，按 IPv4 规则判断。
        if bytes[0] == 0x20, bytes[1] == 0x02 {
            return isPrivateIPv4(Array(bytes[2..<6]))
        }
        // NAT64 64:ff9b::/96：内嵌 IPv4 位于最后 4 字节；64:ff9b:1::/48 为本地使用，直接拒绝。
        if bytes[0] == 0x00, bytes[1] == 0x64, bytes[2] == 0xFF, bytes[3] == 0x9B {
            if bytes[4] == 0x00, bytes[5] == 0x01 { return true } // 64:ff9b:1::/48
            if bytes[4..<12].allSatisfy({ $0 == 0 }) {
                return isPrivateIPv4(embedded)
            }
            return true
        }
        // Teredo 2001:0::/32
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x00, bytes[3] == 0x00 { return true }
        // 文档 / 基准 / discard-only 等特殊段
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x0D, bytes[3] == 0xB8 { return true } // 2001:db8::/32
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] == 0x00, bytes[3] == 0x02 { return true } // 2001:2::/48
        if bytes[0] == 0x01, bytes[1] == 0x00, bytes[2..<8].allSatisfy({ $0 == 0 }) { return true } // 100::/64

        // 已弃用的 site-local fec0::/10
        if bytes[0] == 0xFE, (bytes[1] & 0xC0) == 0xC0 { return true }
        // 链路本地 fe80::/10
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
        // 唯一本地地址 fc00::/7
        if (bytes[0] & 0xFE) == 0xFC { return true }
        // 组播 ff00::/8
        if bytes[0] == 0xFF { return true }
        return false
    }
}
