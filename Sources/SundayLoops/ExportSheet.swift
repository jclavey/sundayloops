import LoopCore
import SwiftUI

struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        let state = model.export
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.title2.weight(.semibold))

            Form {
                Picker("Resolution", selection: $model.project.export.resolution) {
                    ForEach(ExportSettings.Resolution.allCases, id: \.self) { r in
                        Text("\(r.size.width)×\(r.size.height)").tag(r)
                    }
                }
                Picker("Frame rate", selection: $model.project.export.fps) {
                    ForEach(ExportSettings.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("Quality", selection: $model.project.export.quality) {
                    ForEach(ExportSettings.Quality.allCases, id: \.self) { q in
                        Text(q.label).tag(q)
                    }
                }
                LabeledContent("Result") {
                    Text(String(format: "H.264 mp4, %.1fs (%d frames), %.0f Mbps, %@",
                                model.timing.duration, model.timing.frameCount,
                                Double(model.project.export.bitrate) / 1_000_000, model.sizeEstimate))
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(state.isBusy)

            if state.phase != .idle {
                VStack(alignment: .leading, spacing: 6) {
                    if state.isBusy {
                        ProgressView(value: state.progress)
                        Text(state.phase == .checking ? "Checking the file…" : (state.timeRemaining ?? "Exporting…"))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(state.message)
                        if let report = state.report {
                            Text(report.summary)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        if let url = state.url, state.phase == .done {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                if state.isBusy {
                    Button("Cancel") { state.cancel.set() }
                } else {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Export…") { model.chooseDestinationAndExport() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.gold)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
