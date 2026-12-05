import Foundation
import Testing
@testable import CmTrace

struct FolderAccessStoreTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "FolderAccessStoreTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        return dir
    }

    @Test func keyIsStandardizedPath() {
        let a = URL(fileURLWithPath: "/tmp/x/../x/logs")
        let b = URL(fileURLWithPath: "/tmp/x/logs/")
        #expect(FolderAccessStore.key(for: a) == FolderAccessStore.key(for: b))
    }

    @Test func nothingStoredResolvesToNil() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FolderAccessStore(defaults: defaults)
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!store.hasBookmark(covering: dir))
        #expect(store.resolvedFolder(covering: dir) == nil)
    }

    @Test func rememberedFolderResolvesForItselfAndSubfolders() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FolderAccessStore(defaults: defaults)
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try store.remember(dir)
        #expect(store.hasBookmark(covering: dir))
        #expect(store.hasBookmark(covering: dir.appendingPathComponent("sub")))
        let resolved = store.resolvedFolder(covering: dir.appendingPathComponent("sub"))
        #expect(resolved?.resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path)

        store.forget(dir)
        #expect(!store.hasBookmark(covering: dir))
    }

    @Test func unresolvableBookmarkIsRemoved() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FolderAccessStore(defaults: defaults)
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        defaults.set(Data([1, 2, 3]), forKey: "FolderBookmark:" + FolderAccessStore.key(for: dir))
        #expect(store.resolvedFolder(covering: dir) == nil)
        #expect(!store.hasBookmark(covering: dir))
    }
}
