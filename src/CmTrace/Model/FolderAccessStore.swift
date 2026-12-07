//
//  FolderAccessStore.swift
//  CmTrace
//

import Foundation

/// Remembers folders the user granted access to, as app-scoped security bookmarks.
///
/// The sandbox only grants access to the files the user picked. To load a rotated sibling (`X.lo_` next to `X.log`)
/// the app needs access to the folder, which the user grants once through an open panel.
nonisolated struct FolderAccessStore {
    private let defaults: UserDefaults
    private let keyPrefix = "FolderBookmark:"
    private let filePrefix = "FileBookmark:"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The defaults key for a directory: its standardized, symlink-resolved path
    static func key(for directory: URL) -> String {
        directory.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Stores a bookmark for `folder`, which must have been selected by the user
    func remember(_ folder: URL) throws {
        let data = try folder.bookmarkData(options: .withSecurityScope,
                                           includingResourceValuesForKeys: nil,
                                           relativeTo: nil)
        defaults.set(data, forKey: keyPrefix + Self.key(for: folder))
    }

    func forget(_ folder: URL) {
        defaults.removeObject(forKey: keyPrefix + Self.key(for: folder))
    }

    /// `true` if a bookmark is stored for `directory` or one of its ancestors
    func hasBookmark(covering directory: URL) -> Bool {
        bookmarkKey(covering: directory) != nil
    }

    /// Stores a bookmark for a file the user opened, so that it can be opened again later (Open Recent)
    func rememberFile(_ file: URL) throws {
        let data = try file.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: filePrefix + file.standardizedFileURL.path)
    }

    /// Resolves the bookmark stored for `file`, refreshing it if stale. `nil` if there is none or it is invalid.
    /// The caller has to call `startAccessingSecurityScopedResource()` on the result (and stop it afterwards).
    func resolvedFile(at file: URL) -> URL? {
        let key = filePrefix + file.standardizedFileURL.path
        guard let data = defaults.data(forKey: key) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            defaults.removeObject(forKey: key)
            return nil
        }
        if isStale {
            let started = url.startAccessingSecurityScopedResource()
            defer { if started { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(fresh, forKey: key)
            }
        }
        return url
    }

    /// Resolves the stored bookmark for `directory` or the closest ancestor with one.
    ///
    /// A stale bookmark is refreshed; a bookmark that cannot be resolved is removed.
    /// The caller has to call `startAccessingSecurityScopedResource()` on the result (and stop it afterwards).
    func resolvedFolder(covering directory: URL) -> URL? {
        guard let key = bookmarkKey(covering: directory),
              let data = defaults.data(forKey: keyPrefix + key) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: .withSecurityScope,
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &isStale) else {
            defaults.removeObject(forKey: keyPrefix + key)
            return nil
        }
        if isStale {
            // Refreshing needs access to the resource
            let started = url.startAccessingSecurityScopedResource()
            defer { if started { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(fresh, forKey: keyPrefix + key)
            }
        }
        return url
    }

    /// The key of the bookmark that covers `directory`: the directory itself or its closest ancestor
    private func bookmarkKey(covering directory: URL) -> String? {
        var path = Self.key(for: directory)
        while true {
            if defaults.data(forKey: keyPrefix + path) != nil { return path }
            let parent = (path as NSString).deletingLastPathComponent
            if parent == path || parent.isEmpty { return nil }
            path = parent
        }
    }
}
