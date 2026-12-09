import XCTest

/// UI 測試一律用假裝置（launch argument `-uitest`、`-scenario <名稱>`），時間加速 10 倍。
/// 等待一律用 waitForExistence / expectation，不用固定 sleep；雲端模擬器常慢，等待要寬鬆。
final class SleepGuardUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ scenario: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-scenario", scenario, "-resetSettings"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func waitLabel(_ e: XCUIElement, contains text: String, timeout: TimeInterval = 30,
                           file: StaticString = #filePath, line: UInt = #line) {
        let p = NSPredicate(format: "label CONTAINS %@", text)
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: p, object: e)], timeout: timeout)
        XCTAssertEqual(result, .completed, "「\(e.label)」不含「\(text)」", file: file, line: line)
    }

    @MainActor
    private func startMonitoring(_ app: XCUIApplication) {
        let start = app.buttons["startButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        start.tap()
        let anyway = app.buttons["preflightStartButton"]
        if anyway.waitForExistence(timeout: 5) { anyway.tap() }
        XCTAssertTrue(app.buttons["stopButton"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testStartShowsReadings() {
        let app = launch("normal")
        startMonitoring(app)
        let spo2 = el(app, "spo2Value")
        XCTAssertTrue(spo2.waitForExistence(timeout: 10))
        waitLabel(spo2, contains: "9")
        waitLabel(el(app, "ringStatus"), contains: "配戴中")
        waitLabel(el(app, "therapyStatus"), contains: "送氣中")
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testLowSpO2ShowsAlarmAndAck() {
        let app = launch("lowSpO2")
        startMonitoring(app)
        let overlay = el(app, "alarmOverlay")
        XCTAssertTrue(overlay.waitForExistence(timeout: 40))
        waitLabel(el(app, "alarmTitle"), contains: "血氧")
        app.buttons["ackButton"].tap()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testMaskOffAlarm() {
        let app = launch("maskOff")
        startMonitoring(app)
        XCTAssertTrue(el(app, "alarmOverlay").waitForExistence(timeout: 60))
        waitLabel(el(app, "alarmTitle"), contains: "呼吸器停止送氣")
    }

    @MainActor
    func testSettingsPersist() {
        var app = launch("normal")
        app.tabBars.buttons["設定"].tap()
        let stepper = el(app, "spo2LowStepper")
        XCTAssertTrue(stepper.waitForExistence(timeout: 10))
        waitLabel(stepper, contains: "90")
        stepper.buttons.element(boundBy: 0).tap()   // 減 1
        waitLabel(stepper, contains: "89")
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-scenario", "normal"]
        app.launch()
        app.tabBars.buttons["設定"].tap()
        waitLabel(el(app, "spo2LowStepper"), contains: "89")
    }

    @MainActor
    private func scrollTo(_ e: XCUIElement, in app: XCUIApplication) {
        // Form 是延遲建立的清單：畫面外的列還不存在，要邊捲邊找。
        _ = app.tabBars.firstMatch.waitForExistence(timeout: 10)
        for _ in 0..<15 where !(e.exists && e.isHittable) { app.swipeUp() }
        XCTAssertTrue(e.waitForExistence(timeout: 5))
    }

    @MainActor
    private func waitText(_ e: XCUIElement, contains text: String, timeout: TimeInterval = 15,
                          file: StaticString = #filePath, line: UInt = #line) {
        let p = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: p, object: e)], timeout: timeout)
        XCTAssertEqual(result, .completed, "「\(e.label)／\(String(describing: e.value))」不含「\(text)」", file: file, line: line)
    }

    @MainActor
    func testHistoryShowsNightChart() {
        let app = launch("normal", extra: ["-seedNight"])
        app.tabBars.buttons["紀錄"].tap()
        let row = app.buttons["nightRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(el(app, "nightChart").waitForExistence(timeout: 20))
        let alarm = el(app, "alarmRow")
        XCTAssertTrue(alarm.waitForExistence(timeout: 10))
        waitText(alarm, contains: "血氧過低")
    }

    @MainActor
    func testPlugOnlyNightStillShowsTherapyBand() {
        let app = launch("normal", extra: ["-seedNight", "plugOnly"])
        app.tabBars.buttons["紀錄"].tap()
        let row = app.buttons["nightRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let msg = el(app, "nightChartMessage")
        XCTAssertTrue(msg.waitForExistence(timeout: 20))
        waitText(msg, contains: "這晚沒有血氧資料")
        XCTAssertTrue(el(app, "nightChart").waitForExistence(timeout: 10))
        waitText(el(app, "alarmRow"), contains: "呼吸器停止送氣")
    }

    @MainActor
    func testAlarmSoundChoicePersists() {
        var app = launch("normal")
        app.tabBars.buttons["設定"].tap()
        let picker = el(app, "urgentSoundPicker")
        scrollTo(picker, in: app)
        waitText(picker, contains: "原本的嗶聲")
        picker.tap()
        let option = app.buttons["小鳥（較柔和）"]
        XCTAssertTrue(option.waitForExistence(timeout: 10))
        option.tap()
        waitText(picker, contains: "小鳥")
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-scenario", "normal"]
        app.launch()
        app.tabBars.buttons["設定"].tap()
        let again = el(app, "urgentSoundPicker")
        scrollTo(again, in: app)
        waitText(again, contains: "小鳥")
    }
}
