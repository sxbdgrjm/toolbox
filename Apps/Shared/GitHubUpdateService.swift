import Foundation

/// GitHub Release 中可用的 `.toolboxupdate.zip` 升级包。
struct GitHubUpdate: Equatable {
    let version: SemVer
    let tag: String
    let name: String
    let notes: String
    let assetName: String
    let downloadURL: URL
    let size: Int
}

enum GitHubUpdateError: LocalizedError {
    case network(String)
    case rateLimited
    case noRelease
    case invalidRelease(String)
    case invalidCurrentVersion
    case missingUpdateAsset(String)
    case invalidAssetURL
    case untrustedRedirect(String)
    case downloadTooLarge
    case downloadEmpty
    case downloadSizeMismatch(expected: Int, actual: Int)
    case releaseTooLarge
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .network(let message): return "网络请求失败：\(message)"
        case .rateLimited: return "GitHub API 请求次数已用完，请稍后再试，或手动导入升级包"
        case .noRelease: return "GitHub 上还没有发布版本"
        case .invalidRelease(let message): return "GitHub Release 无效：\(message)"
        case .invalidCurrentVersion: return "当前版本无法识别"
        case .missingUpdateAsset(let expected): return "未找到对应版本的升级包：\(expected)"
        case .invalidAssetURL: return "升级包下载地址不是官方 GitHub 仓库"
        case .untrustedRedirect(let host): return "下载被重定向到非官方地址：\(host)"
        case .downloadTooLarge: return "升级包过大，已拒绝下载"
        case .downloadEmpty: return "下载的升级包为空"
        case .downloadSizeMismatch(let expected, let actual):
            return "下载大小与 Release 声明不一致（声明 \(expected) 字节，实际 \(actual) 字节）"
        case .releaseTooLarge: return "GitHub Release 响应过大，已拒绝读取"
        case .httpStatus(let code): return "GitHub 返回 HTTP \(code)"
        }
    }
}

/// 重定向目标策略：只允许官方 GitHub 域名与 GitHub 的资产 CDN。
enum GitHubRedirectPolicy {
    /// 检查最新 Release 的 API 请求。
    case releaseAPI
    /// 下载 `.toolboxupdate.zip` 的资产请求。
    case download
}

/// 校验每次 HTTP 重定向的目标；不在白名单内时拒绝跟随（completionHandler(nil)），
/// URLSession 会把 3xx 响应交回调用方，由调用方报错并清理。
final class GitHubRedirectGuard: NSObject, URLSessionTaskDelegate {
    let policy: GitHubRedirectPolicy
    private let lock = NSLock()
    private var _rejectedURL: URL?
    private var _redirectCount = 0

    /// C29-02：重定向回调在 URLSession delegate 队列执行，异步任务同时在读这些字段；
    /// 统一加锁，避免 rejectedURL/redirectCount 的数据竞争。
    var rejectedURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return _rejectedURL
    }

    var redirectCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _redirectCount
    }

    init(policy: GitHubRedirectPolicy) {
        self.policy = policy
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let url = request.url
        lock.lock()
        let allowed = _redirectCount < GitHubUpdateService.maxRedirects
            && (url.map { GitHubUpdateService.isAllowedRedirect($0, for: policy) } ?? false)
        if allowed {
            _redirectCount += 1
            lock.unlock()
            completionHandler(request)
        } else {
            if let url { _rejectedURL = url }
            lock.unlock()
            completionHandler(nil)
        }
    }
}

/// 从固定仓库的 GitHub Release 检查/下载升级包。
///
/// 安全边界：
/// - 只访问 `api.github.com` 上固定仓库的 Release，且重定向只允许 GitHub 域名；
/// - 正式通道只读 `/releases/latest` 且拒绝 prerelease；Beta 通道读取 Release 列表，
///   仅接受 `prerelease == true` 且 tag 为 `vx.y.z-beta.xx` 的版本（正式版仍可覆盖同核心 Beta）；
/// - 只接受 `github.com/sxbdgrjm/toolbox/releases/download/<tag>/<asset>` 的 HTTPS 地址，
///   重定向只允许 `github.com` 与 `*.githubusercontent.com`；
/// - 资产名必须与版本严格相等（不再用包含匹配，避免 4.0.1 命中 4.0.10）；
/// - 下载大小必须等于 Release 声明的 `size`；
/// - 下载后仍由 `UpdatePackage.prepare` 做 zip 结构与 SHA-256 校验，并让用户确认后才安装。
enum GitHubUpdateService {
    static let repository = "sxbdgrjm/toolbox"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasesListURL = URL(string: "https://api.github.com/repos/\(repository)/releases")!
    static let releaseDownloadPrefix = "/\(repository)/releases/download/"
    static let maxDownloadBytes = UpdatePackage.maxArchiveBytes
    /// latest Release JSON 的响应大小上限（防止异常大响应整体进内存）。
    static let maxReleaseBytes = 1024 * 1024
    /// Release 列表 JSON 的响应大小上限（Beta 通道需要读取多个 Release）。
    static let maxReleaseListBytes = 4 * 1024 * 1024
    static let maxRedirects = 5

