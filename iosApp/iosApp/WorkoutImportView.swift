import SwiftUI
import UniformTypeIdentifiers

struct WorkoutImportView: View {
    @EnvironmentObject private var store: WorkoutStore
    @State private var choosing = false
    @State private var reading = false
    @State private var batch: WorkoutImportBatch?
    @State private var preview: WorkoutImportCount?
    @State private var result: String?
    @State private var error: String?

    var body: some View {
        if #available(iOS 17.0, *) {
            importForm.fileDialogDefaultDirectory(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        } else {
            importForm
        }
    }

    private var importForm: some View {
        List {
            Section("Android에서 내보내기") {
                Text("Android 설정에서 로컬 백업을 내보낸 뒤 iPhone의 파일 앱으로 옮겨 주세요. 로컬 백업에는 운동 전송 JSON에 없는 루틴과 유산소 경로도 들어 있습니다.")
                Text("같은 운동은 한 번만 추가합니다. 로컬 백업에 더 자세한 기록이 있으면 빠진 항목을 보완합니다.")
            }
            Button("JSON 파일 선택") { choosing = true }.disabled(reading || store.isWorking)
                .accessibilityIdentifier("pick-workout-file")
            if reading { ProgressView("운동 기록을 읽는 중") }
            if let batch, let preview {
                Section("가져올 기록") {
                    Text(preview.description)
                    Button("가져오기") {
                        Task {
                            do {
                                let imported = try await store.importWorkouts(batch)
                                result = imported.description + (imported.cardioChanged && !store.cardio.ready
                                    ? "\n파일에 저장했습니다. 유산소 화면에서 다시 불러오기를 눌러 기록을 표시하세요." : "")
                                self.batch = nil
                                self.preview = nil
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(store.isWorking)
                    .accessibilityIdentifier("confirm-workout-import")
                }
            }
            if let result {
                Section("가져오기 결과") { Text(result).accessibilityIdentifier("import-result") }
            }
        }
        .navigationTitle("Android 운동 가져오기")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json, .plainText]) { picked in
            do { read(try picked.get()) }
            catch let failure as CocoaError where failure.code == .userCancelled { }
            catch { self.error = error.localizedDescription }
        }
        .workoutError($error)
    }

    private func read(_ url: URL) {
        batch = nil
        preview = nil
        result = nil
        reading = true
        Task {
            defer { reading = false }
            do {
                let candidate = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    let raw = try handle.read(upToCount: AndroidWorkoutImport.maxBytes + 1) ?? Data()
                    return try AndroidWorkoutImport.read(raw)
                }.value
                preview = try store.preview(candidate)
                batch = candidate
            } catch { self.error = error.localizedDescription }
        }
    }
}
