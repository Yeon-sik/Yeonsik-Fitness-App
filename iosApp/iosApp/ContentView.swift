import SwiftUI
import UIKit
import YeonsikShared

struct ContentView: View {
    @EnvironmentObject private var store: WorkoutStore
    @AppStorage(IosDisplaySettings.shared.themeKey) private var themeID = DisplayTheme.dark.id

    var body: some View {
        Group {
            if store.data != nil {
                WorkoutTabs().environmentObject(store.cardio)
            } else if let error = store.loadError {
                VStack(spacing: 16) {
                    Text(error)
                    Button("다시 불러오기") { Task { await store.load() } }
                }
                .padding()
            } else {
                ProgressView("운동 기록 불러오는 중")
            }
        }
        .task { await store.load() }
        .preferredColorScheme(colorScheme)
    }

    private var colorScheme: ColorScheme? {
        let theme = DisplayPreferences.shared.theme(stored: themeID)
        if theme == .system { return nil }
        return theme == .dark ? .dark : .light
    }
}

private struct WorkoutTabs: View {
    private enum Route: Hashable {
        case strength, routine(UUID), active, summary(UUID), completedExercise(UUID, UUID)
        case cardio
    }

    @EnvironmentObject private var store: WorkoutStore
    @EnvironmentObject private var cardio: CardioTracker
    @State private var tab = ProductTab.home
    @State private var path: [Route] = []
    @State private var recordsPath: [UUID] = []
    @State private var rootVisits: [String: Int] = [:]
    @State private var creatingRoutine = false
    @State private var enteringPastWorkout = false
    @State private var strengthError: String?
    @State private var homeWeight = false
    @State private var fitnessWeight = false

    var body: some View {
        let hideTabs = tab == .fitness && path.last.map { $0 != .strength } == true
        NativeProductTabs(selected: tab, barHidden: hideTabs, icon: icon, select: select) { destination in
            root(destination)
                .id(rootVisits[destination.id, default: 0])
                .environmentObject(store)
                .environmentObject(cardio)
        }
        .ignoresSafeArea()
    }

    private func select(_ destination: ProductTab) {
        let inChild = (tab == .fitness && !path.isEmpty) || (tab == .records && !recordsPath.isEmpty)
        if destination.needsRootChange(currentRoot: inChild ? nil : tab) {
            if destination == .fitness { path = [] }
            if destination == .records { recordsPath = [] }
        }
        rootVisits[destination.id, default: 0] += 1
        tab = destination
    }

    private func icon(_ destination: ProductTab) -> String {
        if destination == .home { return "house" }
        if destination == .fitness { return "dumbbell" }
        if destination == .records { return "calendar" }
        return "gearshape"
    }