    private struct ReleasePayload: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [AssetPayload]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name, body, draft, prerelease, assets
        }
    }

    private struct AssetPayload: Decodable {
        let name: String
        let browserDownloadURL: String
        let size: Int

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
        }
    }

    /// 期望的升级包资产名：`Toolbox-<version>.toolboxupdate.zip`。
    static func expectedAssetName(for version: SemVer) -> String {
        "Toolbox-\(version.description).toolboxupdate.zip"
    }

    /// 重定向目标是否为策略允许的官方地址（离线纯函数，自检可直接断言）。
    static func isAllowedRedirect(_ url: URL, for policy: GitHubRedirectPolicy) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        switch policy {
        case .releaseAPI:
            return host == "api.github.com" || host == "github.com" || host.hasSuffix(".githubusercontent.com")
        case .download:
            return host == "github.com" || host.hasSuffix(".githubusercontent.com")
        }
    }

    /// 请求当前仓库的最新版本；没有新版本时返回 nil。
    /// `includeBeta == false` 只读取 `/releases/latest`（正式版）；为 true 时读取 Release 列表，
    /// 同时考虑带 `pre-release` 标记的 `vx.y.z-beta.xx` 测试版。
    static func latest(
        currentVersion: String,
        includeBeta: Bool = false,
        session: URLSession = .shared
    ) async throws -> GitHubUpdate? {
        if includeBeta {
            return try await latestIncludingBeta(currentVersion: currentVersion, session: session)
        }
        // GitHub 的 releases/latest 可能被 CDN 短暂缓存；带一个时间戳绕过缓存，
        // 保证刚发布的版本能立即被检查到。
        let url = urlWithCacheBuster(latestReleaseURL)
        let data = try await fetch(url: url, currentVersion: currentVersion, maxBytes: maxReleaseBytes, session: session)
        return try parseLatestRelease(data, currentVersion: currentVersion)
    }

    private static func latestIncludingBeta(currentVersion: String, session: URLSession) async throws -> GitHubUpdate? {
        var components = URLComponents(url: releasesListURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "per_page", value: "30"),
            URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970))),
        ]
        let url = components?.url ?? urlWithCacheBuster(releasesListURL)
        let data = try await fetch(url: url, currentVersion: currentVersion, maxBytes: maxReleaseListBytes, session: session)
        return try parseBetaReleases(data, currentVersion: currentVersion)
    }

    private static func urlWithCacheBuster(_ base: URL) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
        return components?.url ?? base
    }

    private static func fetch(
        url: URL,
        currentVersion: String,
        maxBytes: Int,
        session: URLSession
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("Toolbox/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let redirectGuard = GitHubRedirectGuard(policy: .releaseAPI)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: redirectGuard)
        } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
        }
        if let rejected = redirectGuard.rejectedURL {
            throw GitHubUpdateError.untrustedRedirect(rejected.host ?? rejected.absoluteString)
        }
        guard let http = response as? HTTPURLResponse else {
            throw GitHubUpdateError.network("响应格式无效")
        }
        switch http.statusCode {
        case 200...299: break
        case 404: throw GitHubUpdateError.noRelease
        case 403, 429: throw GitHubUpdateError.rateLimited
        default: throw GitHubUpdateError.httpStatus(http.statusCode)
        }
        if http.expectedContentLength > Int64(maxBytes) {
            throw GitHubUpdateError.releaseTooLarge
        }
        // 流式读取并在超过上限时立即停止，避免异常大的响应整体进内存。
        var data = Data()
        data.reserveCapacity(Int(min(Int64(maxBytes), max(http.expectedContentLength, 64 * 1024))))
        do {
            for try await byte in bytes {
                guard data.count < maxBytes else { throw GitHubUpdateError.releaseTooLarge }
                data.append(byte)
            }
        } catch let error as GitHubUpdateError {
            throw error
        } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
        }
        return data
    }

    /// 纯解析函数（自检可离线测试）：从 latest release JSON 选出匹配版本的升级包。
    static func parseLatestRelease(_ data: Data, currentVersion: String) throws -> GitHubUpdate? {
        let release: ReleasePayload
        do {
            release = try JSONDecoder().decode(ReleasePayload.self, from: data)
        } catch {
            throw GitHubUpdateError.invalidRelease("JSON 无法解析")
        }
        guard !release.draft, !release.prerelease else { return nil }
        guard let current = SemVer(currentVersion) else {
            throw GitHubUpdateError.invalidCurrentVersion
        }
        let rawTag = release.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawVersion = versionString(fromTag: rawTag)
        guard let newVersion = SemVer(rawVersion) else {
            throw GitHubUpdateError.invalidRelease("tag_name 不是 x.y.z 或 x.y.z-beta.xx：\(release.tagName)")
        }
        // 正式通道不接受 Beta tag；防止仓库误把 Beta 标记成正式 Release 后推给正式用户。
        guard !newVersion.isBeta else {
            throw GitHubUpdateError.invalidRelease("latest Release 不能是 Beta 版本：\(release.tagName)")
        }
        guard newVersion > current else { return nil }
        return try makeUpdate(release: release, version: newVersion, tag: rawTag)
    }

    /// 纯解析函数（自检可离线测试）：从 Release 列表选择 Beta 通道可用的最高版本。
    /// 只接受与 GitHub `prerelease` 标记一致的 tag：Beta tag 必须勾选 Pre-release，
    /// 正式 tag 不得勾选 Pre-release；正式版按 SemVer 高于同核心版本 Beta。
    static func parseBetaReleases(_ data: Data, currentVersion: String) throws -> GitHubUpdate? {
        let releases: [ReleasePayload]
        do {
            releases = try JSONDecoder().decode([ReleasePayload].self, from: data)
        } catch {
            throw GitHubUpdateError.invalidRelease("JSON 无法解析")
        }
        guard let current = SemVer(currentVersion) else {
            throw GitHubUpdateError.invalidCurrentVersion
        }
        var selected: (release: ReleasePayload, version: SemVer, tag: String)?
        for release in releases {
            guard !release.draft else { continue }
            let rawTag = release.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVersion = versionString(fromTag: rawTag)
            guard let version = SemVer(rawVersion) else { continue }
            guard release.prerelease == version.isBeta else { continue }
            guard version > current else { continue }
            if let existing = selected, !(version > existing.version) { continue }
            selected = (release, version, rawTag)
        }
        guard let selected else { return nil }
        return try makeUpdate(release: selected.release, version: selected.version, tag: selected.tag)
    }

    private static func versionString(fromTag rawTag: String) -> String {
        rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
    }

    private static func makeUpdate(release: ReleasePayload, version: SemVer, tag: String) throws -> GitHubUpdate {
        // 资产名必须严格等于 Toolbox-<version>.toolboxupdate.zip。
        // 不再用 contains 兜底：4.0.1 曾会命中 4.0.10 这类别的版本。
        let expectedName = expectedAssetName(for: version)
        guard let asset = release.assets.first(where: { $0.name == expectedName }) else {
            throw GitHubUpdateError.missingUpdateAsset(expectedName)
        }
        guard let url = URL(string: asset.browserDownloadURL),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.path == "\(releaseDownloadPrefix)\(tag)/\(expectedName)"
        else {
            throw GitHubUpdateError.invalidAssetURL
        }
        return GitHubUpdate(
            version: version,
            tag: tag,
            name: release.name ?? "Toolbox \(tag)",
            notes: release.body ?? "",
            assetName: asset.name,
            downloadURL: url,
            size: asset.size
        )
    }

    /// 下载升级包到指定临时目录；调用方负责清理目录。
    static func download(_ update: GitHubUpdate, to directory: URL, session: URLSession = .shared) async throws -> URL {
        guard update.size > 0, update.size <= maxDownloadBytes else {
            throw update.size > maxDownloadBytes ? GitHubUpdateError.downloadTooLarge : GitHubUpdateError.downloadEmpty
        }
        // 即使 GitHubUpdate 不是 parseLatestRelease 产生的，也再次确认下载起点是官方地址。
        guard update.downloadURL.scheme?.lowercased() == "https",
              update.downloadURL.host?.lowercased() == "github.com",
              update.downloadURL.path.hasPrefix(releaseDownloadPrefix) else {
            throw GitHubUpdateError.invalidAssetURL
        }
        let expectedName = expectedAssetName(for: update.version)
        guard update.assetName == expectedName else {
            throw GitHubUpdateError.invalidRelease("升级包文件名与版本不匹配：\(update.assetName)")
        }
        var request = URLRequest(url: update.downloadURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 120
        request.setValue("Toolbox", forHTTPHeaderField: "User-Agent")

        let redirectGuard = GitHubRedirectGuard(policy: .download)
        let fm = FileManager.default
        do { try fm.createDirectory(at: directory, withIntermediateDirectories: true) } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
        }
        let temporaryURL = directory.appendingPathComponent(".download-\(UUID().uuidString).part")
        fm.createFile(atPath: temporaryURL.path, contents: nil)
        let handle: FileHandle
        do { handle = try FileHandle(forWritingTo: temporaryURL) } catch {
            try? fm.removeItem(at: temporaryURL)
            throw GitHubUpdateError.network(error.localizedDescription)
        }
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: redirectGuard)
            guard let http = response as? HTTPURLResponse else {
                throw GitHubUpdateError.network("响应格式无效")
            }
            if let rejected = redirectGuard.rejectedURL {
                throw GitHubUpdateError.untrustedRedirect(rejected.host ?? rejected.absoluteString)
            }
            guard (200...299).contains(http.statusCode) else {
                throw GitHubUpdateError.httpStatus(http.statusCode)
            }
            if let length = http.value(forHTTPHeaderField: "Content-Length").flatMap({ Int64($0) }) {
                if length > Int64(maxDownloadBytes) { throw GitHubUpdateError.downloadTooLarge }
                if length != Int64(update.size) {
                    throw GitHubUpdateError.downloadSizeMismatch(expected: update.size, actual: Int(length))
                }
            }
            // C26-07：边收边写边计数，超过声明大小/上限立即中止，不再先把整个资产写进临时目录。
            var total = 0
            var buffer = Data()
            buffer.reserveCapacity(64 * 1024)
            for try await byte in bytes {
                total += 1
                if total > maxDownloadBytes { throw GitHubUpdateError.downloadTooLarge }
                if total > update.size {
                    throw GitHubUpdateError.downloadSizeMismatch(expected: update.size, actual: total)
                }
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty { try handle.write(contentsOf: buffer) }
            try handle.close()
            guard total > 0 else { throw GitHubUpdateError.downloadEmpty }
            return try finalizeDownload(
                temporaryURL: temporaryURL,
                response: response,
                update: update,
                assetName: expectedName,
                redirectGuard: redirectGuard,
                directory: directory
            )
        } catch {
            try? handle.close()
            try? fm.removeItem(at: temporaryURL)
            if let updateError = error as? GitHubUpdateError { throw updateError }
            throw GitHubUpdateError.network(error.localizedDescription)
        }
    }

    /// 下载完成后的校验与落盘：重定向/状态码/大小上限/声明大小/文件名。
    static func finalizeDownload(
        temporaryURL: URL,
        response: URLResponse,
        update: GitHubUpdate,
        assetName: String,
        redirectGuard: GitHubRedirectGuard,
        directory: URL
    ) throws -> URL {
        if let rejected = redirectGuard.rejectedURL {
            throw GitHubUpdateError.untrustedRedirect(rejected.host ?? rejected.absoluteString)
        }
        guard let http = response as? HTTPURLResponse else {
            throw GitHubUpdateError.network("响应格式无效")
        }
        guard (200...299).contains(http.statusCode) else {
            throw GitHubUpdateError.httpStatus(http.statusCode)
        }
        let safeName = URL(fileURLWithPath: assetName).lastPathComponent
        guard safeName == assetName, safeName.hasSuffix(".toolboxupdate.zip") else {
            throw GitHubUpdateError.invalidRelease("升级包文件名无效")
        }
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(safeName)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: temporaryURL, to: destination)
            let fileSize = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard fileSize > 0 else {
                try? fileManager.removeItem(at: destination)
                throw GitHubUpdateError.downloadEmpty
            }
            guard fileSize <= maxDownloadBytes else {
                try? fileManager.removeItem(at: destination)
                throw GitHubUpdateError.downloadTooLarge
            }
            // 必须与 Release API 声明的资产大小一致，避免被替换成别的文件。
            guard fileSize == update.size else {
                let actual = fileSize
                try? fileManager.removeItem(at: destination)
                throw GitHubUpdateError.downloadSizeMismatch(expected: update.size, actual: actual)
            }
            return destination
        } catch let error as GitHubUpdateError {
            throw error
        } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
        }
    }
}
