import SleepGuardCore
import SwiftUI

struct MonitorView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let notice = model.interruptedNotice {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(notice, systemImage: "exclamationmark.octagon.fill")
                                .font(.callout)
                                .foregroundStyle(.red)
                                .accessibilityIdentifier("interruptedNotice")
                            Button("知道了") { model.dismissInterruptedNotice() }
                                .font(.callout.bold())
                                .accessibilityIdentifier("dismissInterruptedButton")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }
                    ForEach(model.warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    HStack(spacing: 12) {
                        tile(title: "血氧", value: spo2Text, id: "spo2Value", tint: spo2Tint)
                        tile(title: "心率", value: hrText, id: "hrValue", tint: .primary)
                    }
                    statusRow(icon: "circle.circle", title: "戒指", value: model.ringStatusText,
                              extra: batteryText, id: "ringStatus")
                    statusRow(icon: "wind", title: "呼吸器", value: therapyText,
                              extra: wattsText, id: "therapyStatus")
                    if model.settings.cpapEnabled {
                        statusRow(icon: "lungs", title: "呼吸器藍牙", value: model.cpapStatusText,
                                  extra: cpapValueText, id: "cpapStatus")
                        // 只記錄的呼吸器（Kevin、太太）：只顯示狀態，不會響警報。
                        ForEach(model.cpapRows) { row in
                            statusRow(icon: "lungs", title: "\(row.name)（只記錄）", value: row.status,
                                      extra: row.value, id: "cpapRow")
                        }
                    }
                    if model.isMonitoring {
                        Text(lastSeenText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("lastSeen")
                    }
                    if !model.snapshot.active.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("目前狀況").font(.headline)
                            ForEach(model.snapshot.active, id: \.self) { k in
                                Label(k.title, systemImage: k.level == .reminder ? "info.circle" : "bell.fill")
                                    .foregroundStyle(k.level == .reminder ? Color.secondary : Color.red)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 24)
                    if model.isMonitoring {
                        Button(role: .destructive) { model.stop() } label: {
                            Text("停止監控").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("stopButton")
                    } else {
                        Button { model.requestStart() } label: {
                            Text("開始監控").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("startButton")
                    }
                }
                .padding()
            }
            .navigationTitle("睡眠守護")
        }
    }

    // MARK: -

    private var reading: RingReading? {
        guard model.isMonitoring, let r = model.snapshot.lastReading,
              let at = model.snapshot.lastReadingAt, model.now - at < 10 || model.now == 0 else { return nil }
        return r
    }

    private var cpapValueText: String? {
        guard model.isMonitoring, let s = model.snapshot.lastCpap,
              let at = model.snapshot.lastCpapAt, model.now - at < 10 || model.now == 0 else { return nil }
        return s.displayText
    }

    private var spo2Text: String {
        guard let r = reading, r.isWorn, r.spo2Valid else { return "--" }
        return "\(r.spo2)%"
    }

    private var spo2Tint: Color {
        guard let r = reading, r.spo2Valid else { return .secondary }
        if r.spo2 < model.settings.spo2Crit { return .red }
        if r.spo2 < model.settings.spo2Low { return .orange }
        return .green
    }

    private var hrText: String {
        guard let r = reading, r.isWorn, r.spo2Valid, r.heartRate > 0 else { return "--" }
        return "\(r.heartRate)"
    }

    private var batteryText: String? {
        model.snapshot.lastReading.map { "電量 \($0.battery)%" }
    }

    private var therapyText: String {
        guard model.settings.plugEnabled else { return "未啟用插座偵測" }
        guard model.isMonitoring else { return "未監控" }
        switch model.snapshot.therapy {
        case .running: return "送氣中"
        case .stopped: return "已停止送氣"
        case .unreachable: return "插座連不上"
        case .unknown: return model.plugError ?? "偵測中"
        }
    }

    private var wattsText: String? {
        guard model.isMonitoring, let w = model.snapshot.watts else { return nil }
        return String(format: "%.1f W", w)
    }

    private var lastSeenText: String {
        guard let at = model.snapshot.lastReadingAt else { return "尚未收到戒指資料" }
        return "最後收到戒指資料：\(max(0, Int(model.now - at))) 秒前"
    }

    private func tile(title: String, value: String, id: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 52, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func statusRow(icon: String, title: String, value: String, extra: String?, id: String) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 28)
            Text(title).font(.headline)
            Spacer()
            VStack(alignment: .trailing) {
                Text(value).accessibilityIdentifier(id)
                if let extra { Text(extra).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct PreflightView: View {
    let items: [PreflightItem]
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("開始前請確認") {
                    ForEach(items) { item in
                        HStack(alignment: .top) {
                            Image(systemName: icon(item.ok)).foregroundStyle(color(item.ok))
                            VStack(alignment: .leading) {
                                Text(item.title)
                                Text(item.detail).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    Button { onStart() } label: {
                        Text(items.contains { $0.ok == false } ? "仍然開始監控" : "開始監控")
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("preflightStartButton")
                }
            }
            .navigationTitle("監控前檢查")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消", action: onCancel) } }
        }
    }

    private func icon(_ ok: Bool?) -> String {
        switch ok {
        case true?: "checkmark.circle.fill"
        case false?: "xmark.octagon.fill"
        case nil: "hand.raised.fill"
        }
    }

    private func color(_ ok: Bool?) -> Color {
        switch ok {
        case true?: .green
        case false?: .red
        case nil: .orange
        }
    }
}
