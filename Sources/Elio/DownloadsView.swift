import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DownloadsButton: View {
    @Environment(Store.self) private var store
    var inSidebar = false

    var body: some View {
        @Bindable var store = store
        let downloads = store.downloads
        let button = Button { store.toggleDownloads() } label: {
            ZStack {
                if let progress = downloads.overallProgress {
                    Circle()
                        .stroke(.quaternary, lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: max(0.04, progress))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.3), value: progress)
                }
                if downloads.isRunning {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                } else {
                    GlyphIcon(glyph: .download)
                }
            }
            .frame(width: 18, height: 18)
            .frame(width: inSidebar ? 36 : nil, height: inSidebar ? 36 : nil)
            .background { if inSidebar { SidebarGlass(shape: .circle) } }
            .contentShape(.rect)
        }
        Group {
            if inSidebar {
                button.buttonStyle(.plain)
            } else {
                button.buttonStyle(IconButtonStyle(width: 30, height: 28))
            }
        }
        .help("Téléchargements (⇧⌘J)")
        .popover(isPresented: $store.downloadsOpen, arrowEdge: inSidebar ? .bottom : .top) {
            DownloadsList(downloads: downloads)
        }
    }
}

struct DownloadsList: View {
    let downloads: DownloadManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Téléchargements")
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
            if downloads.items.isEmpty {
                Text("Aucun téléchargement")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(downloads.items) { item in
                            DownloadRow(item: item, progress: downloads.progress[item.id])
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
                .padding(.top, 6)
            HStack {
                Button("Ouvrir le dossier Téléchargements") { NSWorkspace.shared.open(downloads.folder) }
                Spacer()
                Button("Effacer la liste") { downloads.clear() }
                    .disabled(!downloads.items.contains { $0.state != .running })
            }
            .buttonStyle(.link)
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 340)
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let progress: Double?
    @State private var hover = false

    private var exists: Bool { FileManager.default.fileExists(atPath: item.file.path) }

    private var detail: String {
        switch item.state {
        case .running: return "\(Int((progress ?? 0) * 100)) %"
        case .failed: return "Échec"
        case .done:
            guard exists else { return "Introuvable" }
            let size = (try? item.file.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }
            let date = item.date.formatted(.relative(presentation: .named))
            return size.map { "\(ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)) · \(date)" } ?? date
        }
    }

    var body: some View {
        let usable = item.state == .done && exists
        HStack(spacing: 10) {
            Image(nsImage: usable ? NSWorkspace.shared.icon(forFile: item.file.path)
                  : NSWorkspace.shared.icon(for: UTType(filenameExtension: item.file.pathExtension) ?? .data))
                .resizable()
                .frame(width: 28, height: 28)
                .opacity(usable ? 1 : 0.4)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.state == .running {
                    ProgressView(value: progress ?? 0)
                        .controlSize(.small)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(item.state == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 0)
            if usable {
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.file]) } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(IconButtonStyle(width: 26, height: 24))
                .help("Afficher dans le Finder")
            }
        }
        .foregroundStyle(usable || item.state == .running ? .primary : .secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover && usable ? Color.primary.opacity(0.07) : .clear))
        .contentShape(.rect)
        .onHover { hover = $0 }
        .onTapGesture { if usable { NSWorkspace.shared.open(item.file) } }
        .help(usable ? "Ouvrir" : "")
    }
}
