import MapKit
import SwiftUI
import YeonsikShared

struct CardioWorkoutView: View {
    @EnvironmentObject private var strength: WorkoutStore
    @ObservedObject var tracker: CardioTracker
    var past = false
    @State private var selectedID: UUID?
    @State private var pastChoice: CardioChoice?

    var body: some View {
        Group {
            if !tracker.ready {
                VStack {
                    if let error = tracker.error {
                        Text(error)
                        Button("다시 불러오기") {
                            Task { await tracker.load(imported: strength.data?.importedCardio ?? [],
                                removed: strength.data?.removedImportedWorkouts ?? []) }
                        }
                    } else { ProgressView("유산소 기록 불러오는 중") }
                }
            } else if let id = selectedID, let record = tracker.records.history.first(where: { $0.id == id }) {
                CardioSummaryView(record: record, tracker: tracker)
            } else if !past, let active = tracker.records.active, let snapshot = active.snapshot {
                CardioLiveController(store: strength, id: active.id, snapshot: snapshot)
                    .id(active.id)
                    .onAppear { selectedID = active.id }
            } else {
                CardioSelectionController(recent: tracker.records.history.compactMap(\.activityID)) { type, environment in
                    if past {
                        pastChoice = CardioChoice(activity: type, environment: environment)
                    } else {
                        Task {
                            if await tracker.start(activity: type, environment: environment, strength: strength) {
                                selectedID = tracker.records.active?.id
                            }
                        }
                    }
                }
                .disabled(tracker.working)
            }
        }
        .navigationTitle(selectedID.flatMap { id in tracker.records.history.first { $0.id == id } } != nil
                         ? "유산소 요약" : (past ? "지난 유산소 등록" : tracker.records.active?.title ?? "유산소"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pastChoice) { choice in
            PastCardioForm(choice: choice, tracker: tracker) { id in selectedID = id; pastChoice = nil }
        }
        .alert("유산소 기록", isPresented: Binding(get: { tracker.ready && tracker.error != nil },
            set: { if !$0 { tracker.error = nil } })) {
                Button("확인") { tracker.error = nil }
            } message: { Text(tracker.error ?? "") }
    }
}

private struct CardioChoice: Identifiable {
    let id = UUID()
    let activity: CardioActivityType
    let environment: CardioEnvironment
}

private struct CardioSelectionController: UIViewControllerRepresentable {
    let recent: [String]
    let select: (CardioActivityType, CardioEnvironment) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        IosCardioHostKt.makeCardioStartViewController(recent: recent, onStart: select)
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private struct CardioLiveController: UIViewControllerRepresentable {
    let store: WorkoutStore
    let id: UUID
    let snapshot: CardioSessionSnapshot

    func makeCoordinator() -> Coordinator { Coordinator(store: store, id: id, snapshot: snapshot) }
    func makeUIViewController(context: Context) -> UIViewController {
        context.coordinator.host.controller(actions: context.coordinator)
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.host.update(next: snapshot)
    }

    @MainActor final class Coordinator: NSObject, IosCardioActions {
        let host: IosCardioSessionHost
        let store: WorkoutStore
        let id: UUID
        init(store: WorkoutStore, id: UUID, snapshot: CardioSessionSnapshot) {
            self.store = store; self.id = id; host = IosCardioSessionHost(initial: snapshot)
        }
        nonisolated func change(action: String, bpm: Int32, meters: Double, reply: IosCardioReply) {
            Task { @MainActor in
                let value = bpm > 0 ? Double(bpm) : nil
                let edit: CardioEdit
                switch action {
                case "pause": edit = .pause
                case "resume": edit = .resume
                case "finish": edit = .finish(value, meters.isFinite ? meters : nil)
                case "bpm": edit = .bpm(value)
                case "discard":
                    do { try await store.removeCardio(id: id, active: true); reply.finish(success: true) }
                    catch { store.cardio.error = error.localizedDescription; reply.finish(success: false) }
                    return
                default: reply.finish(success: false); return
                }
                let saved = await store.cardio.edit(id, edit)
                reply.finish(success: saved)
            }
        }
    }
}

private struct PastCardioForm: View {
    let choice: CardioChoice
    @ObservedObject var tracker: CardioTracker
    let onSave: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date().addingTimeInterval(-3600)
    @State private var minutes = ""
    @State private var distance = ""
    @State private var bpm = ""
    @State private var error: String?

    private var acceptsDistance: Bool { choice.activity.supportsManualDistance }

    var body: some View {
        NavigationStack {
            Form {
                Section(choice.activity.sessionLabel(environment: choice.environment)) {
                    DatePicker("시작 시각", selection: $start, in: ...Date())
                    TextField("운동 시간 (분)", text: $minutes).keyboardType(.numberPad)
                        .accessibilityIdentifier("past-cardio-minutes")
                    if acceptsDistance {
                        TextField("거리 km (선택)", text: $distance).keyboardType(.decimalPad)
                            .accessibilityIdentifier("past-cardio-distance")
                    }
                    TextField("평균 심박수 bpm (선택)", text: $bpm).keyboardType(.numberPad)
                        .accessibilityIdentifier("past-cardio-bpm")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("지난 유산소 등록")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() }.disabled(tracker.working) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { Task { await save() } }.disabled(tracker.working || minutes.isEmpty)
                        .accessibilityIdentifier("save-past-cardio")
                }
            }
        }
        .interactiveDismissDisabled(tracker.working)
    }

