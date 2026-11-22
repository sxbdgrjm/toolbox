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
        if a == 0 { return true }
        if a == 10 { return true }
        if a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        if a == 198 && (b == 18 || b == 19) { return true }
        if a >= 224 { return true }
        return false
    }

    private static func isPrivateIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }

        if bytes[0..<10].allSatisfy({ $0 == 0 }),
           bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isPrivateIPv4(Array(bytes[12..<16]))
        }

        let allZeroExceptLast = bytes[0..<15].allSatisfy { $0 == 0 }
        if allZeroExceptLast && (bytes[15] == 0 || bytes[15] == 1) { return true }

        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
        if (bytes[0] & 0xFE) == 0xFC { return true }
        if bytes[0] == 0xFF { return true }
        return false
    }
}
