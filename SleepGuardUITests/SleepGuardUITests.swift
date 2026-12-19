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
        if anyway.waitForExistence(timeout: 5) {
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: anyway)
            if XCTWaiter().wait(for: [hittable], timeout: 10) != .completed {
                print("UI-DUMP preflightStartButton not hittable:\n\(app.debugDescription)")
            }
            anyway.tap()
        }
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
    func testCpapLeakAlarm() {
        let app = launch("cpapLeak", extra: ["-cpap"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "送氣中")
        XCTAssertTrue(el(app, "alarmOverlay").waitForExistence(timeout: 60))
        waitLabel(el(app, "alarmTitle"), contains: "兒子：面罩大量漏氣")
    }

    /// 警報畫面直接關掉那台的聲音：警報畫面消失、監控頁標出已關；恢復後異常還在就馬上再響。
    @MainActor
    func testSilenceFromAlarmThenRestore() {
        let app = launch("cpapLeak", extra: ["-cpap", "-ringRecordOnly"])
        startMonitoring(app)
        let overlay = el(app, "alarmOverlay")
        XCTAssertTrue(overlay.waitForExistence(timeout: 60))
        let off = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'alarmSilence-cpap:'")).firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        off.tap()
        let untilStop = app.buttons["silence-untilStop"]
        XCTAssertTrue(untilStop.waitForExistence(timeout: 10))
        untilStop.tap()
        // 兒子那台要多確認一次。
        let confirm = app.buttons["silenceConfirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 10))
        let row = app.buttons["soundRow"]
        waitLabel(row, contains: "已關掉")
        waitLabel(row, contains: "兒子")
        XCTAssertFalse(overlay.waitForExistence(timeout: 15), "關掉聲音後不能再響")
        row.tap()
        let on = app.buttons["soundAllOn"]
        XCTAssertTrue(on.waitForExistence(timeout: 10))
        on.tap()
        XCTAssertTrue(overlay.waitForExistence(timeout: 10))
        waitLabel(el(app, "alarmTitle"), contains: "兒子")
    }

    /// 監控頁全部關掉後，下次開始監控自動恢復。
    @MainActor
    func testSilenceAllResetsOnNextStart() {
        let app = launch("normal", extra: ["-cpap"])
        startMonitoring(app)
        let row = app.buttons["soundRow"]
        waitLabel(row, contains: "開啟中")
        row.tap()
        let all = app.buttons["soundAllOff"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.tap()
        app.buttons["silence-hour1"].tap()
        XCTAssertTrue(app.buttons["silenceConfirm"].waitForExistence(timeout: 10))
        app.buttons["silenceConfirm"].tap()
        XCTAssertTrue(app.buttons["soundCloseButton"].waitForExistence(timeout: 10))
        app.buttons["soundCloseButton"].tap()
        waitLabel(row, contains: "已關掉")
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(row.exists)
        startMonitoring(app)
        waitLabel(row, contains: "開啟中")
    }

    /// 三台版：只記錄的呼吸器（Kevin）在監控頁有自己一列，負責警報的那台照常響。
    @MainActor
    func testRecordOnlyMachineShowsRowAlarmMachineStillAlarms() {
        let app = launch("cpapLeak", extra: ["-cpap", "-cpapExtra"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "送氣中")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "cpapRow").count, 2)
        XCTAssertTrue(app.staticTexts["Kevin（只記錄）"].exists)
        XCTAssertTrue(app.staticTexts["兒子"].exists)
        XCTAssertTrue(el(app, "alarmOverlay").waitForExistence(timeout: 60))
        waitLabel(el(app, "alarmTitle"), contains: "兒子：面罩大量漏氣")
        XCTAssertFalse(el(app, "alarmTitle").label.contains("Kevin"), "只記錄的 Kevin 不能出現在警報畫面")
    }

    /// 每台都只記錄：同樣大量漏氣，呼吸器藍牙不響任何警報。
    @MainActor
    func testRecordOnlyMachinesNeverAlarm() {
        let app = launch("cpapLeak", extra: ["-cpap", "-cpapExtra", "-cpapNoAlarm"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "送氣中")
        XCTAssertTrue(app.staticTexts["兒子（只記錄）"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "cpapRow").count, 2)
        // 漏氣從虛擬 120 秒開始、15 秒就會警報（約實際 14 秒）；等實際 30 秒都不能出現。
        XCTAssertFalse(el(app, "alarmOverlay").waitForExistence(timeout: 30))
    }

    /// 戒指設成只記錄：血氧照樣顯示，血氧過低也不響。
    @MainActor
    func testRingRecordOnlyNeverAlarms() {
        let app = launch("lowSpO2", extra: ["-ringRecordOnly"])
        startMonitoring(app)
        waitLabel(el(app, "spo2Value"), contains: "8")
        // 血氧 86% 從虛擬 100 秒開始、10 秒就會警報（約實際 11 秒）；等實際 30 秒都不能出現。
        XCTAssertFalse(el(app, "alarmOverlay").waitForExistence(timeout: 30))
    }

    /// Kevin 那台斷線（也開著警報）時，兒子那台拔面罩照樣響，而且畫面標出是兒子。
    @MainActor
    func testOtherMachineAlarmsWhileOneLost() {
        let app = launch("cpapLeak", extra: ["-cpap", "-cpapExtra", "-cpapExtraAlarms", "-cpapExtraLost"])
        startMonitoring(app)
        XCTAssertTrue(el(app, "alarmOverlay").waitForExistence(timeout: 60))
        waitLabel(el(app, "alarmTitle"), contains: "兒子：面罩大量漏氣")
    }

    /// 按「測試警報音」後 3 秒內呼吸器開始警報：測試音結束時不能把真的警報聲停掉。
    /// `-testAlarmRace` 讓 App 在第一個警報響起前一刻自動按一次測試警報音（模擬家長剛好在試聲音）。
    @MainActor
    func testTestSoundDoesNotSilenceCpapAlarm() {
        let app = launch("cpapLeak", extra: ["-cpap", "-testAlarmRace"])
        startMonitoring(app)
        XCTAssertTrue(el(app, "alarmOverlay").waitForExistence(timeout: 60))
        let log = el(app, "alarmSoundLog")
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        sleep(6) // 測試音的 3 秒計時一定已經結束
        XCTAssertTrue(el(app, "alarmOverlay").exists)
        XCTAssertTrue(log.label.hasPrefix("start:urgent"), "警報畫面還在，聲音卻是：\(log.label)")
    }

    /// 監控中點某台呼吸器 → 即時數據頁：全部數值、最近 10 分鐘折線、更新時間，還能進這台的設定。
    @MainActor
    func testCpapLivePage() {
        let app = launch("cpapLeak", extra: ["-cpap", "-cpapNoAlarm"])
        startMonitoring(app)
        let row = el(app, "cpapRow")
        waitLabel(row, contains: "送氣中")
        row.tap()
        XCTAssertTrue(el(app, "cpapLivePage").waitForExistence(timeout: 10))
        waitLabel(el(app, "live_leak"), contains: "L/min")
        waitLabel(el(app, "live_maskPressure"), contains: "cmH₂O")
        waitLabel(el(app, "live_tidalVolume"), contains: "mL")
        waitLabel(el(app, "cpapLiveAge"), contains: "秒前")
        // 清單只畫出畫面內的列：折線圖與設定入口在下方，要先往上滑。
        XCTAssertTrue(swipeUntil(app, "cpapLiveChart"))
        let settings = el(app, "cpapLiveSettings")
        XCTAssertTrue(swipeUntil(app, "cpapLiveSettings"))
        settings.tap()
        // 監控中：最上方說明為什麼不能改；整頁停用（按不到），警報開關被往下推，只確認滑下去畫得出來。
        XCTAssertTrue(el(app, "cpapMachineLocked").waitForExistence(timeout: 10))
        let toggle = el(app, "machineAlarmToggle")
        for _ in 0..<6 where !toggle.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(toggle.exists)
    }

    /// 紀錄頁：同一晚可以切換看 Kevin 的呼吸器紀錄。
    @MainActor
    func testNightSwitchesPerson() {
        let app = launch("normal", extra: ["-seedNight", "cpapMulti", "-cpap"])
        app.tabBars.buttons["紀錄"].tap()
        let row = app.buttons["nightRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        waitLabel(row, contains: "Kevin")
        waitLabel(row, contains: "兒子")
        XCTAssertEqual(app.buttons.matching(identifier: "nightRow").count, 1, "附檔不能變成另一晚")
        row.tap()
        // 主檔只有血氧＋插座：分頁叫「血氧／插座」，顯示血氧圖。
        XCTAssertTrue(el(app, "nightChart").waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["血氧／插座"].exists)
        let kevin = app.buttons["Kevin"]
        XCTAssertTrue(kevin.waitForExistence(timeout: 10))
        kevin.tap()
        XCTAssertTrue(el(app, "cpapCharts").waitForExistence(timeout: 20))
        XCTAssertFalse(el(app, "nightChart").exists, "呼吸器附檔不顯示血氧圖")
        app.buttons["兒子"].tap()
        XCTAssertTrue(el(app, "cpapCharts").waitForExistence(timeout: 20))
        app.buttons["血氧／插座"].tap()
        XCTAssertTrue(el(app, "nightChart").waitForExistence(timeout: 20))
    }

    @MainActor
    func testCpapNightShowsSummary() {
        let app = launch("normal", extra: ["-seedNight", "cpap"])
        app.tabBars.buttons["紀錄"].tap()
        let row = app.buttons["nightRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let summary = el(app, "cpapSummary")
        XCTAssertTrue(summary.waitForExistence(timeout: 20))
        waitLabel(summary, contains: "面罩漏氣警報 1 次")
        XCTAssertTrue(el(app, "cpapCharts").waitForExistence(timeout: 10))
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
        openDevice(app, "deviceRing")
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
        openDevice(app, "deviceRing")
        let again = el(app, "urgentSoundPicker")
        scrollTo(again, in: app)
        waitText(again, contains: "小鳥")
    }

    /// 呼吸器自己算的前一晚報告：即時頁顯示；停止監控後單台設定頁仍看得到（假報告 6 小時 12 分、AHI 2.4）。
    @MainActor
    func testCpapReportShown() {
        let app = launch("cpapLeak", extra: ["-cpap", "-cpapNoAlarm"])
        startMonitoring(app)
        let row = el(app, "cpapRow")
        waitLabel(row, contains: "送氣中")
        row.tap()
        XCTAssertTrue(el(app, "cpapLivePage").waitForExistence(timeout: 10))
        XCTAssertTrue(swipeUntil(app, "report_ahi"))
        waitLabel(el(app, "report_ahi"), contains: "2.4")
        XCTAssertTrue(swipeUntil(app, "cpapReportAge"))
        waitLabel(el(app, "cpapReportAge"), contains: "讀取")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openDevice(app, "deviceCpap")
        let first = app.buttons.matching(identifier: "cpapMachineRow").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(swipeUntil(app, "report_usage"))
        waitLabel(el(app, "report_usage"), contains: "6 小時 12 分")
    }

    // MARK: - 今晚誰戴戒指

    /// 選 Kevin 戴戒指：血氧警報寫「血氧戒指（Kevin）」、紀錄列寫「血氧：Kevin」，重開 App 還記得。
    @MainActor
    func testRingWearerChosen() {
        // `-seedNight plugOnly` 先清空測試紀錄夾（只留一晚沒戒指的假紀錄）；UI 測試時鐘從 0 起算，這晚會排在最後。
        var app = launch("lowSpO2", extra: ["-seedNight", "plugOnly"])
        let picker = app.segmentedControls["ringWearerPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.buttons["Kevin"].tap()
        startMonitoring(app)
        let overlay = el(app, "alarmOverlay")
        XCTAssertTrue(overlay.waitForExistence(timeout: 60))
        waitLabel(el(app, "alarmTitle"), contains: "血氧戒指（Kevin）")
        app.buttons["ackButton"].tap()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 10))
        let stop = app.buttons["stopButton"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        stop.tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        app.tabBars.buttons["紀錄"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'nightRow' AND label CONTAINS '血氧：Kevin'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "紀錄列沒有「血氧：Kevin」")
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-scenario", "normal"]
        app.launch()
        let again = app.segmentedControls["ringWearerPicker"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(again.buttons["Kevin"].isSelected)
    }

    /// 血氧門檻分人：改 Kevin 的不影響兒子的。
    @MainActor
    func testThresholdsPerWearer() {
        let app = launch("normal")
        app.tabBars.buttons["設定"].tap()
        let who = app.segmentedControls["thresholdWearerPicker"]
        XCTAssertTrue(swipeUntil(app, "thresholdWearerPicker"))
        who.buttons["Kevin"].tap()
        let stepper = el(app, "spo2LowStepper")
        XCTAssertTrue(stepper.waitForExistence(timeout: 10))
        waitLabel(stepper, contains: "90")
        stepper.buttons.element(boundBy: 0).tap()   // 減 1
        waitLabel(stepper, contains: "89")
        who.buttons["兒子"].tap()
        waitLabel(stepper, contains: "90")
    }

    // MARK: - 家裡電腦（電腦中繼；假電腦 -hubFake ok|down|badpass，不連網路）

    /// 把兒子那台改成「由家裡電腦連線」→ 監控列出現送氣中、即時頁有數值與前一晚報告。
    @MainActor
    func testHubMachineMonitors() {
        let app = launch("normal", extra: ["-cpap", "-cpapNoAlarm", "-hubFake", "ok"])
        openDevice(app, "deviceCpap")
        let first = app.buttons.matching(identifier: "cpapMachineRow").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(swipeUntil(app, "cpapLinkHub"))
        let link = app.switches["cpapLinkHub"]
        XCTAssertEqual(link.value as? String, "0")
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: link)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 10), .completed)
        app.tabBars.buttons["監控"].tap()
        startMonitoring(app)
        let row = el(app, "cpapRow")
        waitLabel(row, contains: "送氣中")
        row.tap()
        XCTAssertTrue(el(app, "cpapLivePage").waitForExistence(timeout: 10))
        waitLabel(el(app, "live_maskPressure"), contains: "8")
        XCTAssertTrue(swipeUntil(app, "report_ahi"))
        waitLabel(el(app, "report_ahi"), contains: "2.4")
    }

    /// 手機看到的藍牙名稱沒有序號時，可以選「這台是電腦上的哪一台」（清單向電腦要）。
    @MainActor
    func testHubPickMachine() {
        let app = launch("normal", extra: ["-cpap", "-cpapNoAlarm", "-hubFake", "ok"])
        openDevice(app, "deviceCpap")
        let first = app.buttons.matching(identifier: "cpapMachineRow").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(swipeUntil(app, "cpapLinkHub"))
        let link = app.switches["cpapLinkHub"]
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let pick = app.buttons["cpapHubPick"]
        XCTAssertTrue(pick.waitForExistence(timeout: 10))
        pick.tap()
        let other = app.buttons["222222"]
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        other.tap()
        let chosen = NSPredicate(format: "label CONTAINS '222222' OR value CONTAINS '222222'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: pick)], timeout: 10), .completed)
    }

    /// 家裡電腦連不到：監控列寫「連不到家裡電腦」，而且照斷線規則響警報（不會默默沒資料）。
    @MainActor
    func testHubDownAlarms() {
        let app = launch("normal", extra: ["-cpap", "-cpapHub", "-hubFake", "down"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "連不到家裡電腦")
        XCTAssertTrue(el(app, "alarmOverlay").waitForExistence(timeout: 60))
        waitLabel(el(app, "alarmTitle"), contains: "兒子：連不到家裡電腦")
    }

    /// 只填 Gist ID、密碼不對：狀態要一直寫「家裡電腦密碼不對」，Gist 冷卻期間不可改說「還沒設定位址」。
    @MainActor
    func testHubGistBadPasswordStays() {
        let app = launch("normal", extra: ["-cpap", "-cpapNoAlarm", "-cpapHub", "-hubFake", "badpassgist"])
        startMonitoring(app)
        let row = el(app, "cpapRow")
        waitLabel(row, contains: "家裡電腦密碼不對")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(row.label.contains("家裡電腦密碼不對"), row.label)
    }

    /// 密碼和電腦設的不一樣：設定頁「測試連線」寫出「家裡電腦密碼不對」。
    @MainActor
    func testHubBadPassword() {
        let app = launch("normal", extra: ["-hubFake", "badpass"])
        app.tabBars.buttons["設定"].tap()
        let link = el(app, "hubSettingsLink")
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(swipeUntil(app, "hubTestButton"))
        el(app, "hubTestButton").tap()
        waitLabel(el(app, "hubTestResult"), contains: "家裡電腦密碼不對")
    }

    /// 電腦那台的夜間紀錄由電腦存到 OneDrive：手機停止監控後不再上傳它。
    @MainActor
    func testHubMachineNotUploaded() {
        let app = launch("normal", extra: ["-cpap", "-cpapHub", "-hubFake", "ok", "-uploadReady"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "送氣中")
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "成功")
        let log = el(app, "uploadLog")
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        XCTAssertFalse(log.label.contains("-111111"), "電腦那台由電腦存檔，手機不能再上傳：\(log.label)")
    }

    /// 上班時沒開監控也能看：呼吸器設定頁點電腦那台「看即時數據」→ 有數值與報告，不響警報。
    @MainActor
    func testHubViewWithoutMonitoring() {
        let app = launch("normal", extra: ["-cpap", "-cpapHub", "-hubFake", "ok"])
        openDevice(app, "deviceCpap")
        let first = app.buttons.matching(identifier: "cpapMachineRow").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(swipeUntil(app, "cpapViewLive"))
        el(app, "cpapViewLive").tap()
        XCTAssertTrue(el(app, "cpapLivePage").waitForExistence(timeout: 10))
        waitLabel(el(app, "live_maskPressure"), contains: "8")
        XCTAssertTrue(swipeUntil(app, "report_ahi"))
        waitLabel(el(app, "report_ahi"), contains: "2.4")
        XCTAssertFalse(el(app, "alarmOverlay").exists)
    }

    /// 在清單裡往上滑，直到看到 id（最多滑 6 次）。
    @MainActor
    private func swipeUntil(_ app: XCUIApplication, _ id: String) -> Bool {
        let e = el(app, id)
        for _ in 0..<6 {
            if e.waitForExistence(timeout: 2), e.isHittable { return true }
            app.swipeUp()
        }
        return e.exists
    }

    /// 設定頁最上方「裝置」區：點某個裝置進它的頁面。
    @MainActor
    private func openDevice(_ app: XCUIApplication, _ id: String) {
        app.tabBars.buttons["設定"].tap()
        let link = el(app, id)
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
    }

    /// 裝置區列出戒指、插座、呼吸器（已配對 2/3 台）。
    @MainActor
    func testDevicesSectionListsAll() {
        let app = launch("normal", extra: ["-cpap", "-cpapExtra"])
        app.tabBars.buttons["設定"].tap()
        XCTAssertTrue(el(app, "deviceRing").waitForExistence(timeout: 10))
        XCTAssertTrue(el(app, "devicePlug").exists)
        waitLabel(el(app, "deviceCpap"), contains: "2/3")
    }

    /// 呼吸器清單 → 點 Kevin → 打開「響警報」→ 回清單那一列寫「響警報」。
    @MainActor
    func testMachineDetailTogglesAlarm() {
        let app = launch("normal", extra: ["-cpap", "-cpapExtra"])
        openDevice(app, "deviceCpap")
        let rows = app.buttons.matching(identifier: "cpapMachineRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 2)
        let kevin = rows.containing(NSPredicate(format: "label CONTAINS %@", "Kevin")).firstMatch
        waitLabel(kevin, contains: "只記錄")
        kevin.tap()
        let toggle = app.switches["machineAlarmToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(el(app, "machineUrgentSound").waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        let again = app.buttons.matching(identifier: "cpapMachineRow")
            .containing(NSPredicate(format: "label CONTAINS %@", "Kevin")).firstMatch
        waitLabel(again, contains: "響警報")
        XCTAssertTrue(el(app, "cpapAddButton").exists)
    }

    /// 戒指頁關掉「響警報」：重開 App 仍是關的。
    @MainActor
    func testRingAlarmToggleInDevicePage() {
        var app = launch("normal")
        openDevice(app, "deviceRing")
        let toggle = app.switches["ringAlarmToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-scenario", "normal"]
        app.launch()
        openDevice(app, "deviceRing")
        let again = app.switches["ringAlarmToggle"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertEqual(again.value as? String, "0")
    }

    @MainActor
    private func openUploadSettings(_ app: XCUIApplication) {
        app.tabBars.buttons["設定"].tap()
        let link = el(app, "uploadSettingsLink")
        scrollTo(link, in: app)
        link.tap()
        XCTAssertTrue(el(app, "uploadStatus").waitForExistence(timeout: 10))
    }

    /// 上傳到 Google Drive：開關關著不傳；金鑰錯誤顯示原因；金鑰正確可連線；停止監控時上傳當晚紀錄（假上傳器）。
    @MainActor
    func testUploadSettingsAndUploadOnStop() {
        let app = launch("normal")
        startMonitoring(app)
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))

        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "尚未上傳")   // 開關關著：完全沒上傳

        let appsScript = app.buttons["Apps Script（進階）"]
        XCTAssertTrue(appsScript.waitForExistence(timeout: 10))
        appsScript.tap()
        let toggle = el(app, "uploadEnabledToggle")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        let url = el(app, "uploadURLField")
        url.tap()
        url.typeText("https://example.invalid/exec")
        let key = el(app, "uploadKeyField")
        key.tap()
        key.typeText("wrong")
        el(app, "uploadTestButton").tap()
        waitLabel(el(app, "uploadStatus"), contains: "連線失敗：金鑰錯誤")

        // 先刪掉 wrong（5 個字）再輸入 test-key。
        key.tap()
        key.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "test-key")
        el(app, "uploadTestButton").tap()
        waitLabel(el(app, "uploadStatus"), contains: "連線成功")

        // iOS 若仍跳出「儲存密碼」提示，按掉它（系統語言可能是英文或中文）。
        for label in ["Not Now", "現在不要", "以後再說"] where app.buttons[label].exists { app.buttons[label].tap() }
        app.navigationBars.buttons.element(boundBy: 0).tap()   // 回設定首頁（確保鍵盤已收起、分頁列可點）
        XCTAssertTrue(el(app, "uploadSettingsLink").waitForExistence(timeout: 10))
        app.tabBars.buttons["監控"].tap()
        startMonitoring(app)
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "上次上傳")
        waitLabel(el(app, "uploadStatus"), contains: "成功")
    }

    /// 對照組：兒子那台開著上傳，停止監控就會上傳主紀錄和兒子那台的附檔（代號 111111）。
    @MainActor
    func testAlarmMachineUploadOnUploadsNight() {
        let app = launch("cpapLeak", extra: ["-cpap", "-uploadReady"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "送氣中")
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "成功")
        waitLabel(el(app, "uploadLog"), contains: "-111111")
    }

    /// 兒子那台關掉上傳：它的呼吸器紀錄不能上雲；主紀錄（血氧＋插座）照上傳總開關照傳。
    @MainActor
    func testAlarmMachineUploadOffKeepsNightLocal() {
        let app = launch("cpapLeak", extra: ["-cpap", "-uploadReady", "-cpapNoUpload"])
        startMonitoring(app)
        waitLabel(el(app, "cpapRow"), contains: "送氣中")
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "成功")
        let log = el(app, "uploadLog")
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        XCTAssertFalse(log.label.contains("-111111"), "關掉上傳的那台不能上雲：\(log.label)")
    }

    /// 資料夾方式：停止監控後把當晚紀錄寫進選好的 Google Drive 資料夾（假寫入器，資料夾「紀錄」）。
    @MainActor
    func testFolderUploadWritesNight() {
        let app = launch("normal", extra: ["-uploadFolderReady"])
        startMonitoring(app)
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "成功")
        waitLabel(el(app, "uploadFolderName"), contains: "紀錄")
    }

    /// 資料夾失效（被刪、權限沒了）：狀態寫「請重新選擇資料夾」，警報照常。
    @MainActor
    func testFolderFailureShowsReason() {
        let app = launch("lowSpO2", extra: ["-uploadFolderBroken"])
        startMonitoring(app)
        let overlay = el(app, "alarmOverlay")
        XCTAssertTrue(overlay.waitForExistence(timeout: 60))
        app.buttons["ackButton"].tap()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 10))
        let stop = app.buttons["stopButton"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        stop.tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        openUploadSettings(app)
        waitLabel(el(app, "uploadStatus"), contains: "請重新選擇資料夾")
    }

    /// 「寫入測試檔」按鈕：選好資料夾後可以先試寫一個小檔。
    @MainActor
    func testFolderTestButton() {
        let app = launch("normal", extra: ["-uploadFolderReady"])
        openUploadSettings(app)
        let button = el(app, "uploadFolderTestButton")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        // Google Drive 不給選資料夾（實機）：選項改叫「雲端資料夾」。
        XCTAssertTrue(app.buttons["雲端資料夾（OneDrive 等）"].exists)
        button.tap()
        waitLabel(el(app, "uploadStatus"), contains: "寫入成功")
    }

    /// 監控中 App 被關掉：重開後提示「意外中斷」。一按開始就已建檔，所以不到第一個 5 分鐘被關掉也有紀錄可指。
    @MainActor
    func testInterruptedMonitoringShowsNoticeOnRelaunch() {
        let app = launch("normal")
        startMonitoring(app)
        app.terminate()

        let again = XCUIApplication()
        again.launchArguments = ["-uitest", "-scenario", "normal"]   // 不重設：要讀到上次留下的監控標記
        again.launch()
        let notice = el(again, "interruptedNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        waitLabel(notice, contains: "最後紀錄到")
        again.buttons["dismissInterruptedButton"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: notice)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed)
    }
}
