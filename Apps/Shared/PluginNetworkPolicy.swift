import Foundation

/// 插件 `http` 动作的网络边界：只允许公网 http(s)，禁止本机/内网/特殊地址。
enum PluginNetworkPolicy {
    static func isSafeRemoteURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        return isPublicHost(host)
    }

    static func isPublicHost(_ rawHost: String) -> Bool {
        let host = rawHost
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()

        // IPv6
        if host.contains(":") {
            if host == "::" || host == "::1" { return false }
            // IPv4-mapped IPv6：::ffff:127.0.0.1
            if host.hasPrefix("::ffff:") {
                let tail = String(host.dropFirst("::ffff:".count))
                return !isPrivateIPv4(tail)
            }
            // 0:0:0:0:0:ffff:127.0.0.1
            if host.hasPrefix("0:0:0:0:0:ffff:") {
                let tail = String(host.dropFirst("0:0:0:0:0:ffff:".count))
                return !isPrivateIPv4(tail)
            }
            // fe80::/10 link-local
            if host.hasPrefix("fe8") || host.hasPrefix("fe9")
                || host.hasPrefix("fea") || host.hasPrefix("feb") {
                return false
            }
            // fc00::/7 ULA
            if host.hasPrefix("fc") || host.hasPrefix("fd") { return false }
            // ff00::/8 multicast
            if host.hasPrefix("ff") { return false }
            return true
        }

        // localhost / .local
        if host == "localhost" || host.hasSuffix(".local") { return false }
        return !isPrivateIPv4(host)
    }

    static func isPrivateIPv4(_ raw: String) -> Bool {
        let parts = raw.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ 0...255 ~= $0 }) else {
            // 不是 IPv4 就交给上层判断（域名默认放行）
            return false
        }
        let a = parts[0]
        let b = parts[1]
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
}
