import SwiftUI
import PhotosUI
import Charts

struct RecordsView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var export: URL?
    @State private var fullHistory = false
    @State private var statistics = false
    private var older: [Measurement] { model.records.filter { !model.isRecordVisible($0) } }
    private var results: [Measurement] {
        model.records.filter {
            (fullHistory || model.isRecordVisible($0))
                && (query.isEmpty || ($0.name + $0.notes + $0.mode.title).localizedCaseInsensitiveContains(query))
        }.sorted { $0.date > $1.date }
    }
    var body: some View {
        List {
            if let saved = model.selectedRecord, let current = results.first(where: { $0.id == saved.id }) {
                NavigationLink(L.t("编辑刚保存的读数")) { RecordDetailView(record: current) }
                    .accessibilityIdentifier("records.editRecent")
            }
            ForEach(results) { record in
                NavigationLink { RecordDetailView(record: record) } label: {
                    HStack(spacing: 12) {
                        if let image = model.photo(record) { Image(uiImage: image).resizable().scaledToFill().frame(width: 48, height: 48).clipped().clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(RoundedRectangle(cornerRadius: 8)) }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(record.name.isEmpty ? record.mode.title : record.name).foregroundStyle(D.ink)
                            Text(record.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(D.secondary)
                        }
                        Spacer(); Text(record.displayValue).font(D.digits(22)).foregroundStyle(D.accent)
                    }.frame(minHeight: 56)
                }.accessibilityIdentifier("record." + record.id.uuidString)
            }.onDelete { indices in
                let ids = indices.map { results[$0].id }
                for id in ids { model.deleteRecord(id) }
            }
            if !fullHistory && !older.isEmpty {
                Section {
                    Button {
                        model.requestFeature(.history) { fullHistory = true; return true }
                    } label: {
                        Label(L.t("查看完整历史"), systemImage: "clock.arrow.circlepath")
                    }.accessibilityIdentifier("records.history")
                    NavigationLink {
                        ArchivedRecordsView()
                    } label: {
                        Label(L.t("管理较早记录"), systemImage: "archivebox")
                    }.accessibilityIdentifier("records.archive")
                }
            }
        }.searchable(text: $query, prompt: Text(L.t("搜索名称或备注"))).navigationTitle(L.t("测量记录")).accessibilityIdentifier("records.list")
            .overlay { if model.records.isEmpty { ContentUnavailableView(L.t("还没有记录"), systemImage: "tray", description: Text(L.t("锁定读数后，点保存即可记录。"))).allowsHitTesting(false) } }
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(L.t("导出 CSV")) {
                        model.requestFeature(.csv) { export = model.exportCSV(); return export != nil }
                    }.accessibilityIdentifier("records.export").disabled(model.records.isEmpty)
                    Spacer()
                    Button(L.t("测量统计")) {
                        model.requestFeature(.statistics) { statistics = true; return true }
                    }.accessibilityIdentifier("records.statistics").disabled(model.records.isEmpty)
                }
            }
            .navigationDestination(isPresented: $statistics) { MeasurementStatisticsView() }
            .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) { if let export { ActivityView(items: [export]) } }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let message = model.message {
                    HStack {
                        Text(message).font(.footnote)
                        Spacer()
                        Button { model.message = nil } label: { Image(systemName: "xmark.circle").padding(8) }
                    }.padding(.horizontal, 16).background(D.tint)
                }
            }
    }
}

private struct ArchivedRecordsView: View {
    @EnvironmentObject var model: AppModel
    private var older: [Measurement] { model.records.filter { !model.isRecordVisible($0) }.sorted { $0.date > $1.date } }

    var body: some View {
        List {
            Section {
                ForEach(older) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.name.isEmpty ? record.mode.title : record.name)
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(D.secondary)
                    }
                }.onDelete { indices in
                    let ids = indices.map { older[$0].id }
                    for id in ids { model.deleteRecord(id) }
                }
            } footer: {
                Text(L.t("左滑删除较早记录，为新读数腾出位置。"))
            }
        }.navigationTitle(L.t("管理较早记录"))
    }
}