    private func save() async {
        do {
            let input = try IosCardioHostKt.validateCardioPast(durationMinutes: minutes,
                distanceKm: acceptsDistance ? distance : "", heartRate: bpm)
            let end = start.addingTimeInterval(Double(input.minutes) * 60)
            guard end <= Date() else { throw CardioError("종료 시각이 현재보다 늦을 수 없습니다.") }
            let log = CardioLog(id: choice.id, activityID: choice.activity.id, environmentID: choice.environment.id,
                title: choice.activity.sessionLabel(environment: choice.environment), startedAt: start, finishedAt: end,
                status: "completed", durationMillis: Int64(input.minutes) * 60000,
                manualMeters: input.meters?.doubleValue, averageBpm: input.bpm?.doubleValue,
                reportedMeters: input.meters?.doubleValue)
            if await tracker.savePast(log) { onSave(log.id) } else { error = tracker.error }
        } catch { self.error = error.localizedDescription }
    }
}

enum WorkoutHistoryRecord: Identifiable {
    case strength(LoggedWorkout)
    case cardio(CardioLog)

    var id: String {
        switch self {
        case .strength(let row): return "strength-" + row.id.uuidString
        case .cardio(let row): return "cardio-" + row.id.uuidString
        }
    }
    var title: String {
        switch self {
        case .strength(let row): return row.title
        case .cardio(let row): return row.title
        }
    }
    private var reportedDay: String? {
        switch self {
        case .strength(let row): return row.importSource?.day ?? row.manualDay
        case .cardio(let row): return row.sourceDate
        }
    }
    private var started: Date {
        switch self {
        case .strength(let row): return row.startedAt
        case .cardio(let row): return row.startedAt
        }
    }

    static func ordered(strength: [LoggedWorkout], cardio: [CardioLog], on date: Date?) -> [Self] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let selected = date.map { formatter.string(from: $0) }
        return (strength.map(Self.strength) + cardio.map(Self.cardio)).compactMap { item -> (String, Self)? in
            let day = item.reportedDay ?? formatter.string(from: item.started)
            return selected == nil || selected == day ? (day, item) : nil
        }.sorted { first, second in
            if first.0 != second.0 { return first.0 > second.0 }
            if first.1.started != second.1.started { return first.1.started > second.1.started }
            return first.1.id < second.1.id
        }.map { $0.1 }
    }
}

struct CardioSummaryView: View {
    let record: CardioLog
    let tracker: CardioTracker
    @State private var segments: [[CardioMapPoint]] = []
    @State private var routeError: String?

    var body: some View {
        List {
            Section(record.title) {
                if let sourceDate = record.sourceDate { LabeledContent("운동 날짜", value: sourceDate) }
                if record.knownStartTime != false { LabeledContent("시작 시각", value: record.startedAt.formatted()) }
                if let finished = record.finishedAt { LabeledContent("완료 시각", value: finished.formatted()) }
                LabeledContent("시간", value: record.durationMillis.map {
                    CardioDisplay.shared.formatElapsed(seconds: Int32(clamping: $0 / 1000)) } ?? "미측정")
                LabeledContent("평균 심박수", value: record.averageBpm.map {
                    $0.formatted() + " bpm" } ?? "미측정")
                if record.canEnterDistance || record.usesGPS || record.recordedMeters != nil {
                    LabeledContent("거리", value: record.recordedMeters.map {
                        CardioDisplay.shared.formatDistanceKilometers(meters: $0) + " km" } ?? "미측정")
                    if let meters = record.recordedMeters, let duration = record.durationMillis {
                        LabeledContent("평균 페이스", value: CardioDisplay.shared.paceLabel(seconds: Int32(clamping: duration / 1000), meters: meters))
                        LabeledContent("평균 속도", value: CardioDisplay.shared.speedLabel(seconds: Int32(clamping: duration / 1000), meters: meters))
                    }
                }
            }
            if record.usesGPS || record.pointCount > 0 {
                Section("GPS 경로") {
                    if let routeError { Text(routeError) }
                    else if segments.contains(where: { $0.count >= 2 }) {
                        CardioRouteMap(segments: segments).frame(height: 240)
                        Text("수락된 GPS 지점 \(record.pointCount)개")
                    } else { Text("표시할 GPS 경로가 없습니다.") }
                }
            }
        }
        .navigationTitle("유산소 요약")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: record.id) {
            guard record.pointCount > 0 else { return }
            do { segments = try await tracker.route(record) }
            catch { routeError = error.localizedDescription }
        }
    }
}

private struct CardioRouteMap: UIViewRepresentable {
    let segments: [[CardioMapPoint]]
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        let lines = segments.filter { $0.count >= 2 }.map { segment -> MKPolyline in
            let points = segment.map(\.position)
            return MKPolyline(coordinates: points, count: points.count)
        }
        map.addOverlays(lines)
        let bounds = lines.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        if !bounds.isNull {
            map.setVisibleMapRect(bounds, edgePadding: UIEdgeInsets(top: 22, left: 22, bottom: 22, right: 22), animated: false)
        }
        return map
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func updateUIView(_ view: MKMapView, context: Context) {}
    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let renderer = MKPolylineRenderer(overlay: overlay)
            renderer.strokeColor = .systemBlue
            renderer.lineWidth = 4
            return renderer
        }
    }
}
