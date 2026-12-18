import SDWebImageSwiftUI
import SwiftUI

struct OfflineMediaSection: View {
    @State private var artworkBytes: Int64?
    @State private var imageCacheBytes: Int64?
    @State private var readError: String?
    @State private var clearing = false

    var body: some View {
        Section("Settings.offline-data.media") {
            NavigationLink {
                CardCollectionsView()
            } label: {
                LabeledContent("Settings.offline-data.media.artwork") {
                    Text(size(artworkBytes))
                }
            }
            .accessibilityHint("Settings.offline-data.media.collections")

            LabeledContent("Settings.offline-data.media.cache") {
                Text(size(imageCacheBytes))
            }
            Button("Settings.offline-data.media.clear-cache", role: .destructive) {
                clearing = true
                Task {
                    SDImageCache.shared.clearMemory()
                    await withCheckedContinuation { continuation in
                        SDImageCache.shared.clearDisk { continuation.resume() }
                    }
                    await refresh()
                    clearing = false
                }
            }
            .disabled(clearing || (imageCacheBytes ?? 0) == 0)
            if let readError { Text(verbatim: readError).foregroundStyle(.secondary) }
        }
        .task { await refresh() }
    }

    private func size(_ bytes: Int64?) -> String {
        bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
    }

    private func refresh() async {
        imageCacheBytes = await withCheckedContinuation { continuation in
            SDImageCache.shared.calculateSize { _, bytes in
                continuation.resume(returning: Int64(bytes))
            }
        }
        do {
            artworkBytes = try await Task.detached(priority: .utility) {
                let images = CardCollectionStore.directory.appending(path: "Images", directoryHint: .isDirectory)
                do { return try AdvancedCacheFiles.size(of: images) }
                catch CocoaError.fileReadNoSuchFile { return 0 }
            }.value
            readError = nil
        } catch {
            artworkBytes = nil
            readError = error.localizedDescription
        }
    }
}
