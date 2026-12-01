import SwiftUI

struct LogViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logText: String = ""
    @State private var showingPrev = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Session", selection: $showingPrev) {
                    Text("Latest Log").tag(false)
                    Text("Previous Log").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                ScrollView([.vertical, .horizontal]) {
                    Text(logText.isEmpty ? "No engine log recorded yet." : logText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
            .navigationTitle("Engine Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    let url = showingPrev ? GamePaths.prevLogFile : GamePaths.logFile
                    if FileManager.default.fileExists(atPath: url.path) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
            .onAppear { reload() }
            .onChange(of: showingPrev) { _, _ in reload() }
        }
    }

    private func reload() {
        let url = showingPrev ? GamePaths.prevLogFile : GamePaths.logFile
        if let data = try? Data(contentsOf: url) {
            let maxBytes = 128 * 1024
            let slice = data.count > maxBytes ? data.suffix(maxBytes) : data
            logText = String(decoding: slice, as: UTF8.self)
        } else {
            logText = ""
        }
    }
}
