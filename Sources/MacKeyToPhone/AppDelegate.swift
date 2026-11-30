import AppKit
import CoreBluetooth

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let keyboard = BLEKeyboard(advertisedName: "MacKeyToPhone")
    private lazy var keyTap = KeyTap(keyboard: keyboard)

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let bluetoothLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permissionLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let errorLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let capsLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var toggleItem: NSMenuItem!
    private var capsModeItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.trimIfLarge()
        Log.write("=== MacKeyToPhone 시작 ===")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        buildMenu()
        statusItem.menu = menu

        keyboard.onStatusChange = { [weak self] in self?.statusChanged() }
        keyTap.onToggleRequested = { [weak self] in self?.toggleMode() }
        keyTap.onPermissionGranted = { [weak self] in self?.refreshUI() }

        keyboard.start()
        keyTap.start()
        refreshUI()
    }

    private func buildMenu() {
        menu.delegate = self
        for line in [bluetoothLine, permissionLine, capsLine, errorLine] {
            line.isEnabled = false
            menu.addItem(line)
        }
        menu.addItem(.separator())

        toggleItem = NSMenuItem(title: "", action: #selector(toggleMode), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        capsModeItem = NSMenuItem(title: "Caps Lock(한/A)을 ⌃Space로 보내기", action: #selector(toggleCapsMode), keyEquivalent: "")
        capsModeItem.target = self
        capsModeItem.toolTip = "아이폰에서 Caps Lock으로 한/영이 안 바뀔 때 켜세요. ⌃Space는 일본어 키보드까지 순서대로 돕니다."
        menu.addItem(capsModeItem)

        menu.addItem(.separator())

        let refresh = NSMenuItem(title: "연결 새로고침 (연결됐는데 입력이 안 될 때)", action: #selector(refreshConnection), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)

        let howTo = NSMenuItem(title: "아이폰 연결 방법…", action: #selector(showHowTo), keyEquivalent: "")
        howTo.target = self
        menu.addItem(howTo)

        let permission = NSMenuItem(title: "손쉬운 사용 권한 설정 열기", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        permission.target = self
        menu.addItem(permission)

        let inputMonitoring = NSMenuItem(title: "입력 모니터링 권한 설정 열기", action: #selector(openInputMonitoringSettings), keyEquivalent: "")
        inputMonitoring.target = self
        menu.addItem(inputMonitoring)

        let log = NSMenuItem(title: "로그 보기", action: #selector(openLog), keyEquivalent: "")
        log.target = self
        menu.addItem(log)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "종료", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: 모드 전환

    @objc private func toggleMode() {
        if keyTap.isPhoneMode {
            keyTap.isPhoneMode = false
            Log.write("모드: 맥")
        } else {
            guard keyTap.isRunning else {
                Log.write("폰 모드 거부: 손쉬운 사용 권한 없음")
                NSSound.beep()
                refreshUI()
                return
            }
            guard keyboard.isConnected else {
                Log.write("폰 모드 거부: 아이폰 연결 안 됨")
                NSSound.beep()
                refreshUI()
                return
            }
            keyTap.isPhoneMode = true
            Log.write("모드: 아이폰")
        }
        refreshUI()
    }

    private func statusChanged() {
        // 연결이 끊기면 맥 입력이 막힌 채로 남지 않게 자동으로 맥 모드로 돌아온다
        if !keyboard.isConnected && keyTap.isPhoneMode {
            keyTap.isPhoneMode = false
            Log.write("연결이 끊겨 맥 모드로 복귀")
        }
        refreshUI()
    }

    private func refreshUI() {
        statusItem.button?.title = keyTap.isPhoneMode ? "⌨︎→📱" : "⌨︎ 맥"

        let bt: String
        switch keyboard.bluetoothState {
        case .poweredOn:
            if keyboard.isConnected { bt = "아이폰: 연결됨 ✅" }
            else if keyboard.isLinkedWithoutSubscription { bt = "아이폰: 접속됨, 키보드 준비 중… (안 되면 '연결 새로고침')" }
            else if keyboard.isAdvertising { bt = "아이폰: 연결 대기 중 (광고 중)" }
            else { bt = "블루투스: 준비 중…" }
        case .poweredOff: bt = "블루투스가 꺼져 있습니다"
        case .unauthorized: bt = "블루투스 권한이 없습니다 (시스템 설정 > 개인정보 보호)"
        case .unsupported: bt = "이 맥은 BLE 주변기기 모드를 지원하지 않습니다"
        default: bt = "블루투스: 확인 중…"
        }
        bluetoothLine.title = bt

        permissionLine.title = keyTap.isRunning
            ? "키보드 가로채기: 사용 가능 ✅"
            : "키보드 가로채기: 손쉬운 사용 권한 필요 ⚠️"

        capsLine.title = keyTap.isHardwareCapsLockActive
            ? "한/A 키 감지: 정상 ✅"
            : "한/A 키 감지: 입력 모니터링 권한 필요 (없으면 정확도 떨어짐) ⚠️"
        capsModeItem.state = keyTap.capsLockSendsControlSpace ? .on : .off

        errorLine.title = keyboard.lastError ?? ""
        errorLine.isHidden = keyboard.lastError == nil

        toggleItem.title = keyTap.isPhoneMode
            ? "맥으로 입력하기  (\(KeyTap.toggleDescription))"
            : "아이폰으로 입력하기  (\(KeyTap.toggleDescription))"
    }

    // MARK: 메뉴 동작

    @objc private func showHowTo() {
        let alert = NSAlert()
        alert.messageText = "아이폰 연결 방법"
        alert.informativeText = """
        1. 아이폰: 설정 > 블루투스 > '기타 기기'에서 이 맥(또는 MacKeyToPhone)을 눌러 페어링합니다.
        2. 메뉴 막대에 '아이폰: 연결됨 ✅'이 보이면 \(KeyTap.toggleDescription)를 눌러 아이폰 입력으로 전환합니다.
        3. 다시 \(KeyTap.toggleDescription)를 누르면 맥으로 돌아옵니다.

        한/영 전환 (이중언어 + 일본어 키보드 기준):
        아이폰 설정 > 일반 > 키보드 > 하드웨어 키보드에서
        · '한국어' 배열을 '두벌식'으로 둡니다.
        · 'Caps Lock으로 언어 전환'을 켭니다.
        그러면 맥의 한/A(Caps Lock)를 누를 때 아이폰도 한국어 ↔ 영어만 오갑니다(일본어는 건너뜀).
        일본어로 가려면 Control+Space를 누릅니다.
        한/A로 안 바뀌면 이 메뉴의 'Caps Lock(한/A)을 ⌃Space로 보내기'를 켜 보세요.

        연결은 됐는데 입력이 안 되면 메뉴의 '연결 새로고침'을 눌러 보세요.
        그래도 안 되면 아이폰과 맥 양쪽에서 이 기기를 '등록 해제'한 뒤 다시 페어링하세요.
        """
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func openAccessibilitySettings() {
        _ = KeyTap.hasAccessibilityPermission(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func refreshConnection() {
        keyboard.manualRefresh()
    }

    @objc private func toggleCapsMode() {
        keyTap.capsLockSendsControlSpace.toggle()
        Log.write("Caps Lock 처리: \(keyTap.capsLockSendsControlSpace ? "⌃Space로 보내기" : "Caps Lock 그대로")")
        refreshUI()
    }

    @objc private func openInputMonitoringSettings() {
        CapsLockWatcher.requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(Log.fileURL)
    }

    @objc private func quit() {
        keyTap.isPhoneMode = false
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    /// 메뉴를 열 때마다 권한을 다시 확인한다 (설정에서 방금 허용했을 수 있음)
    func menuWillOpen(_ menu: NSMenu) {
        keyTap.retryHardwareCapsLock()
        refreshUI()
    }
}
