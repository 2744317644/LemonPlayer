import Foundation
import LemonCore

/// 下载记录持久化（JSON + 断点数据文件）。按账号隔离目录。
public struct DownloadStore: Sendable {
    private let fileURL: URL
    private let root: URL
    private let legacyRoot: URL
    private let base: URL

    public init(directory: URL? = nil, account: String = AccountScope.currentSubject()) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.base = base
        legacyRoot = base.appendingPathComponent("LemonPlayer", isDirectory: true)
        root = AccountScope.directory(under: legacyRoot, subject: account)
        fileURL = root.appendingPathComponent("downloads.json")
    }

    /// 同一根目录下另一个账号的存储（切换账号用）。
    func switchingAccount(to account: String) -> DownloadStore {
        DownloadStore(directory: base, account: account)
    }

    /// 记录文件所在目录（`downloads.json`、`Downloads/`、`ResumeData/` 的父目录）。
    public var directory: URL { root }

    public var downloadsDirectory: URL {
        root.appendingPathComponent("Downloads", isDirectory: true)
    }

    public var resumeDataDirectory: URL {
        root.appendingPathComponent("ResumeData", isDirectory: true)
    }

    /// 落盘文件名：`<fileID>-<文件名>`。文件名过长时保留扩展名并截断，避免超过文件系统 255 字节上限导致 move 失败。
    public static func destinationFileName(id: String, fileName: String, maxBytes: Int = 200) -> String {
        let ext = (fileName as NSString).pathExtension
        let extPart = ext.isEmpty ? "" : "." + ext
        let extBytes = extPart.utf8.count
        let base = (fileName as NSString).deletingPathExtension
        var stem = base.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let budget = max(1, maxBytes - id.utf8.count - 1 - extBytes)
        while stem.utf8.count > budget, !stem.isEmpty {
            stem.removeLast()
        }
        return "\(id)-\(stem)\(extPart)"
    }

    public func load() -> [DownloadRecord] {
        guard let data = try? Data(contentsOf: fileURL),
              let records = try? JSONDecoder().decode([DownloadRecord].self, from: data) else {
            return []
        }
        return records
    }

    public func save(_ records: [DownloadRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - 断点数据持久化（App 重启后仍可续传）

    public func saveResumeData(_ data: Data, id: String) {
        try? FileManager.default.createDirectory(at: resumeDataDirectory, withIntermediateDirectories: true)
        try? data.write(to: resumeDataURL(id: id), options: .atomic)
    }

    public func resumeData(id: String) -> Data? {
        try? Data(contentsOf: resumeDataURL(id: id))
    }

    public func removeResumeData(id: String) {
        try? FileManager.default.removeItem(at: resumeDataURL(id: id))
    }

    private func resumeDataURL(id: String) -> URL {
        resumeDataDirectory.appendingPathComponent("\(id).resume")
    }

    // MARK: - 旧数据迁移

    /// 旧版本的下载记录与文件都在未按账号隔离的目录里：首次以账号身份访问时整体搬过来。
    /// 返回迁移后的记录（`localPath` 已指向新位置）；不需要迁移时返回 nil。
    /// 搬迁后旧记录文件会被改名，只会被第一个登录的账号认领一次，不会出现两个账号各自认领同一批文件。
    public func adoptLegacyDownloadsIfNeeded() -> [DownloadRecord]? {
        guard root != legacyRoot else { return nil }
        let fileManager = FileManager.default
        let legacyRecords = legacyRoot.appendingPathComponent("downloads.json")
        guard !fileManager.fileExists(atPath: fileURL.path),
              fileManager.fileExists(atPath: legacyRecords.path),
              let data = try? Data(contentsOf: legacyRecords),
              var records = try? JSONDecoder().decode([DownloadRecord].self, from: data) else {
            return nil
        }

        let legacyDownloads = legacyRoot.appendingPathComponent("Downloads", isDirectory: true)
        try? fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: resumeDataDirectory, withIntermediateDirectories: true)

        for index in records.indices {
            guard let path = records[index].localPath else { continue }
            let source = URL(fileURLWithPath: path)
            guard source.deletingLastPathComponent().standardizedFileURL == legacyDownloads.standardizedFileURL else {
                continue
            }
            let target = downloadsDirectory.appendingPathComponent(source.lastPathComponent)
            do {
                try fileManager.moveItem(at: source, to: target)
                records[index].localPath = target.path
            } catch {
                // 文件已不存在或已搬过：保留原路径
            }
        }

        let legacyResume = legacyRoot.appendingPathComponent("ResumeData", isDirectory: true)
        if let items = try? fileManager.contentsOfDirectory(at: legacyResume, includingPropertiesForKeys: nil) {
            for item in items {
                try? fileManager.moveItem(at: item, to: resumeDataDirectory.appendingPathComponent(item.lastPathComponent))
            }
        }
        save(records)
        // 只认领一次：改名后其他账号不会再读到这份旧记录（文件已经搬到第一个账号的目录里了）
        try? FileManager.default.moveItem(
            at: legacyRecords,
            to: legacyRoot.appendingPathComponent("downloads.migrated.json")
        )
        return records
    }
}
