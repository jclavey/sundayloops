import AppKit
import LoopCore
import SwiftUI

/// Shown at launch, with no project open: start a new one, or open one.
struct StartView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if let warning = model.gpuWarning ?? model.setupError {
                Banner(text: warning)
            }
            if let error = model.fileError {
                Banner(text: error) { model.fileError = nil }
            }
            HStack(alignment: .top, spacing: 0) {
                actions
                    .frame(width: 260)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Theme.panel)
                RecentList()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Theme.background)
        .sheet(isPresented: $model.showPresets) {
            PresetGallery()
        }
        .navigationTitle(AppInfo.name)
        .onAppear { model.refreshRecentProjects() }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 44, height: 44)
                Text(AppInfo.name).font(.title2.weight(.semibold))
            }
            .padding(.bottom, 14)
            StartButton(title: "New Project", detail: "⌘N", systemImage: "plus.rectangle") { model.newProject() }
            StartButton(title: "New from Preset…", detail: "⇧⌘N", systemImage: "square.grid.2x2") { model.showPresets = true }
            StartButton(title: "Open…", detail: "⌘O", systemImage: "folder") { model.openProject() }
        }
        .padding(24)
    }
}

private struct StartButton: View {
    let title: String
    let detail: String
    let systemImage: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Text(detail).foregroundStyle(.secondary).font(.callout)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.1 : 0.04)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The untitled project with changes (if any), then saved projects opened lately.
private struct RecentList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding([.horizontal, .top], 24)
                .padding(.bottom, 8)
            let untitled = model.untitledHasChanges
            if !untitled && model.recentProjects.isEmpty {
                Text("Projects you open or save will be listed here.")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        if untitled {
                            RecentRow(url: AppModel.untitledURL, title: "Untitled",
                                      detail: "Unsaved changes, kept from last time") { model.resumeUntitled() }
                        }
                        ForEach(model.recentProjects, id: \.self) { url in
                            RecentRow(url: url, title: url.deletingPathExtension().lastPathComponent,
                                      detail: url.deletingLastPathComponent().path
                                        .replacingOccurrences(of: NSHomeDirectory(), with: "~")) { model.open(url) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
        }
    }
}

private struct RecentRow: View {
    let url: URL
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Thumbnail(image: ProjectFile.thumbnailURL(forProjectAt: url).flatMap(NSImage.init(contentsOf:)))
                    .frame(width: 112)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(hovering ? 0.08 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(url.path)
    }
}
