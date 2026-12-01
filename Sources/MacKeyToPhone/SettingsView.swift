import AppKit
import ServiceManagement
import SwiftUI

final class SettingsWindowController {
    private var window: NSWindow?

    func show(state: AppState) {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(state: state))
            let window = NSWindow(contentViewController: hosting)
            window.title = "MacKeyToPhone 설정"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    @AppStorage(KeyTap.capsAsControlSpaceKey) private var capsSendsControlSpace = false
    @AppStorage(HUD.enabledKey) private var showHUD = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                header
            }

            Section("입력 전환") {
                LabeledContent("전환 단축키") {
                    ShortcutRecorder(state: state)
                }
                Toggle("전환할 때 화면에 표시", isOn: $showHUD)
                Toggle("로그인할 때 자동으로 실행", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                Picker("한/A 키를 누르면", selection: $capsSendsControlSpace) {
                    Text("한국어 ↔ 영어").tag(false)
                    Text("다음 키보드로 (⌃Space)").tag(true)
                }
            } header: {
                Text("한/영 전환")
            } footer: {
                Text("""
                아이폰의 '이중 언어' 자동 감지는 화면 키보드 전용이라 외장 키보드에서는 동작하지 않습니다. \
                영어를 치려면 아이폰 설정 > 일반 > 키보드 > 키보드에 '영어'를 추가하고, \
                하드웨어 키보드 설정에서 'Caps Lock으로 언어 전환'을 켜 두세요.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section("권한") {
                PermissionRow(title: "손쉬운 사용", detail: "맥 키 입력을 가로채는 데 필요",
                              ok: state.accessibilityOK, action: state.actions.openAccessibility)
                PermissionRow(title: "입력 모니터링", detail: "한/A 키를 정확히 읽는 데 필요 · 켠 뒤 앱을 다시 시작해야 적용",
                              ok: state.inputMonitoringOK, action: state.actions.openInputMonitoring,
                              relaunch: state.actions.relaunch)
                if !state.accessibilityOK || !state.inputMonitoringOK {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("이미 켜져 있는데 계속 ⚠️가 보이면")
                            Text("업데이트로 앱 서명이 바뀌어 예전 기록이 남은 것입니다. 초기화 → 시스템 설정에서 다시 켜기 → '다시 시작' 순서로 해 주세요.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("권한 초기화") { state.actions.resetPermissions() }
                    }
                }
            }

            Section("문제 해결") {
                HStack {
                    Text("연결됐는데 입력이 안 될 때")
                    Spacer()
                    Button("연결 새로고침") { state.actions.refreshConnection() }
                }
                HStack {
                    Text("문제를 알려줄 때 필요한 기록")
                    Spacer()
                    Button("로그 열기") { state.actions.openLog() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 640)
        .onReceive(timer) { _ in state.actions.refreshPermissions() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text("MacKeyToPhone").font(.title3.weight(.semibold))
                HStack(spacing: 6) {
                    Circle().fill(linkColor).frame(width: 8, height: 8)
                    Text(state.linkTitle).foregroundStyle(.secondary)
                }
                .font(.callout)
                Text("아이폰 블루투스 목록 이름: \(state.macBluetoothName)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Text(state.isPhoneMode ? "아이폰 입력 중" : "맥 입력 중")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(state.isPhoneMode ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12)))
        }
        .padding(.vertical, 4)
    }

    private var linkColor: Color {
        switch state.link {
        case .connected: return .green
        case .linking, .starting: return .orange
        case .waiting: return .gray
        default: return .red
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "설정 실패: \(error.localizedDescription) (앱을 응용 프로그램 폴더로 옮긴 뒤 다시 시도하세요)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let ok: Bool
    let action: () -> Void
    var relaunch: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !ok {
                Button("설정 열기", action: action)
                if let relaunch {
                    Button("다시 시작", action: relaunch)
                }
            }
        }
    }
}

/// 버튼을 누르고 원하는 조합을 누르면 단축키가 바뀐다. Esc는 취소.
private struct ShortcutRecorder: View {
    @ObservedObject var state: AppState
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Button(action: toggle) {
                    Text(recording ? "새 단축키 입력…" : state.shortcut.displayString)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .frame(minWidth: 110)
                }
                .buttonStyle(.bordered)
                .tint(recording ? Color.accentColor : nil)

                if state.shortcut != .default && !recording {
                    Button("기본값") { state.shortcut = .default }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.orange)
            }
        }
        .onDisappear { stop() }
    }

    private func toggle() {
        recording ? stop() : start()
    }

    private func start() {
        hint = "Esc를 누르면 취소"
        recording = true
        state.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stop()
                return nil
            }
            let shortcut = Shortcut(event: event)
            guard shortcut.hasPrimaryModifier else {
                NSSound.beep()
                hint = "⌃ ⌥ ⌘ 중 하나 이상과 함께 누르세요"
                return nil
            }
            state.shortcut = shortcut
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        hint = nil
        state.isRecordingShortcut = false
    }
}