private struct MeasurementStatisticsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let counts = Dictionary(grouping: model.records, by: \.mode).mapValues(\.count)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L.f("共 %d 条记录", model.records.count)).font(.title2.bold())
                Chart(MeasureMode.allCases, id: \.rawValue) { mode in
                    let count = counts[mode, default: 0]
                    BarMark(x: .value(L.t("测量记录"), count), y: .value(L.t("测量模式"), mode.title))
                        .foregroundStyle(D.accent)
                        .accessibilityLabel(Text(mode.title))
                        .accessibilityValue(Text(L.f("%d 条", count)))
                }.frame(height: 220)
            }.card().padding(20)
        }.background(D.bg).navigationTitle(L.t("测量统计"))
    }
}
struct RecordDetailView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var record: Measurement
    @State private var photoItem: PhotosPickerItem?
    @State private var pickingPhoto = false
    @State private var sharing = false
    @State private var takingPhoto = false
    var body: some View {
        Form {
            Section {
                Text(record.displayValue).font(D.digits(60)).foregroundStyle(D.accent)
                Text(record.mode.title + " · " + record.date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                TextField(L.t("名称"), text: $record.name).accessibilityIdentifier("record.name")
                TextField(L.t("备注"), text: $record.notes, axis: .vertical).accessibilityIdentifier("record.notes")
                LabeledContent(L.t("左右 X"), value: L.number(record.x, decimals: 2) + "°")
                LabeledContent(L.t("前后 Y"), value: L.number(record.y, decimals: 2) + "°")
            }
            if let image = model.photo(record) { Image(uiImage: image).resizable().scaledToFit() }
            Section {
                Button(L.t("添加照片")) {
                    model.requestFeature(.recordPhoto) { pickingPhoto = true; return false }
                }.accessibilityIdentifier("record.photo")
                Button(L.t("拍照")) {
                    model.requestFeature(.recordPhoto) { takingPhoto = true; return false }
                }.accessibilityIdentifier("record.camera")
                Button(L.t("分享图")) { model.updateRecord(record); model.selectedRecord = record; sharing = true }.accessibilityIdentifier("record.share")
                if let plan = record.hanging { Button(L.t("查看挂画方案")) { model.hangingPlan = plan; dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.sheet = .hanging } }.accessibilityIdentifier("record.hanging") }
                if let task = record.task, task.kind != .hanging {
                    Text(task.kind == .slopeTarget ? L.f("目标 %@%%", L.number(task.target ?? 0)) : L.f("目标 %@°", L.number(task.target ?? 0)))
                    Button(L.t("打开方案")) {
                        if let code = try? ShareCode.encode(task) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.receiveCode(code) } }
                    }.accessibilityIdentifier("record.task")
                }
                Button(L.t("删除记录"), role: .destructive) { model.deleteRecord(record.id); dismiss() }.accessibilityIdentifier("record.delete")
            }
        }.navigationTitle(L.t("记录详情"))
            .onChange(of: record.name) { _, _ in model.updateRecord(record) }
            .onChange(of: record.notes) { _, _ in model.updateRecord(record) }
            .onChange(of: photoItem) { _, item in
                Task {
                    guard let item else { return }
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                       model.attachPhoto(image, record: record) { record = model.selectedRecord ?? record }
                    photoItem = nil
                }
            }
            .navigationDestination(isPresented: $sharing) { ShareView() }
            .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
            .sheet(isPresented: $takingPhoto) { RecordPhotoCapture { image in
                if model.attachPhoto(image, record: record) { record = model.selectedRecord ?? record }
                takingPhoto = false
            } }
    }
}
struct RecordPhotoCapture: View {
    var receive: (UIImage) -> Void
    @StateObject private var camera = CameraController()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body: some View {
        ZStack(alignment: .bottom) {
            CameraPreview(session: camera.session).ignoresSafeArea()
            VStack {
                if camera.denied || camera.unavailable { Button(L.t("需要相机权限 · 去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } }
                Button(L.t("拍照")) { camera.capture() }.buttonStyle(PrimaryButtonStyle())
                Button { dismiss() } label: {
                    Text(L.t("取消")).frame(minHeight: 56).contentShape(Rectangle())
                }
            }.padding()
        }.onAppear { camera.start() }.onDisappear { camera.stop() }
            .onChange(of: phase) { _, next in if next == .active { camera.start() } else { camera.stop() } }
            .onChange(of: camera.image) { _, image in if let image { receive(image) } }
    }
}
