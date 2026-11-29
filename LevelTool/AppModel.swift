import SwiftUI
import StoreKit

struct Preferences: Codable {
    var unit = LengthUnit.regional
    var sound = true
    var voice = false
    var haptics = true
    var autoLock = false
    var precision = 0.1
    var tolerance = 0.1
    var textSize = 1
    var fixedPose: Pose?
    var singleTone = false
    var voiceHintSeen = false
    var openCount = 0
}
enum Sheet: String, Identifiable {
    case settings, calibration, hanging, leveling, records, share, invite, paywall, importCode
    var id: String { rawValue }
}
@MainActor
final class AppModel: ObservableObject {
    @Published var preferences: Preferences { didSet { persist(preferences, key: "preferences") } }
    @Published var calibration: Calibration
    @Published var entitlement: Entitlement
    @Published var mode: MeasureMode = .level
    @Published var reading = LevelMath.read(.flat, pose: .flat)
    @Published var raw = Offset.zero
    @Published var rawGravity = Gravity.flat
    @Published var locked: Reading?
    @Published var automaticLock = false
    @Published var sheet: Sheet? {
        didSet {
            if oldValue != sheet {
                sheetPaywall = false
                samplePrompt = nil
                sampleAction = nil
                if sheet != .hanging { hangingSample = false }
            }
        }
    }
    @Published var sheetPaywall = false
    @Published private(set) var samplePrompt: PremiumFeature?
    @Published private(set) var preparingFirstLaunch = false
    @Published private(set) var firstLaunchPaywall = false
    @Published private(set) var voiceSample = false
    @Published private(set) var precisionSample = false
    @Published private(set) var hangingSample = false
    @Published var records: [Measurement] = []
    @Published var selectedRecord: Measurement?
    @Published var savedRecord: Measurement?
    @Published var message: String?
    @Published var milestone: String?
    @Published var reviewSignal = 0
    @Published var pasteAvailable = false
    @Published var angleZero: Gravity? { didSet { persist(angleZero, key: "angleZero") } }
    @Published var zeroAxes: Offset? { didSet { persist(zeroAxes, key: "zeroAxes") } }
    @Published var supplementary = false
    @Published var target: Double?
    @Published var angleTarget: Double?
    @Published var targetName = ""
    @Published var importedTask: TaskPayload?
    @Published var hangingPlan = HangingPlan()
    @Published var shareCode: String?
    @Published var products: [Product] = []
    @Published private(set) var loadingProducts = false
    @Published var purchasing = false
    @Published private(set) var purchaseMessage: String?
    @Published var now = Date()
    @Published var calibrationStage = 0
    @Published var calibrationResult: CalibrationResult?
    @Published var accuracyGood: Bool?
    var calibrationPose: Pose = .flat
    var checking = false
    private var firstCalibration: Offset?
    private var calibrationStarted: Double = 0
    private var turned = false
    private var firstRotationTravel = 0.0
    private var stability = StabilityWindow()
    private var calibrationStability = StabilityWindow()
    private var detector = PoseDetector()
    private var smoother = Smoother()
    private var lastTime: Double?
    private var lastPasteChange = -1
    private var wasReached = false
    private var lockArmed = true
    private let defaults: UserDefaults
    private var samples = FeatureSamples()
    private var sampleAction: (() -> Bool)?
    private var grandfatheredRecords: Set<String> = []
    private var cameraSample = false
    private var store: RecordStore?
    private var storageFailed = false
    private var milestones: Milestones
    private var reviewGate: ReviewGate
    private var source: MotionSource
    private let tone = ToneEngine()
    private let voice = VoiceReader()
    private var transactionTask: Task<Void, Never>?
    let isolated: Bool
    let demo: Bool
    var hasPro: Bool { entitlement.hasPro(at: Date()) }
    var voiceEnabled: Bool { hasPro ? preferences.voice : voiceSample }
    var effectivePrecision: Double { hasPro ? preferences.precision : (precisionSample ? 0.05 : 0.1) }
    var canUseCamera: Bool { hasPro || cameraSample }
    var canAddRecord: Bool { entitlement.canAddRecord(count: records.count, at: Date()) }
    var current: Reading {
        if var snapshot = locked { snapshot.rotation = reading.rotation; return snapshot }
        return relativeReading(reading)
    }
    var proID: String { Bundle.main.object(forInfoDictionaryKey: "LevelProProductID") as? String ?? "com.hgsldswk.level.pro" }
    private var legacyTrialID: String { Bundle.main.object(forInfoDictionaryKey: "LevelTrialProductID") as? String ?? "com.hgsldswk.level.trial" }
    var signedAngle: Double {
        guard current.pose == .flat else { return current.angle }
        let direction = abs(current.x) >= abs(current.y) ? current.x : -current.y
        return direction < 0 ? -current.angle : current.angle
    }
    var zero: Double? { angleZero == nil ? nil : 0 }
    var primary: Double {
        switch mode {
        case .slope: return LevelMath.slope(signedAngle)
        case .angle:
            if let zero = angleZero { return LevelMath.angleBetween(lockedGravity ?? rawGravity, zero, supplementary: supplementary) }
            let a = abs(current.angle)
            return supplementary ? 180 - a : a
        case .plumb: return hypot(current.plumb, current.frontBack)
        default: return abs(current.angle)
        }
    }
    private var lockedGravity: Gravity?
    var error: Double {
        if mode == .slope, let target { return abs(primary) - target }
        if mode == .angle, let angleTarget { return primary - angleTarget }
        return primary
    }
    var errorTolerance: Double { mode == .slope && target != nil ? 0.1 : preferences.tolerance }
    var direction: String {
        if abs(error) <= errorTolerance {
            if mode == .level { return L.f("误差在 ±%@° 以内", L.number(preferences.tolerance, decimals: preferences.tolerance < 0.1 ? 2 : 1)) }
            return L.t("到了")
        }
        if mode == .slope, let target { return L.f("%@ · 还差 %@%%", abs(primary) < target ? L.t("还要再低一点") : L.t("坡度再小一点"), L.number(abs(abs(primary) - target))) }
        if mode == .angle, let angleTarget { return L.f("距离目标还差 %@°", L.number(abs(primary - angleTarget))) }
        return LevelMath.xDirection(current.x) + " " + L.number(abs(current.x)) + "° · " + LevelMath.yDirection(current.y) + " " + L.number(abs(current.y)) + "°"
    }
    init() {
        let args = ProcessInfo.processInfo.arguments
        demo = args.contains("-demo")
        isolated = demo || args.contains("-uitest-fresh") || args.contains("-uitest-resume") || args.contains("-sim-camera")
        let localDefaults = isolated ? UserDefaults(suiteName: "LevelTool.UITests")! : .standard
        defaults = localDefaults
        if isolated && !args.contains("-uitest-resume") { localDefaults.removePersistentDomain(forName: "LevelTool.UITests") }
        func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            localDefaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        preferences = load(Preferences.self, "preferences") ?? Preferences()
        calibration = Calibration.load(from: defaults)
        let existingInstall = localDefaults.object(forKey: "entitlement") != nil || localDefaults.object(forKey: "preferences") != nil
        entitlement = load(Entitlement.self, "entitlement") ?? Entitlement()
        milestones = load(Milestones.self, "milestones") ?? Milestones()
        reviewGate = load(ReviewGate.self, "reviewGate") ?? ReviewGate()
        angleZero = load(Gravity.self, "angleZero")
        zeroAxes = load(Offset.self, "zeroAxes")
        let live = CoreMotionSource()
        let simulated = args.contains(where: { $0.hasPrefix("-sim-") }) || isolated || !live.available
        if simulated { source = SimulatedMotionSource() } else { source = live }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = base.appendingPathComponent(isolated ? "LevelTool-UITests" : "LevelTool", isDirectory: true)
        do {
            if isolated && !args.contains("-uitest-resume") && FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
            store = try RecordStore(directory: directory); records = store!.records
        } catch { storageFailed = true; message = L.t("记录未能读取，原文件已保留。请重启后重试。") }
        samples = FeatureSamples(used: localDefaults.stringArray(forKey: "premiumSamples") ?? [])
        if let ids = localDefaults.stringArray(forKey: "grandfatheredRecords") {
            grandfatheredRecords = Set(ids)
        } else if !storageFailed {
            grandfatheredRecords = Set(records.map { $0.id.uuidString })
            localDefaults.set(grandfatheredRecords.sorted(), forKey: "grandfatheredRecords")
        }
        now = Date()
        if preferences.unit == .inch { hangingPlan.convert(to: .inch) }
        if !Launch.isFree && entitlement.trialDays > 0 && entitlement.proStartedAt == nil { entitlement.proStartedAt = now }
        if isolated && (demo || args.contains("-uitest-pro")) { entitlement.purchasedPro = true }
        if isolated && args.contains("-expired") {
            let started = now.addingTimeInterval(-40 * 86400)
            entitlement = Entitlement(firstOpen: started, trialDays: Entitlement.legacyTrialDays)
            entitlement.proStartedAt = started
        }
        preferences.openCount += 1
        if args.contains("-bigtext") { preferences.textSize = 2 }
        if let mode = Launch.value("-mode").flatMap(MeasureMode.init(rawValue:)) { self.mode = mode }
        target = Launch.value("-target").flatMap(Double.init)
        if demo { installDemo() }
        if args.contains("-locked") { locked = reading; automaticLock = true }
        for candidate in [Sheet.settings, .calibration, .hanging, .leveling, .records, .share, .invite, .paywall] {
            let flag = candidate == .calibration ? "-calibrate" : "-" + candidate.rawValue
            if args.contains(flag) { sheet = candidate }
        }
        if args.contains("-import") { receiveCode(try! ShareCode.encode(TaskPayload(kind: .hanging, hanging: hangingPlan))) }
        let eligibleForFirstUpgrade = (!existingInstall && records.isEmpty && !storageFailed) || localDefaults.bool(forKey: "firstUpgradePending")
        preparingFirstLaunch = !Launch.isFree && eligibleForFirstUpgrade
            && !entitlement.purchasedPro && entitlement.trialDays == 0
            && !localDefaults.bool(forKey: "firstUpgradeShown") && sheet == nil
            && !args.contains("-skip-first-paywall") && (!isolated || args.contains("-uitest-show-first-upgrade"))
        if preparingFirstLaunch { localDefaults.set(true, forKey: "firstUpgradePending") }
        persist(entitlement, key: "entitlement")
        if !Launch.isFree && !isolated {
            transactionTask = Task { [weak self] in
                for await result in StoreKit.Transaction.updates {
                    guard !Task.isCancelled else { return }
                    if case .verified(let t) = result { await t.finish(); await self?.refreshPurchases() }
                }
            }
        }
    }
    private func persist<T: Encodable>(_ value: T, key: String) { if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } }

    func prepareLaunch() async {
        await refreshPurchases()
        guard preparingFirstLaunch, !Task.isCancelled else { return }
        if !hasPro && entitlement.trialDays == 0 {
            defaults.set(true, forKey: "firstUpgradeShown")
            firstLaunchPaywall = true
            sheet = .paywall
        }
        defaults.removeObject(forKey: "firstUpgradePending")
        preparingFirstLaunch = false
    }

    func showPaywall() {
        guard !Launch.isFree else { return }
        purchaseMessage = nil
        if sheet == nil { sheet = .paywall }
        else if sheet != .paywall { sheetPaywall = true }
    }

    func dismissSheet() {
        sheet = nil
        firstLaunchPaywall = false
    }

    func mayStartFeature(_ feature: PremiumFeature) -> Bool {
        if hasPro || samples.isAvailable(feature) { return true }
        showPaywall()
        return false
    }

    func requestFeature(_ feature: PremiumFeature, perform: @escaping () -> Bool) {
        if hasPro { _ = perform(); return }
        guard samplePrompt == nil, mayStartFeature(feature) else { return }
        sampleAction = perform
        samplePrompt = feature
    }

    func answerSample(_ feature: PremiumFeature, accepted: Bool) {
        guard samplePrompt == feature else { return }
        let action = sampleAction
        sampleAction = nil
        samplePrompt = nil
        guard accepted, let action else { return }
        let origin = sheet
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard sheet == origin, mayStartFeature(feature), action() else { return }
            consumeSample(feature)
        }
    }

    func consumeSample(_ feature: PremiumFeature) {
        guard !hasPro, samples.consume(feature) else { return }
        defaults.set(samples.used.sorted(), forKey: "premiumSamples")
    }

    func setVoice(_ enabled: Bool) {
        if !enabled { voiceSample = false; preferences.voice = false; voice.stop(); return }
        requestFeature(.voice) {
            if self.hasPro { self.preferences.voice = true }
            else { self.voiceSample = true }
            return true
        }
    }

    func setPrecision(_ value: Double) {
        if value == 0.1 { precisionSample = false; preferences.precision = value; return }
        requestFeature(.finePrecision) {
            if self.hasPro { self.preferences.precision = value }
            else { self.precisionSample = true }
            return true
        }
    }
    func openTool(_ destination: Sheet, feature: PremiumFeature) {
        requestFeature(feature) {
            if destination == .hanging { self.hangingSample = !self.hasPro }
            self.sheet = destination
            return true
        }
    }

    func active(_ active: Bool) {
        now = Date()
        if active && sheet == nil && !preparingFirstLaunch {
            if mode == .camera && !canUseCamera { selectMode(.level) }
            source.start { [weak self] g, time in self?.update(g, time: time) }
            UIApplication.shared.isIdleTimerDisabled = true
        } else {
            if active && !sheetPaywall && (sheet == .calibration || sheet == .leveling) { source.start { [weak self] g, time in self?.update(g, time: time) } }
            else { source.stop() }
            tone.stop(); voice.stop(); UIApplication.shared.isIdleTimerDisabled = false
        }
        if active { checkPaste() }
        if active && sheet == nil && locked != nil { requestQualifiedReview() }
    }
    private func relativeReading(_ r: Reading) -> Reading {
        guard mode != .angle, let axes = zeroAxes else { return r }
        var v = r; v.x -= axes.x; v.y -= axes.y
        v.angle = r.pose == .flat ? hypot(v.x, v.y) : r.angle - axes.x
        v.plumb = abs(v.x); v.frontBack = v.y
        return v
    }
    func update(_ gravity: Gravity, time: Double) {
        let dt = lastTime.map { max(0, min(time - $0, 0.2)) } ?? 1.0 / 60; lastTime = time
        let g = smoother.update(gravity, dt: dt); rawGravity = g
        let pose = preferences.fixedPose ?? detector.update(g)
        let rawReading = LevelMath.read(g, pose: pose, previousRotation: reading.rotation)
        raw = Offset(x: rawReading.x, y: rawReading.y)
        reading = LevelMath.read(g, pose: pose, offset: calibration.offset(for: pose), previousRotation: reading.rotation)
        stability.append(time: time, x: reading.x, y: reading.y)
        if sheet == .calibration { updateCalibration(time: time); return }
        guard sheet == nil else { return }
        let stable = stability.isStable(tolerance: 0.05)
        if !stable { lockArmed = true }
        if preferences.autoLock && locked == nil && stable && lockArmed { toggleLock(automatic: true) }
        if locked != nil && automaticLock && lockedGravity == nil { locked = relativeReading(reading); lockedGravity = rawGravity }
        if !isolated {
            if preferences.sound && locked == nil { tone.update(error: error, tolerance: errorTolerance, time: time, single: preferences.singleTone) }
            if voiceEnabled && stable { voice.read(mode == .slope ? L.f("坡度 %@%%", L.number(primary)) : direction, value: primary) }
            let reached = abs(error) <= errorTolerance
            if reached && !wasReached && preferences.haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            wasReached = reached
        }
        if (reading.faceDown || automaticLock) && !preferences.voiceHintSeen && !isolated {
            preferences.voiceHintSeen = true; message = L.t("可以在声音菜单打开语音读数")
        }
    }
    func toggleLock(automatic: Bool = false) {
        if locked != nil { locked = nil; lockedGravity = nil; automaticLock = false; lockArmed = false; stability.reset() }
        else {
            locked = relativeReading(reading); lockedGravity = rawGravity; automaticLock = automatic
            if !isolated {
                tone.stop(); if preferences.sound { tone.beep() }
                if preferences.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
            if lastTime != nil { CoreReview.shared.record() }
            requestQualifiedReview()
        }
    }
    func selectMode(_ next: MeasureMode) {
        if next == .camera && !canUseCamera {
            requestFeature(.camera) {
                self.cameraSample = !self.hasPro
                self.applyMode(next)
                return true
            }
        } else {
            applyMode(next)
        }
    }
    private func applyMode(_ next: MeasureMode) {
        if next != .camera { cameraSample = false }
        if let task = importedTask {
            let compatible = (task.kind == .hanging && next == .level) || (task.kind == .slopeTarget && next == .slope) || (task.kind == .angleTarget && next == .angle)
            if !compatible { importedTask = nil }
        }
        if let simulated = source as? SimulatedMotionSource, ProcessInfo.processInfo.arguments.contains("-sim-camera") {
            if next == .camera { simulated.gravity = Gravity(x: sin(1.6 * .pi / 180), y: -cos(1.6 * .pi / 180), z: 0) }
            else { simulated.gravity = SimulatedMotionSource().gravity }
        }
        locked = nil; lockedGravity = nil; automaticLock = false; mode = next; stability.reset(); lockArmed = true; shareCode = nil
    }
    func toggleZero() {
        if mode == .angle { angleZero = angleZero == nil ? rawGravity : nil }
        else { zeroAxes = zeroAxes == nil ? Offset(x: reading.x, y: reading.y) : nil }
        locked = nil; lockedGravity = nil
    }
    func setTarget(_ value: Double, name: String) {
        requestFeature(.slopeTarget) { self.applyTarget(value, name: name); return true }
    }
    func applyTarget(_ value: Double, name: String) {
        target = value; targetName = name; importedTask = nil
    }
    func isRecordVisible(_ record: Measurement) -> Bool {
        entitlement.canViewRecord(dated: record.date, grandfathered: grandfatheredRecords.contains(record.id.uuidString), at: now)
    }
    @discardableResult
    func saveMeasurement(name: String = "", plan: HangingPlan? = nil, photo: UIImage? = nil) -> Measurement? {
        guard canAddRecord else { showPaywall(); return nil }
        guard !storageFailed, let store else { message = L.t("无法保存记录，请先重启重试。"); return nil }
        let r = current
        var task = importedTask
        if task == nil, mode == .slope, let target { task = TaskPayload(kind: .slopeTarget, target: target, preset: targetName) }
        if task == nil, mode == .angle, let angleTarget { task = TaskPayload(kind: .angleTarget, target: angleTarget) }
        var record = Measurement(mode: mode, primary: primary, x: r.x, y: r.y, slope: LevelMath.slope(signedAngle), name: name, hanging: plan ?? task?.hanging, task: task)
        do {
            if let photo {
                guard let data = photo.jpegData(compressionQuality: 0.9) else {
                    message = L.t("照片未能保存，请重试。")
                    return nil
                }
                record = try store.attach(data, to: record)
            } else {
                try store.upsert(record)
            }
            records = store.records; savedRecord = record; selectedRecord = record; shareCode = nil
            if entitlement.trialDays > 0 && hasPro {
                grandfatheredRecords.insert(record.id.uuidString)
                defaults.set(grandfatheredRecords.sorted(), forKey: "grandfatheredRecords")
            }
            milestone = milestones.recordSaved(); persist(milestones, key: "milestones")
            return record
        } catch { message = L.t("保存失败，请检查剩余空间后重试。"); return nil }
    }
    func updateRecord(_ record: Measurement) {
        guard let store, store.records.contains(where: { $0.id == record.id }) else { return }
        do { try store.upsert(record); records = store.records; selectedRecord = record }
        catch { message = L.t("保存失败，请检查剩余空间后重试。") }
    }
    func deleteRecord(_ id: UUID) {
        do {
            try store?.delete(id); records = store?.records ?? records
            if savedRecord?.id == id { savedRecord = nil }
            if selectedRecord?.id == id { selectedRecord = nil }
            if grandfatheredRecords.remove(id.uuidString) != nil { defaults.set(grandfatheredRecords.sorted(), forKey: "grandfatheredRecords") }
        }
        catch { message = L.t("删除失败，请重试。") }
    }
    func photo(_ record: Measurement) -> UIImage? {
        guard let name = record.photoFileName, let url = store?.photoURL(name) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
    @discardableResult
    func attachPhoto(_ image: UIImage, record: Measurement) -> Bool {
        guard mayStartFeature(.recordPhoto), let data = image.jpegData(compressionQuality: 0.9),
              let store, let current = store.records.first(where: { $0.id == record.id }) else { return false }
        do {
            let result = try store.attach(data, to: current)
            records = store.records; selectedRecord = result
            consumeSample(.recordPhoto)
            return true
        } catch { message = L.t("照片未能保存，请重试。"); return false }
    }
    func exportCSV() -> URL? {
        guard let data = store?.csv() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Level-measurements.csv")
        do { try data.write(to: url, options: .atomic); return url } catch { message = L.t("导出失败，请重试。"); return nil }
    }
    func checkPaste() {
        guard !isolated else { pasteAvailable = false; return }
        let p = UIPasteboard.general
        if p.changeCount != lastPasteChange { pasteAvailable = p.hasStrings; lastPasteChange = p.changeCount }
    }
    func receiveCode(_ text: String) {
        do {
            let payload = try ShareCode.decode(text); importedTask = payload; pasteAvailable = false
            switch payload.kind {
            case .hanging: hangingPlan = payload.hanging!; sheet = .hanging
            case .slopeTarget: selectMode(.slope); target = payload.target; targetName = payload.preset ?? L.t("收到的目标"); sheet = nil
            case .angleTarget: selectMode(.angle); angleTarget = payload.target; sheet = nil
            }
        } catch { message = L.t("没有识别到有效口令，请复制完整内容后再试。") }
    }
    func makeCode(_ payload: TaskPayload, then present: @escaping () -> Void) {
        shareCode = nil
        requestFeature(.taskCode) {
            do {
                self.shareCode = try ShareCode.encode(payload)
                present()
                return true
            } catch { self.message = L.t("参数无效，无法生成口令。"); return false }
        }
    }
    func completeWall() {
        shareCode = nil
        milestone = milestones.wallCompleted(); persist(milestones, key: "milestones")
        reviewGate.qualify(.firstWall); persist(reviewGate, key: "reviewGate")
        selectedRecord = Measurement(mode: .level, primary: 0, x: 0, y: 0, slope: 0, name: hangingPlan.name.isEmpty ? L.t("挂正了") : hangingPlan.name, hanging: hangingPlan)
    }
    private func requestQualifiedReview() {
        guard !isolated, !reviewGate.pending.isEmpty else { return }
        reviewSignal += 1
    }

    var reviewLocked: Bool {
        locked != nil && sheet == nil && samplePrompt == nil && message == nil && !purchasing && calibrationStage != 1 && calibrationStage != 2 && !isolated
    }

    func requestMilestoneReview(_ request: () -> Void) {
        var next = reviewGate
        guard reviewLocked, CoreReview.shared.attempt(ifEligible: { next.consume(locked: true) != nil }, request) else { return }
        reviewGate = next
        persist(reviewGate, key: "reviewGate")
    }
    func beginCalibration(pose: Pose, check: Bool = false) {
        calibrationPose = pose; checking = check; calibrationStage = 1; calibrationResult = nil; accuracyGood = nil
        calibrationStarted = 0; firstCalibration = nil; turned = false; calibrationStability.reset()
    }
    private func updateCalibration(time: Double) {
        guard calibrationStage == 1 || calibrationStage == 2 else { return }
        let g = rawGravity
        let r = LevelMath.read(g, pose: calibrationPose, offset: checking ? calibration.offset(for: calibrationPose) : .zero)
        if calibrationStage == 2 {
            if abs(source.rotationTravel - firstRotationTravel) > .pi * 0.8 { turned = true }
            guard turned, time - calibrationStarted > 1 else { return }
        }
        guard preferences.fixedPose == calibrationPose || detector.update(g) == calibrationPose else { calibrationStability.reset(); return }
        calibrationStability.append(time: time, x: r.x, y: r.y)
        guard calibrationStability.isStable(tolerance: 0.03) else { return }
        if calibrationStage == 1 {
            firstCalibration = Offset(x: r.x, y: r.y); firstRotationTravel = source.rotationTravel
            calibrationStage = 2; calibrationStarted = time; calibrationStability.reset()
            if let simulated = source as? SimulatedMotionSource {
                simulated.gravity = Gravity(x: -g.x, y: -g.y, z: g.z)
                simulated.rotationTravel += .pi
            }
            if !isolated && preferences.sound { tone.beep() }
        } else if let first = firstCalibration {
            let second = Offset(x: r.x, y: r.y)
            if checking {
                accuracyGood = Calibration.checkAccuracy(first, second)
                if accuracyGood == true && calibration.date(for: calibrationPose) != nil { reviewGate.qualify(.accurateCalibration); persist(reviewGate, key: "reviewGate") }
            } else {
                let result = Calibration.solve(first, second); calibrationResult = result
                calibration.set(result.offset, pose: calibrationPose)
                do { try calibration.save(to: defaults) } catch { message = L.t("校准未能保存，请重试。") }
            }
            calibrationStage = 3
            if !isolated && preferences.sound { tone.beep(duration: 0.3) }
        }
    }
    func resetCalibration() { calibration = Calibration(); try? calibration.save(to: defaults); calibrationStage = 0 }
    private func installDemo() {
        calibration.set(Offset(x: 0, y: 0), pose: .flat); calibration.set(.zero, pose: .edge)
        hangingPlan.name = L.t("客厅照片墙")
        for i in 0..<12 {
            var r = Measurement(mode: i % 3 == 0 ? .slope : .level, primary: i % 3 == 0 ? 1.8 : 0.3, x: 0.21, y: -0.18, slope: 1.8, name: i % 2 == 0 ? L.t("客厅搁板") : L.t("客厅照片墙"), date: now.addingTimeInterval(Double(-i) * 3600))
            if i < 2 { r.hanging = hangingPlan }
            try? store?.upsert(r)
            if i < 2, let data = UIImage(named: "DemoWall")?.jpegData(compressionQuality: 0.9) { _ = try? store?.attach(data, to: r) }
        }
        records = store?.records ?? []; selectedRecord = records.first
    }
    func loadProducts() async {
        guard !isolated, !Launch.isFree, !loadingProducts, products.isEmpty, !entitlement.purchasedPro else { return }
        loadingProducts = true
        purchaseMessage = nil
        defer { loadingProducts = false }
        do {
            products = try await Product.products(for: [proID])
            if products.isEmpty && !Task.isCancelled { purchaseMessage = L.t("暂时无法加载商品，请稍后重试。") }
        } catch {
            if !Task.isCancelled { purchaseMessage = L.t("暂时无法加载商品，请稍后重试。") }
        }
    }
    func refreshPurchases() async {
        guard !isolated, !Launch.isFree else { return }
        var pro = false
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == proID { pro = true }
            if t.productID == legacyTrialID { entitlement.restoreLegacyTrial(purchasedAt: t.originalPurchaseDate) }
        }
        entitlement.purchasedPro = pro; now = Date(); persist(entitlement, key: "entitlement")
    }
    func purchasePro() async {
        guard !purchasing, let product = products.first(where: { $0.id == proID }), !isolated, !Launch.isFree else { return }
        purchaseMessage = nil
        purchasing = true; defer { purchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let t) = result else { purchaseMessage = L.t("购买未通过验证，请稍后恢复购买。"); return }
                await t.finish(); await refreshPurchases()
            case .pending: purchaseMessage = L.t("购买正在等待确认。")
            case .userCancelled: break
            @unknown default: break
            }
        } catch { purchaseMessage = L.t("购买未完成，请稍后重试。") }
    }
    func restorePurchases() async {
        guard !purchasing, !isolated, !Launch.isFree else { return }
        purchasing = true
        purchaseMessage = nil
        defer { purchasing = false }
        do {
            try await AppStore.sync()
            await refreshPurchases()
            if entitlement.purchasedPro { purchaseMessage = L.t("已恢复高级版") }
            else if entitlement.trialClaimedAt != nil { purchaseMessage = L.t("购买记录已检查") }
            else { purchaseMessage = L.t("未找到可恢复的购买") }
        } catch { purchaseMessage = L.t("恢复购买未完成，请稍后重试。") }
    }
}
