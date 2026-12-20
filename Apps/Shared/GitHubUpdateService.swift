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
    case missingUpdateAsset
    case invalidAssetURL
    case downloadTooLarge
    case downloadEmpty
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .network(let message): return "网络请求失败：\(message)"
        case .rateLimited: return "GitHub API 请求次数已用完，请稍后再试，或手动导入升级包"
        case .noRelease: return "GitHub 上还没有发布版本"
        case .invalidRelease(let message): return "GitHub Release 无效：\(message)"
        case .invalidCurrentVersion: return "当前版本无法识别"
        case .missingUpdateAsset: return "最新 Release 没有 .toolboxupdate.zip 升级包"
        case .invalidAssetURL: return "升级包下载地址不是官方 GitHub 仓库"
        case .downloadTooLarge: return "升级包过大，已拒绝下载"
        case .downloadEmpty: return "下载的升级包为空"
        case .httpStatus(let code): return "GitHub 返回 HTTP \(code)"
        }
    }
}

/// 从固定仓库的 GitHub Release 检查/下载升级包。
///
/// 安全边界：
/// - 只访问 `api.github.com` 上固定仓库的 latest release；
/// - 只接受 `github.com/sxbdgrjm/toolbox/releases/download/...` 的 HTTPS 地址；
/// - 下载后仍由 `UpdatePackage.prepare` 做 zip 结构与 SHA-256 校验，并让用户确认后才安装。
enum GitHubUpdateService {
    static let repository = "sxbdgrjm/toolbox"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releaseDownloadPrefix = "/\(repository)/releases/download/"
    static let maxDownloadBytes = UpdatePackage.maxArchiveBytes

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

    /// 请求当前仓库最新 Release；没有新版本时返回 nil。
    static func latest(currentVersion: String, session: URLSession = .shared) async throws -> GitHubUpdate? {
        // GitHub 的 releases/latest 可能被 CDN 短暂缓存；带一个时间戳绕过缓存，
        // 保证刚发布的版本能立即被检查到。
        var components = URLComponents(url: latestReleaseURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
        var request = URLRequest(url: components?.url ?? latestReleaseURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("Toolbox/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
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
        return try parseLatestRelease(data, currentVersion: currentVersion)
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
        let rawVersion = rawTag.hasPrefix("v") || rawTag.hasPrefix("V")
            ? String(rawTag.dropFirst())
            : rawTag
        guard let newVersion = SemVer(rawVersion) else {
            throw GitHubUpdateError.invalidRelease("tag_name 不是 x.y.z：\(release.tagName)")
        }
        guard newVersion > current else { return nil }

        let expectedName = "Toolbox-\(newVersion).toolboxupdate.zip"
        let updateAssets = release.assets.filter { $0.name.hasSuffix(".toolboxupdate.zip") }
        guard let asset = updateAssets.first(where: { $0.name == expectedName })
            ?? updateAssets.first(where: { $0.name.contains(newVersion.description) })
        else {
            throw GitHubUpdateError.missingUpdateAsset
        }
        guard let url = URL(string: asset.browserDownloadURL),
              url.scheme == "https",
              url.host == "github.com",
              url.path.hasPrefix(releaseDownloadPrefix)
        else {
            throw GitHubUpdateError.invalidAssetURL
        }
        return GitHubUpdate(
            version: newVersion,
            tag: rawTag,
            name: release.name ?? "Toolbox \(rawTag)",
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
        var request = URLRequest(url: update.downloadURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 120
        request.setValue("Toolbox", forHTTPHeaderField: "User-Agent")

        let temporaryURL: URL
        let response: URLResponse
        do {
            (temporaryURL, response) = try await session.download(for: request)
        } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw GitHubUpdateError.httpStatus(http.statusCode)
        }
        let safeName = URL(fileURLWithPath: update.assetName).lastPathComponent
        guard !safeName.isEmpty, safeName.hasSuffix(".toolboxupdate.zip") else {
            throw GitHubUpdateError.invalidRelease("升级包文件名无效")
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(safeName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            let fileSize = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard fileSize > 0 else { throw GitHubUpdateError.downloadEmpty }
            guard fileSize <= maxDownloadBytes else {
                try? FileManager.default.removeItem(at: destination)
                throw GitHubUpdateError.downloadTooLarge
            }
            return destination
        } catch let error as GitHubUpdateError {
            throw error
        } catch {
            throw GitHubUpdateError.network(error.localizedDescription)
        }
    }
}
