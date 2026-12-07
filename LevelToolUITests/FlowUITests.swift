import XCTest

final class FlowUITests: XCTestCase {
    private enum StoreLanguage: String, CaseIterable {
        case simplifiedChinese = "zh-Hans"
        case english = "en"
        case traditionalChinese = "zh-Hant"
        case japanese = "ja"
        case portuguese = "pt-BR"
        case german = "de"
        case french = "fr"
        case italian = "it"
        case spanish = "es"

        var locale: String {
            switch self {
            case .simplifiedChinese: return "zh_CN"
            case .english: return "en_US"
            case .traditionalChinese: return "zh_TW"
            case .japanese: return "ja_JP"
            case .portuguese: return "pt_BR"
            case .german: return "de_DE"
            case .french: return "fr_FR"
            case .italian: return "it_IT"
            case .spanish: return "es_ES"
            }
        }

        var calibrationComplete: String {
            switch self {
            case .simplifiedChinese: return "校准完成"
            case .english: return "Calibration complete"
            case .traditionalChinese: return "校準完成"
            case .japanese: return "キャリブレーション完了"
            case .portuguese: return "Calibração concluída"
            case .german: return "Kalibrierung abgeschlossen"
            case .french: return "Étalonnage terminé"
            case .italian: return "Calibrazione completata"
            case .spanish: return "Calibración completada"
            }
        }
    }

    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = false; executionTimeAllowance = 900; app = XCUIApplication() }

    func testAAAWarmUpSimulator() {
        XCTExpectFailure("云端模拟器首次启动可能超时", strict: false)
        app.launchArguments = ["-uitest-fresh", "-skip-first-paywall"]
        app.launch()
        app.terminate()
    }
    private func launch(_ args: [String] = [], language: StoreLanguage = .simplifiedChinese,
                        fresh: Bool = true, skipFirstPaywall: Bool = true) {
        app.launchArguments = [fresh ? "-uitest-fresh" : "-uitest-resume", "-AppleLanguages", "(\(language.rawValue))", "-AppleLocale", language.locale] + args
        if skipFirstPaywall { app.launchArguments.append("-skip-first-paywall") }
        app.launch()
    }
    private func tap(_ id: String) {
        let button = app.buttons[id].firstMatch
        if !button.waitForExistence(timeout: 12) {
            for _ in 0..<6 { if button.exists { break }; app.swipeUp() }
        }
        XCTAssertTrue(button.exists, id)
        for _ in 0..<6 { if button.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(button.isHittable, id); button.tap()
    }
    private func shot(_ name: String) throws {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        if let path = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_SHOTS_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try screenshot.pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
        }
    }
    func testFreshStartsImmediatelyAndFiveModes() throws {
        for language in StoreLanguage.allCases {
            launch(["-sim-tilt", "0.21,0.18", "-sim-camera", "-uitest-pro"], language: language)
            XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.alerts.count, 0); XCTAssertFalse(app.staticTexts["paywall.title"].exists)
            try shot("\(language.rawValue)-01-home-light")
            for mode in ["slope", "angle", "plumb", "camera"] { tap("mode." + mode) }
            XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 8))
            try shot("\(language.rawValue)-04-camera")
        }
    }
    func testLockSaveAndRecords() throws {
        launch(["-sim-tilt", "0.21,0.18"])
        let area = app.otherElements["measurement.area"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 8)); area.tap()
        tap("save"); tap("saved.edit")
        XCTAssertTrue(app.buttons["records.editRecent"].waitForExistence(timeout: 8)); try shot("07-records")
        tap("records.editRecent"); let field = app.textFields["record.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 8)); field.tap(); field.typeText("Shelf")
    }
    func testAutomaticCalibration() throws {
        for language in StoreLanguage.allCases {
            launch(["-sim-tilt", "0.21,0.18", "-calibrate"], language: language)
            tap("calibration.start")
            let done = app.staticTexts["calibration.stage"]
            XCTAssertTrue(done.waitForExistence(timeout: 8), "\(language.rawValue) calibration.stage")
            let deadline = Date().addingTimeInterval(20)
            while done.label != language.calibrationComplete && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
            XCTAssertEqual(done.label, language.calibrationComplete, "\(language.rawValue) 校准阶段文字")
            try shot("\(language.rawValue)-09-calibration-result")
            tap("calibration.check")
            XCTAssertTrue(app.staticTexts["calibration.accuracy"].waitForExistence(timeout: 15))
        }
    }
    func testHangingCodeAndImport() throws {
        for language in [StoreLanguage.english, .traditionalChinese, .japanese, .portuguese, .german, .french, .italian, .spanish] {
            launch(["-hanging", "-uitest-pro"], language: language)
            XCTAssertTrue(app.otherElements["hanging.results"].waitForExistence(timeout: 8))
            try shot("\(language.rawValue)-05-hanging-results")
        }
        launch(["-hanging", "-uitest-pro"])
        XCTAssertTrue(app.otherElements["hanging.results"].waitForExistence(timeout: 8))
        try shot("zh-Hans-05-hanging-results"); tap("hanging.share")
        XCTAssertTrue(app.staticTexts["code.generated"].waitForExistence(timeout: 8))
        try shot("06-hanging-code")
        launch(["-import"])
        XCTAssertTrue(app.otherElements["hanging.results"].waitForExistence(timeout: 8))
        tap("hanging.align"); XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
    }
    func testSlopeTarget() throws {
        for language in StoreLanguage.allCases {
            launch(["-sim-slope", "1.8", "-mode", "slope", "-uitest-pro"], language: language)
            tap("target.2")
            let delta = app.staticTexts["slope.delta"]
            let predicate = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "0.2", "0,2")
            expectation(for: predicate, evaluatedWith: delta); waitForExpectations(timeout: 8)
            try shot("\(language.rawValue)-03-slope-target")
        }
    }
    func testPaywallAndExpiredInstallRemainMeasurable() throws {
        launch(["-paid-mode", "-paywall"])
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["paywall.trial"].exists)
        XCTAssertTrue(app.buttons["paywall.close"].exists)
        XCTAssertTrue(app.buttons["paywall.restore"].exists); try shot("10-paywall")
        launch(["-expired", "-sim-tilt", "0.21,0.18"])
        XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
        tap("lock"); XCTAssertTrue(app.buttons["save"].exists)
        tap("mode.camera"); acceptSample()
        XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 8))
        tap("mode.level"); tap("mode.camera")
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 8))
    }
    func testFirstLaunchUpgradeOnlyAppearsOnceAndCanBeSkipped() {
        launch(["-uitest-show-first-upgrade"], skipFirstPaywall: false)
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 8))
        tap("paywall.continueFree")
        XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
        app.terminate()
        launch(["-uitest-show-first-upgrade"], fresh: false, skipFirstPaywall: false)
        XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["paywall.title"].exists)
        for args in [["-uitest-pro"], ["-expired"]] {
            app.terminate()
            launch(args + ["-uitest-show-first-upgrade"], skipFirstPaywall: false)
            XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.staticTexts["paywall.title"].exists)
        }
        app.terminate()
        launch(["-uitest-show-first-upgrade"])
        XCTAssertTrue(app.staticTexts["reading.primary"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["paywall.title"].exists)
    }
    func testSamplesAreIndependentAndOnlyCountAfterConfirmation() {
        launch(["-sim-slope", "1.8"])
        tap("mode.camera")
        tapSampleButton("取消")
        XCTAssertTrue(app.staticTexts["reading.primary"].exists)
        tap("mode.camera"); acceptSample()
        XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 8))
        tap("mode.slope"); tap("target.2"); acceptSample()
        let delta = app.staticTexts["slope.delta"]
        let predicate = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "0.2", "0,2")
        expectation(for: predicate, evaluatedWith: delta); waitForExpectations(timeout: 8)
        app.terminate()
        launch(["-sim-slope", "1.8"], fresh: false)
        tap("mode.camera")
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 8))
    }
    func testSixthRecordOpensUpgradeWithoutSamplePrompt() {
        launch()
        tap("lock")
        for _ in 0..<5 { tap("save") }
        tap("save")
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.alerts.count, 0)
        tap("paywall.close"); tap("saved.edit")
        XCTAssertTrue(app.buttons["records.editRecent"].waitForExistence(timeout: 8))
    }
    func testSettingsUpgradeReturnsToSettings() {
        launch(["-settings"])
        tap("settings.paywall")
        XCTAssertTrue(app.staticTexts["paywall.title"].waitForExistence(timeout: 8))
        tap("paywall.close")
        XCTAssertTrue(app.buttons["settings.paywall"].waitForExistence(timeout: 8))
    }
    func testSamplePromptAppearsOnceOverSettings() {
        launch(["-settings"])
        let voice = app.switches["settings.voice"].firstMatch
        XCTAssertTrue(voice.waitForExistence(timeout: 8))
        let toggle = voice.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        toggle.tap()
        tapSampleButton("取消")
        XCTAssertEqual(voice.value as? String, "0")
        toggle.tap()
        acceptSample()
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: voice)
        waitForExpectations(timeout: 8)
    }
    private func acceptSample() {
        tapSampleButton("体验这项功能")
    }
    private func tapSampleButton(_ title: String) {
        let alert = app.alerts.firstMatch
        let buttons = alert.buttons.matching(identifier: title)
        let button = buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertEqual(app.alerts.count, 1)
        XCTAssertEqual(buttons.count, 1, title)
        button.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 8))
    }
    func testOtherScreenshotsAndAutomaticLock() throws {
        launch(["-sim-edge", "0.0", "-locked", "-AppleInterfaceStyle", "Dark"])
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 8)); try shot("02-edge-locked-dark")
        launch(["-demo", "-share"]); XCTAssertTrue(app.buttons["share.export"].waitForExistence(timeout: 8)); try shot("06-share-card")
        launch(["-demo", "-settings"]); try shot("08-settings")
        launch(["-leveling"]); XCTAssertTrue(app.otherElements["leveling.results"].waitForExistence(timeout: 8)); try shot("11-leveling")
        launch(["-sim-tilt", "0.21,0.18", "-settings"])
        let autoLock = app.switches["settings.autoLock"]
        XCTAssertTrue(autoLock.waitForExistence(timeout: 8))
        autoLock.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(autoLock.value as? String, "1"); tap("sheet.done")
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 8))
    }
}