    @ViewBuilder private func root(_ destination: ProductTab) -> some View {
        if destination == .home {
            NavigationStack {
                List {
                    if let active = store.data?.inProgress {
                        Button {
                            select(.fitness)
                            path = [.active]
                        } label: { LabeledContent("진행 중 운동 계속", value: active.title) }
                    }
                    Button("무산소") {
                        select(.fitness)
                        path = [.strength]
                    }
                    Button(cardio.records.active == nil ? "유산소" : "유산소 운동 계속") {
                        select(.fitness)
                        path = [.cardio]
                    }
                    Button("체중") { homeWeight = true }
                }
                .navigationTitle(destination.label)
                .sheet(isPresented: $homeWeight) { BodyView(openToday: true) { homeWeight = false } }
            }
        } else if destination == .fitness {
            NavigationStack(path: $path) {
                List {
                    if let active = store.data?.inProgress {
                        Section("진행 중") {
                            NavigationLink(value: Route.active) {
                                LabeledContent(active.title, value: "\(active.setCount)세트")
                            }
                            .accessibilityIdentifier("resume-workout")
                        }
                    }

                    Section("운동 기록") {
                        NavigationLink("무산소 운동", value: Route.strength)
                        NavigationLink(cardio.records.active == nil ? "유산소 운동" : "유산소 운동 계속", value: Route.cardio)
                            .accessibilityIdentifier("fitness-cardio")
                    }
                    Section("생활 기록") {
                        Button("체중 기록") { fitnessWeight = true }
                    }
                }
                .navigationTitle(destination.label)
                .sheet(isPresented: $fitnessWeight) { BodyView(openToday: true) { fitnessWeight = false } }
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .strength:
                        strengthRoutines
                    case .cardio:
                        CardioWorkoutView(tracker: cardio)
                    case .routine(let id):
                        RoutineView(routineID: id) { path = [.strength, .active] }
                    case .active:
                        ActiveWorkoutView { completedID in
                            if let id = completedID {
                                path = Array(path.dropLast()) + [.summary(id)]
                            } else {
                                path = []
                            }
                        }
                    case .summary(let id):
                        if let workout = store.data?.history.first(where: { $0.id == id }) {
                            WorkoutCompletionSummaryView(workout: workout,
                                onExercise: { path.append(.completedExercise(id, $0)) },
                                onRecords: { select(.records) })
                        }
                    case .completedExercise(let workoutID, let exerciseID):
                        if let workout = store.data?.history.first(where: { $0.id == workoutID }) {
                            WorkoutHistoryDetail(workout: workout, exerciseID: exerciseID)
                        }
                    }
                }
            }
        } else if destination == .records {
            NavigationStack(path: $recordsPath) {
                WorkoutHistoryView(cardio: cardio, openCardio: {
                    select(.fitness)
                    path = [.cardio]
                }) {
                    select(.fitness)
                    path = [.strength, .active]
                }
                    .navigationDestination(for: UUID.self) { id in
                        if let workout = store.data?.history.first(where: { $0.id == id }) {
                            WorkoutHistoryDetail(workout: workout)
                        }
                    }
            }
        } else {
            NavigationStack {
                DisplaySettingsView().navigationTitle(destination.label)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            NavigationLink("운동 가져오기") { WorkoutImportView() }
                        }
                    }
            }
        }
    }

    private var strengthRoutines: some View {
        List {
            Button("루틴 없이 운동 시작") {
                if cardio.records.active != nil { path.append(.cardio); return }
                if store.data?.inProgress != nil { path.append(.active); return }
                Task {
                    do { try await store.startWorkout(routineID: nil); path.append(.active) }
                    catch { strengthError = error.localizedDescription }
                }
            }
            .accessibilityIdentifier("start-free-workout")
            .disabled(store.isWorking)
            Section("내 루틴") {
                let routines = store.data?.routines ?? []
                if routines.isEmpty {
                    Text("더하기 버튼으로 첫 루틴을 만들어 보세요.").foregroundStyle(.secondary)
                }
                ForEach(routines) { routine in
                    NavigationLink(value: Route.routine(routine.id)) {
                        LabeledContent(routine.name, value: "\(routine.exercises.count)개 종목")
                    }
                    .accessibilityIdentifier("routine-\(routine.name)")
                }
            }
            Button("지난 운동 수동 등록") {
                if cardio.records.active != nil { path.append(.cardio) }
                else if store.data?.inProgress != nil { path.append(.active) }
                else { enteringPastWorkout = true }
            }
        }
        .navigationTitle("무산소 운동")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { creatingRoutine = true } label: { Label("루틴 만들기", systemImage: "plus") }
                    .accessibilityIdentifier("create-routine")
            }
        }
        .sheet(isPresented: $creatingRoutine) { RoutineEditor(routine: nil) }
        .sheet(isPresented: $enteringPastWorkout) {
            PastStrengthEntry {
                enteringPastWorkout = false
                path.append(.active)
            }
        }
        .workoutError($strengthError)
    }
}

/// The tab controller owns the bar even when a nested workout screen hosts UIKit or Compose.
private struct NativeProductTabs<Page: View>: UIViewControllerRepresentable {
    let selected: ProductTab
    let barHidden: Bool
    let icon: (ProductTab) -> String
    let select: (ProductTab) -> Void
    let page: (ProductTab) -> Page

    func makeCoordinator() -> Coordinator { Coordinator(select: select) }

    func makeUIViewController(context: Context) -> UITabBarController {
        let controller = UITabBarController()
        controller.viewControllers = ProductTab.companion.ordered.enumerated().map { index, tab in
            let host = UIHostingController(rootView: page(tab))
            host.tabBarItem = UITabBarItem(title: tab.label, image: UIImage(systemName: icon(tab)), tag: index)
            return host
        }
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UITabBarController, context: Context) {
        context.coordinator.select = select
        let tabs = ProductTab.companion.ordered
        for (tab, child) in zip(tabs, controller.viewControllers ?? []) {
            (child as? UIHostingController<Page>)?.rootView = page(tab)
        }
        if let index = tabs.firstIndex(of: selected), controller.selectedIndex != index {
            controller.selectedIndex = index
        }
        if #available(iOS 18, *) {
            if controller.isTabBarHidden != barHidden { controller.setTabBarHidden(barHidden, animated: false) }
        } else if controller.tabBar.isHidden != barHidden {
            controller.tabBar.isHidden = barHidden
            controller.view.setNeedsLayout()
        }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var select: (ProductTab) -> Void
        init(select: @escaping (ProductTab) -> Void) { self.select = select }

        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            guard let index = tabBarController.viewControllers?.firstIndex(of: viewController) else { return }
            select(ProductTab.companion.ordered[index])
        }
    }
}

private struct RoutineView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: WorkoutStore
    @State private var addingExercises = false
    @State private var showingActions = false
    @State private var editing = false
    @State private var renaming = false
    @State private var deleting = false
    @State private var error: String?
    let routineID: UUID
    let openWorkout: () -> Void

    var body: some View {
        if let routine = store.data?.routines.first(where: { $0.id == routineID }) {
            routineList(routine)
        }
    }

    private func routineList(_ routine: WorkoutRoutine) -> some View {
        List {
            Section("종목") {
                ForEach(routine.exercises) { row in
                    NavigationLink {
                        RoutineExerciseRecords(exercise: row)
                    } label: { Text(row.displayName) }
                }
                Button("종목 추가") { addingExercises = true }
                    .accessibilityIdentifier("add-catalog-exercise")
            }
            Section {
                if store.data?.inProgress != nil {
                    Button("진행 중 운동 계속", action: openWorkout)
                } else {
                    Button("운동 시작", action: start)
                        .accessibilityIdentifier("start-workout")
                }
            }
        }
        .navigationTitle(routine.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("더보기") { showingActions = true }
                    .accessibilityIdentifier("routine-management")
                    .disabled(store.isWorking || renaming)
                    .confirmationDialog("루틴 관리", isPresented: $showingActions) {
                        Button("이름 변경") { renaming = true }
                        Button("종목 편집") { editing = true }
                        Button("복사") {
                            Task {
                                do { try await store.copyRoutine(routine.id); dismiss() }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                        Button("삭제", role: .destructive) { deleting = true }
                        Button("취소", role: .cancel) {}
                    }
            }
        }
        .sheet(isPresented: $addingExercises) {
            NavigationStack {
                RoutineCatalogController(onSaved: { addingExercises = false }) { ids in
                    try await store.appendCatalogExercises(to: routine.id, ids: ids)
                }
                    .navigationTitle("종목 추가")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("닫기") { addingExercises = false }.disabled(store.isWorking)
                        }
                    }
                    .interactiveDismissDisabled(store.isWorking)
            }
        }
        .sheet(isPresented: $editing) { RoutineEditor(routine: routine) }
        .alert("루틴을 삭제할까요?", isPresented: $deleting) {
            Button("취소", role: .cancel) {}
            Button("루틴 삭제", role: .destructive) {
                Task {
                    do { try await store.deleteRoutine(routine.id); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
            }
        } message: { Text("이미 저장된 운동 기록은 유지됩니다.") }
        .overlay {
            if renaming {
                RoutineRenameController(routine: routine, store: store, onDismiss: { renaming = false })
            }
        }
        .workoutError($error)
    }

    private func start() {
        Task {
            do {
                try await store.startWorkout(routineID: routineID)
                openWorkout()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct RoutineCatalogController: UIViewControllerRepresentable {
    var singleSelection = false
    var allowed: (OrdinaryExerciseCatalog.Entry) -> Bool = { _ in true }
    let onSaved: () -> Void
    let save: ([String]) async throws -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        let choices = OrdinaryExerciseCatalog.entries.filter(allowed).map {
            CatalogChoice(id: $0.metadata.id, name: $0.name, displayName: $0.name, englishName: $0.searchText)
        }
        return IosCatalogPickerKt.makeCatalogPickerViewController(catalog: choices, singleSelection: singleSelection,
                                                                  onSaved: onSaved) { ids, reply in
            Task { @MainActor in
                do {
                    try await save(ids)
                    reply.finish(error: nil)
                } catch { reply.finish(error: error.localizedDescription) }
            }
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private struct RoutineRenameController: UIViewControllerRepresentable {
    let routine: WorkoutRoutine
    let store: WorkoutStore
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        IosRoutineRenameKt.makeRoutineRenameViewController(routineId: routine.id.uuidString, name: routine.name,
            onDismiss: onDismiss, onSave: { name, reply in
                Task { @MainActor in
                    do {
                        try await store.renameRoutine(id: routine.id, name: name)
                        reply.finish(error: nil)
                    } catch { reply.finish(error: error.localizedDescription) }
                }
            })
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

private struct RoutineEditor: View {
    @EnvironmentObject private var store: WorkoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkoutRoutine
    @State private var catalogOpen = false
    @State private var manualOpen = false
    @State private var error: String?
    let routine: WorkoutRoutine?

    init(routine: WorkoutRoutine?) {
        self.routine = routine
        _draft = State(initialValue: routine ?? WorkoutRoutine(name: "", exercises: [RoutineExercise(name: "")]))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error { Text(error).foregroundStyle(.red) }
                if routine == nil {
                    Section("루틴") {
                        TextField("루틴 이름", text: $draft.name)
                            .accessibilityIdentifier("routine-name")
                    }
                }
                Section("종목") {
                    ForEach($draft.exercises) { $exercise in
                        TextField("종목 이름", text: $exercise.name)
                            .accessibilityIdentifier("exercise-name")
                    }
                    .onDelete { draft.exercises.remove(atOffsets: $0) }
                    .onMove { draft.exercises.move(fromOffsets: $0, toOffset: $1) }
                    Button("카탈로그에서 선택") { catalogOpen = true }
                    Button("부위·장비를 지정해 직접 추가") { manualOpen = true }
                    Button {
                        draft.exercises.append(RoutineExercise(name: ""))
                    } label: {
                        Label("종목 추가", systemImage: "plus")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(routine == nil ? "루틴 만들기" : "종목 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    if draft.exercises.count > 1 { EditButton() }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }.disabled(store.isWorking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", action: save)
                        .disabled(store.isWorking)
                        .accessibilityIdentifier("save-routine")
                }
            }
        }
        .interactiveDismissDisabled(store.isWorking)
        .sheet(isPresented: $catalogOpen) {
            CatalogSheet(onClose: { catalogOpen = false }) {
                RoutineCatalogController(onSaved: { catalogOpen = false }) { ids in
                    let rows = try RoutineExercise.selected(ids)
                    draft.exercises.removeAll { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    draft.exercises.append(contentsOf: rows)
                }
            }
        }
        .sheet(isPresented: $manualOpen) {
            ManualStrengthEntry { row in
                draft.exercises.removeAll { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                draft.exercises.append(row)
            }
        }
    }

    private func save() {
        Task {
            do {
                if let routine {
                    try await store.updateRoutineExercises(id: routine.id, exercises: draft.exercises)
                } else {
                    var newRoutine = draft
                    newRoutine.exercises.removeAll { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    try await store.saveRoutine(newRoutine)
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ActiveWorkoutView: View {
    @EnvironmentObject private var store: WorkoutStore
    @StateObject private var editors = ExerciseEditorSessions()
    @State private var confirmingDiscard = false
    @State private var catalogTask: SessionCatalogTask?
    @State private var manualEntry = false
    @State private var openedExerciseID: UUID?
    @State private var removing: LoggedExercise?
    @State private var error: String?
    let leaveWorkout: (UUID?) -> Void

    var body: some View {
        if let workout = store.data?.inProgress {
            exerciseList(workout)
        }
    }

    private func exerciseList(_ workout: LoggedWorkout) -> some View {
        List {
            WorkoutRestBanner(workoutID: workout.id)
            ForEach(workout.exercises) { exercise in
                Button { openedExerciseID = exercise.id } label: {
                    LabeledContent(exercise.name) {
                        Text("\(exercise.sets.filter(\.isCompleted).count)/\(exercise.sets.count)세트")
                    }
                }
                .accessibilityIdentifier("exercise-\(exercise.name)")
                .swipeActions {
                    Button("삭제", role: .destructive) { removing = exercise }
                    Button("교체") { catalogTask = .replace(exercise.id) }
                }
            }
            Section("운동 종목") {
                Button("종목 추가") { catalogTask = .add }
                Button("운동 직접 입력") { manualEntry = true }
            }
            WorkoutSessionNote(workoutID: workout.id)
            Section {
                Button("진행 중 운동 삭제", role: .destructive) { confirmingDiscard = true }
                    .disabled(store.isWorking)
            }
        }
        .navigationTitle(workout.title)
        .navigationDestination(isPresented: Binding(get: { openedExerciseID != nil }, set: { if !$0 { openedExerciseID = nil } })) {
            if let openedExerciseID {
                ActiveExerciseDestination(workoutID: workout.id, exerciseID: openedExerciseID, editors: editors)
            }
        }
        .sheet(item: $catalogTask) { task in
            CatalogSheet(onClose: { catalogTask = nil }) {
                RoutineCatalogController(singleSelection: task.target != nil, allowed: { entry in
                    let choice = RoutineExercise(name: entry.name, catalog: entry.metadata)
                    return !workout.exercises.contains { $0.id != task.target && $0.matches(choice) }
                }, onSaved: { catalogTask = nil }) { ids in
                    let rows = try RoutineExercise.selected(ids)
                    if let id = task.target, let row = rows.first {
                        try await store.replaceExercise(id, in: workout.id, with: row)
                    } else { try await store.addExercises(rows, to: workout.id) }
                }
            }
        }
        .sheet(isPresented: $manualEntry) {
            ManualStrengthEntry { row in try await store.addExercises([row], to: workout.id) }
        }
        .alert("이 종목을 삭제할까요?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { row in
            Button("취소", role: .cancel) {}
            Button("삭제", role: .destructive) {
                Task {
                    do { try await store.removeExercise(row.id, from: workout.id) }
                    catch { self.error = error.localizedDescription }
                }
            }
        } message: { _ in Text("이 종목의 세트 기록도 현재 세션에서 함께 삭제됩니다.") }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("운동 완료") { endWorkout(id: workout.id, completed: true) }
                    .disabled(store.isWorking || workout.setCount == 0)
                    .accessibilityIdentifier("finish-workout")
            }
        }
        .confirmationDialog("진행 중 운동을 삭제할까요?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("운동 삭제", role: .destructive) { endWorkout(id: workout.id, completed: false) }
        } message: {
            Text("이 운동에서 저장한 세트가 삭제됩니다.")
        }
        .workoutError($error)
    }

    private func endWorkout(id: UUID, completed: Bool) {
        Task {
            do {
                if completed {
                    try await store.finishWorkout(id: id)
                } else {
                    try await store.discardWorkout(id: id)
                }
                leaveWorkout(completed ? id : nil)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private final class ExerciseEditorSessions: ObservableObject {
    private var editors: [UUID: IosSetEditorHost] = [:]

    func host(for id: UUID) -> IosSetEditorHost {
        if let existing = editors[id] { return existing }
        let editor = IosSetEditorHost(decimalSeparator: Locale.current.decimalSeparator ?? ".")
        editors[id] = editor
        return editor
    }
}

/// A group advances inside the visible editor; Back always returns to the session's exercise list.
private struct ActiveExerciseDestination: View {
    @EnvironmentObject private var store: WorkoutStore
    @State private var exerciseID: UUID
    @State private var showingOptions = false
    let workoutID: UUID
    let editors: ExerciseEditorSessions

    init(workoutID: UUID, exerciseID: UUID, editors: ExerciseEditorSessions) {
        self.workoutID = workoutID
        self.editors = editors
        _exerciseID = State(initialValue: exerciseID)
    }

    var body: some View {
        Group {
            if let workout = store.data?.inProgress, workout.id == workoutID,
               let exercise = workout.exercises.first(where: { $0.id == exerciseID }) {
                ExerciseSetEditor(workoutID: workoutID, exerciseID: exerciseID, host: editors.host(for: exerciseID))
                    .id(exerciseID)
                    .navigationTitle(exercise.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .safeAreaInset(edge: .bottom) { WorkoutRestBanner(workoutID: workoutID) }
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button("운동 설정") { showingOptions = true }
                        }
                    }
                    .sheet(isPresented: $showingOptions) {
                        WorkoutExerciseOptions(workoutID: workoutID, exerciseID: exerciseID)
                    }
            }
        }
        .onChange(of: store.latestSetAdvance) { event in
            if let event, event.workoutID == workoutID, event.fromExerciseID == exerciseID {
                exerciseID = event.toExerciseID
            }
        }
    }
}

private struct ExerciseSetEditor: View {
    @EnvironmentObject private var store: WorkoutStore
    @State private var error: String?
    let workoutID: UUID
    let exerciseID: UUID
    let host: IosSetEditorHost

    var body: some View {
        if let exercise = store.data?.inProgress?.exercises.first(where: { $0.id == exerciseID }) {
            SetTableController(store: store, workoutID: workoutID, exercise: exercise, host: host)
                .task {
                    // A session saved by an earlier build may have no first row yet.
                    if exercise.sets.isEmpty {
                        do { try await store.addSet(workoutID: workoutID, exerciseID: exerciseID, onlyIfEmpty: true) }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .workoutError($error)
        }
    }
}

private struct SetTableController: UIViewControllerRepresentable {
    let store: WorkoutStore
    let workoutID: UUID
    let exercise: LoggedExercise
    let host: IosSetEditorHost

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, workoutID: workoutID, exerciseID: exercise.id)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        host.controller(storage: context.coordinator)
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let rows = exercise.sets.map { set in
            let state = exercise.loadState(for: set)
            let kg = set.canonicalLoadKg(state: state, recordType: exercise.recordTypeID)
            let load = (set.inputUnitMissing == true ? nil : set.inputWeight) ?? kg.map { set.unit.sharedUnit.fromKg(kilograms: $0) }
            let weight = load.map {
                $0.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
            } ?? ""
            return IosSetRow(id: set.id.uuidString, unit: set.unit.sharedUnit, weight: weight,
                reps: set.reps.map { String($0) } ?? "", rir: set.rir.map { String($0) } ?? "",
                completed: set.isCompleted, storedLoad: set.inputWeight.map { KotlinDouble(value: $0) },
                storedKg: kg.map { KotlinDouble(value: $0) },
                duration: set.durationSeconds.map { String($0) } ?? "", loadStateId: state, setTypeId: set.setTypeID)
        }
        host.update(rows: rows, recordType: exercise.recordTypeID, allowedLoadStates: exercise.catalog?.allowedLoadStates ?? [])
    }

    @MainActor final class Coordinator: NSObject, IosSetEditorStorage {
        let store: WorkoutStore
        let workoutID: UUID
        let exerciseID: UUID

        init(store: WorkoutStore, workoutID: UUID, exerciseID: UUID) {
            self.store = store
            self.workoutID = workoutID
            self.exerciseID = exerciseID
        }

        nonisolated func add(reply: IosSetWriteReply) {
            Task { @MainActor in
                do {
                    try await store.addSet(workoutID: workoutID, exerciseID: exerciseID)
                    reply.finish(error: nil)
                } catch { reply.finish(error: error.localizedDescription) }
            }
        }

        nonisolated func remove(id: String, reply: IosSetWriteReply) {
            Task { @MainActor in
                do {
                    guard let uuid = UUID(uuidString: id) else { throw WorkoutError.workoutUnavailable }
                    try await store.removeSet(id: uuid, workoutID: workoutID, exerciseID: exerciseID)
                    reply.finish(error: nil)
                } catch { reply.finish(error: error.localizedDescription) }
            }
        }

        nonisolated func save(id: String, entry: WorkoutSetInput, unit: MassUnit, reply: IosSetWriteReply) {
            Task { @MainActor in
                do {
                    guard let uuid = UUID(uuidString: id), let workout = store.data?.inProgress, workout.id == workoutID,
                          let exercise = workout.exercises.first(where: { $0.id == exerciseID }),
                          let original = exercise.sets.first(where: { $0.id == uuid }) else { throw WorkoutError.workoutUnavailable }
                    let timed = exercise.recordTypeID == "time" || exercise.recordTypeID == "weight_time"
                    let set = LoggedSet(id: uuid, unit: unit == .lb ? .lb : .kg,
                        inputWeight: entry.inputLoadValue?.doubleValue, weightKg: entry.weightKg?.doubleValue,
                        reps: timed ? original.reps : entry.reps?.int32Value, rir: timed ? original.rir : entry.rir?.intValue,
                        completed: entry.completed, durationSeconds: timed ? entry.durationSeconds?.int32Value : original.durationSeconds,
                        assistedWeightKg: entry.assistedWeightKg?.doubleValue, addedWeightKg: entry.addedWeightKg?.doubleValue,
                        loadStateID: entry.loadState?.id, distanceMeters: original.distanceMeters, restSeconds: original.restSeconds,
                        inputUnitMissing: entry.inputLoadUnit == nil ? original.inputUnitMissing : nil)
                    try await store.saveSet(set, workoutID: workoutID, exerciseID: exerciseID)
                    reply.finish(error: nil)
                } catch { reply.finish(error: error.localizedDescription) }
            }
        }
    }
}

private struct WorkoutHistoryView: View {
    @ObservedObject var cardio: CardioTracker
    let openCardio: () -> Void
    let openActive: () -> Void
    private enum BodyEntry: String, Identifiable {
        case history, today
        var id: String { rawValue }
    }
    @EnvironmentObject private var store: WorkoutStore
    @State private var showDailyWorkout = false
    @State private var showSyncAccount = false
    @State private var choosingRecordKind = false
    @State private var pastStrength = false
    @State private var filterDate = false
    @State private var date = Date()
    @State private var deleting: WorkoutHistoryRecord?
    @State private var error: String?
    @State private var bodyEntry: BodyEntry?

    var body: some View {
        List {
            Button { choosingRecordKind.toggle() } label: {
                HStack {
                    Text("기록 추가")
                    Spacer()
                    Image(systemName: choosingRecordKind ? "chevron.up" : "chevron.down")
                        .imageScale(.small).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("records-add")
            .accessibilityValue(choosingRecordKind ? "펼쳐짐" : "접힘")
            if choosingRecordKind {
                Button("지난 근력 운동 등록") {
                    choosingRecordKind = false
                    if cardio.records.active != nil { openCardio() }
                    else if store.data?.inProgress != nil { openActive() }
                    else { pastStrength = true }
                }
                NavigationLink("지난 유산소 등록") {
                    CardioWorkoutView(tracker: cardio, past: true)
                }
                .accessibilityIdentifier("records-add-cardio")
                Button("체중") {
                    choosingRecordKind = false
                    bodyEntry = .today
                }
                .accessibilityIdentifier("records-add-weight")
            }
            Button("체중 기록") { bodyEntry = .history }
            Toggle("날짜로 찾기", isOn: $filterDate)
            if filterDate {
                DatePicker("운동 날짜", selection: $date, displayedComponents: .date)
            }
            let records = WorkoutHistoryRecord.ordered(strength: store.data?.history ?? [],
                cardio: cardio.records.history, on: filterDate ? date : nil)
            if records.isEmpty {
                Text("완료한 운동이 여기에 표시됩니다.").foregroundStyle(.secondary)
            }
            ForEach(records) { entry in
                historyLink(entry)
                    .swipeActions {
                        Button("운동 기록 삭제", role: .destructive) { deleting = entry }
                    }
            }
        }
        .navigationTitle("기록")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("동기화 계정") { showSyncAccount = true }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("하루 운동 기록") { showDailyWorkout = true }
            }
        }
        .sheet(isPresented: $showDailyWorkout) {
            DailyWorkoutView(history: store.data?.history ?? [], cardio: cardio.records.history)
        }
        .sheet(isPresented: $showSyncAccount) { WorkoutCloudAccountView() }
        .sheet(isPresented: $pastStrength) {
            PastStrengthEntry { pastStrength = false; openActive() }
        }
        .alert("운동 기록 삭제", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { workout in
            Button("취소", role: .cancel) {}
            Button("삭제", role: .destructive) {
                Task {
                    do {
                        switch workout {
                        case .strength(let row): try await store.deleteCompletedWorkout(row.id)
                        case .cardio(let row): try await store.removeCardio(id: row.id, active: false)
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { entry in
            switch entry {
            case .strength: Text("\(entry.title) 운동과 세트 기록을 삭제할까요?")
            case .cardio: Text("\(entry.title) 운동과 저장된 GPS 경로를 삭제할까요?")
            }
        }
        .workoutError($error)
        .sheet(item: $bodyEntry) { entry in
            NavigationStack {
                BodyView(openToday: entry == .today) { bodyEntry = nil }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("닫기") { bodyEntry = nil }
                        }
                    }
            }
        }
    }

    @ViewBuilder private func historyLink(_ entry: WorkoutHistoryRecord) -> some View {
        switch entry {
        case .strength(let workout):
            NavigationLink(value: workout.id) {
                rowLabel(workout.title, "\(workout.recordDayLabel) · \(workout.setCount)세트")
            }
            .accessibilityIdentifier("history-\(workout.title)")
        case .cardio(let record):
            NavigationLink {
                CardioSummaryView(record: record, tracker: cardio)
            } label: {
                rowLabel(record.title, record.sourceDate ?? record.startedAt.formatted(date: .abbreviated, time: .shortened))
            }
            .accessibilityIdentifier("cardio-history-" + record.id.uuidString)
        }
    }

    private func rowLabel(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }

}

struct WorkoutHistoryDetail: View {
    @EnvironmentObject private var store: WorkoutStore
    @State private var linking: LoggedExercise?
    let workout: LoggedWorkout
    var exerciseID: UUID? = nil

    var body: some View {
        List {
            if let source = workout.importSource, source.endText == nil {
                LabeledContent("운동 날짜", value: workout.recordDayLabel)
                if let seconds = source.durationSeconds { LabeledContent("운동 시간", value: "\(seconds)초") }
            } else {
                LabeledContent("완료 시간", value: (workout.completedAt ?? workout.startedAt).formatted())
            }
            if let memo = workout.importSource?.memo { Section("운동 메모") { Text(memo) } }
            if let condition = workout.sessionNote, !condition.isEmpty {
                Section("당일 컨디션") { Text(condition) }
            }
            ForEach(workout.exercises.filter {
                (exerciseID == nil || $0.id == exerciseID) && $0.sets.contains(where: \.isCompleted)
            }) { exercise in
                Section(exercise.name) {
                    if let setup = exercise.setupNote, !setup.isEmpty {
                        LabeledContent("당시 기구 설정", value: setup)
                    }
                    ForEach(Array(exercise.sets.enumerated()).filter { $0.element.isCompleted }, id: \.element.id) { index, set in
                        SetRow(number: set.sourceIndex ?? (index + 1), set: set, exercise: exercise)
                    }
                    if exercise.catalog == nil {
                        if let id = exercise.linkedCatalogID, let catalog = OrdinaryExerciseCatalog.byID[id] {
                            Text("연결된 정식 운동 · " + (catalog.canonicalName ?? id))
                        }
                        Button("정식 운동에 연결") { linking = exercise }
                    }
                }
            }
        }
        .navigationTitle(workout.exercises.first(where: { $0.id == exerciseID })?.name ?? workout.title)
        .sheet(item: $linking) { exercise in
            CatalogSheet(onClose: { linking = nil }) {
                RoutineCatalogController(singleSelection: true, allowed: {
                    ($0.metadata.recordType ?? "weight_reps") == exercise.recordTypeID
                }, onSaved: { linking = nil }) { ids in
                    let rows = try RoutineExercise.selected(ids)
                    try await store.linkCompletedExercise(exercise.id, in: workout.id, to: rows[0])
                }
            }
        }
    }
}

private struct SetRow: View {
    let number: Int
    let set: LoggedSet
    let exercise: LoggedExercise

    private var values: [String] {
        let state = exercise.loadState(for: set)
        let kg = set.canonicalLoadKg(state: state, recordType: exercise.recordTypeID)
        let mass: String? = {
            if let input = set.inputWeight, set.inputUnitMissing != true { return "\(input.formatted()) \(set.unit.rawValue)" }
            return kg.map { "\($0.formatted()) kg" }
        }()
        var result = [String]()
        switch state {
        case "bodyweight": result.append("체중")
        case "added_weight": result.append(mass.map { "추가 \($0)" } ?? "추가 중량")
        case "assisted": result.append(mass.map { "보조 \($0)" } ?? "보조")
        case "band_assisted": result.append(mass.map { "밴드 보조 \($0)" } ?? "밴드 보조")
        case "band_resisted": result.append(mass.map { "밴드 저항 \($0)" } ?? "밴드 저항")
        default: if let mass { result.append(mass) }
        }
        if let reps = set.reps { result.append("\(reps)회") }
        if let seconds = set.durationSeconds { result.append("\(seconds)초") }
        if let meters = set.distanceMeters { result.append("\(meters.formatted()) m") }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let marker = set.setTypeID == "warmup" ? " · 워밍업" : set.setTypeID == "drop" ? " · 드롭세트" : ""
            Text("세트 \(number)\(marker)").font(.subheadline).foregroundStyle(.secondary)
            Text(values.joined(separator: " · ")).monospacedDigit()
            if let target = set.targetReps, target != set.reps.map(Int.init) {
                Text("목표 \(target)회").font(.subheadline)
            }
            if let rir = set.rir { Text("RIR \(rir)").font(.subheadline) }
            if let rpe = set.rpe { Text("RPE \(rpe)").font(.subheadline) }
            if let seconds = set.restSeconds { Text("휴식 \(seconds)초").font(.subheadline) }
            if let memo = set.memo, !memo.isEmpty { Text(memo).font(.subheadline) }
            if let estimate = set.estimatedOneRepMaxKg(recordType: exercise.recordTypeID, state: exercise.loadState(for: set)) {
                Text("추정 1RM \(estimate.formatted(.number.precision(.fractionLength(1)))) kg")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension View {
    func workoutError(_ error: Binding<String?>) -> some View {
        alert("운동 기록", isPresented: Binding(
            get: { error.wrappedValue != nil },
            set: { if !$0 { error.wrappedValue = nil } }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}
