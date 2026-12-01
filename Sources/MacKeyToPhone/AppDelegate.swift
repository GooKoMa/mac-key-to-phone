import AppKit
import Combine
import CoreBluetooth
import IOBluetooth

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let keyboard = BLEKeyboard(advertisedName: "MacKeyToPhone")
    private lazy var keyTap = KeyTap(keyboard: keyboard)
    private let state = AppState()
    private let hud = HUD()
    private let settings = SettingsWindowController()

    private var statusItem: NSStatusItem!
    private var wasConnected = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.trimIfLarge()
        Log.write("=== MacKeyToPhone 시작 ===")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        keyboard.onStatusChange = { [weak self] in self?.connectionChanged() }
        keyTap.onToggleRequested = { [weak self] in self?.toggleMode() }
        keyTap.onPermissionGranted = { [weak self] in self?.refresh() }

        keyTap.shortcut = state.shortcut
        state.$shortcut
            .sink { [weak self] in self?.keyTap.shortcut = $0 }
            .store(in: &cancellables)
        state.$isRecordingShortcut
            .sink { [weak self] in self?.keyTap.suspendHotkey = $0 }
            .store(in: &cancellables)

        state.actions = AppState.Actions(
            openAccessibility: { [weak self] in self?.openAccessibilitySettings() },
            openInputMonitoring: { [weak self] in self?.openInputMonitoringSettings() },
            refreshPermissions: { [weak self] in
                self?.keyTap.retryHardwareCapsLock()
                self?.refresh()
            },
            refreshConnection: { [weak self] in self?.keyboard.manualRefresh() },
            openLog: { NSWorkspace.shared.open(Log.fileURL) },
            resetPermissions: { [weak self] in self?.resetPermissions() },
            relaunch: { [weak self] in self?.relaunch() }
        )
        state.macBluetoothName = Self.bluetoothName()

        keyboard.start()
        keyTap.start()
        refresh()

        // 처음 실행이라 권한이 없으면 설정 창을 띄워서 무엇을 해야 하는지 보여준다
        if !KeyTap.hasAccessibilityPermission(prompt: false) {
            settings.show(state: state)
        }
    }

    // MARK: 모드 전환

    @objc private func toggleMode() {
        if keyTap.isPhoneMode {
            keyTap.isPhoneMode = false
            Log.write("모드: 맥")
            hud.show(symbol: "laptopcomputer", text: "맥으로 입력")
        } else if !keyTap.isRunning {
            Log.write("아이폰 모드 거부: 손쉬운 사용 권한 없음")
            NSSound.beep()
            settings.show(state: state)
        } else if !keyboard.isConnected {
            Log.write("아이폰 모드 거부: 아이폰 연결 안 됨")
            NSSound.beep()
            hud.show(symbol: "iphone.slash", text: "아이폰이 연결되지 않음")
        } else {
            keyTap.isPhoneMode = true
            Log.write("모드: 아이폰")
            hud.show(symbol: "iphone", text: "아이폰으로 입력")
        }
        refresh()
    }

    private func connectionChanged() {
        let connected = keyboard.isConnected
        if connected && !wasConnected {
            // 연결된 순간: 단축키도 같이 알려준다
            hud.show(symbol: "checkmark.circle", text: "아이폰 연결됨 · \(state.shortcut.displayString)")
        } else if !connected && wasConnected {
            if keyTap.isPhoneMode {
                // 맥 입력이 막힌 채로 남지 않게 자동으로 맥 모드로 돌아온다
                keyTap.isPhoneMode = false
                Log.write("연결이 끊겨 맥 모드로 복귀")
                hud.show(symbol: "iphone.slash", text: "연결 끊김 · 맥으로 입력")
            } else {
                hud.show(symbol: "iphone.slash", text: "아이폰 연결 끊김")
            }
        }
        wasConnected = connected
        refresh()
    }

    // MARK: 상태 반영

    private func refresh() {
        state.isPhoneMode = keyTap.isPhoneMode
        state.accessibilityOK = keyTap.isRunning
        state.inputMonitoringOK = keyTap.isHardwareCapsLockActive
        state.link = currentLink()
        updateStatusIcon()
    }

    private func currentLink() -> AppState.Link {
        switch keyboard.bluetoothState {
        case .poweredOn:
            if keyboard.isConnected { return .connected }
            if keyboard.isLinkedWithoutSubscription { return .linking }
            return keyboard.isAdvertising ? .waiting : .starting
        case .poweredOff: return .bluetoothOff
        case .unauthorized: return .bluetoothUnauthorized
        case .unsupported: return .unsupported
        default: return .starting
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let name = keyTap.isPhoneMode ? "iphone.radiowaves.left.and.right" : "keyboard"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "MacKeyToPhone")
            ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "MacKeyToPhone")
        image?.isTemplate = true
        button.image = image
        button.title = image == nil ? "⌨︎" : ""
        // 아이폰이 연결 안 됐으면 흐리게
        button.appearsDisabled = !keyTap.isPhoneMode && !keyboard.isConnected
        button.toolTip = "MacKeyToPhone — \(state.linkTitle)"
    }

    // MARK: 메뉴

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: state.linkTitle, action: nil, keyEquivalent: "")
        status.isEnabled = false
        status.image = Self.symbol(linkSymbol, color: linkColor)
        menu.addItem(status)

        if !state.accessibilityOK {
            menu.addItem(warningItem("손쉬운 사용 권한 필요", action: #selector(openAccessibilitySettings)))
        }
        if !state.inputMonitoringOK {
            menu.addItem(warningItem("입력 모니터링 권한 필요 (한/A 정확도)", action: #selector(openInputMonitoringSettings)))
        }

        menu.addItem(.separator())

        let toggle = NSMenuItem(title: keyTap.isPhoneMode ? "맥으로 입력하기" : "아이폰으로 입력하기",
                                action: #selector(toggleMode), keyEquivalent: "")
        toggle.target = self
        toggle.image = Self.symbol(keyTap.isPhoneMode ? "laptopcomputer" : "iphone")
        if let key = state.shortcut.menuKeyEquivalent {
            toggle.keyEquivalent = key
            toggle.keyEquivalentModifierMask = state.shortcut.menuModifierMask
        } else {
            toggle.title += "   \(state.shortcut.displayString)"
        }
        toggle.isEnabled = keyTap.isPhoneMode || keyboard.isConnected
        menu.addItem(toggle)

        if state.link == .waiting {
            let hint = NSMenuItem(title: "아이폰 블루투스에서 '\(state.macBluetoothName)' 선택", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            hint.image = Self.symbol("info.circle")
            menu.addItem(hint)
        }

        if state.link == .linking || state.link == .waiting {
            let refresh = NSMenuItem(title: "연결 새로고침", action: #selector(refreshConnection), keyEquivalent: "")
            refresh.target = self
            refresh.image = Self.symbol("arrow.clockwise")
            menu.addItem(refresh)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = Self.symbol("gearshape")
        menu.addItem(settingsItem)

        let quit = NSMenuItem(title: "MacKeyToPhone 종료", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func warningItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = Self.symbol("exclamationmark.triangle.fill", color: .systemOrange)
        return item
    }

    private var linkSymbol: String {
        switch state.link {
        case .connected: return "checkmark.circle.fill"
        case .linking, .starting: return "ellipsis.circle.fill"
        case .waiting: return "dot.radiowaves.left.and.right"
        default: return "exclamationmark.triangle.fill"
        }
    }

    private var linkColor: NSColor? {
        switch state.link {
        case .connected: return .systemGreen
        case .linking, .starting: return .systemOrange
        case .waiting: return nil
        default: return .systemRed
        }
    }

    private static func symbol(_ name: String, color: NSColor? = nil) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        guard let color else {
            image.isTemplate = true
            return image
        }
        return image.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
    }

    // MARK: 메뉴 동작

    @objc private func refreshConnection() {
        keyboard.manualRefresh()
    }

    @objc private func openSettings() {
        if keyTap.isPhoneMode { toggleMode() }
        settings.show(state: state)
    }

    @objc private func openAccessibilitySettings() {
        _ = KeyTap.hasAccessibilityPermission(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openInputMonitoringSettings() {
        CapsLockWatcher.requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 아이폰 목록에 보이는 이름 = 맥의 블루투스 이름 (보통 컴퓨터 이름과 같다)
    private static func bluetoothName() -> String {
        if let name = IOBluetoothHostController.default()?.nameAsString(), !name.isEmpty { return name }
        return Host.current().localizedName ?? "이 맥"
    }

    /// 업데이트 후 서명이 바뀌어 예전 권한 기록이 남아 있는 경우:
    /// 이 앱의 권한 기록을 지우고 다시 요청한다. (설정에서 다시 켜야 함)
    private func resetPermissions() {
        keyTap.isPhoneMode = false
        let bundleID = Bundle.main.bundleIdentifier ?? "local.mackeytophone"
        for service in ["Accessibility", "ListenEvent"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            do {
                try process.run()
                process.waitUntilExit()
                Log.write("권한 초기화 \(service): 종료 코드 \(process.terminationStatus)")
            } catch {
                Log.write("권한 초기화 \(service) 실패: \(error.localizedDescription)")
            }
        }
        _ = KeyTap.hasAccessibilityPermission(prompt: true)
        CapsLockWatcher.requestPermission()
        refresh()
    }

    /// 입력 모니터링 권한은 앱을 다시 시작해야 적용된다
    private func relaunch() {
        Log.write("앱 다시 시작")
        keyTap.isPhoneMode = false
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    @objc private func quit() {
        keyTap.isPhoneMode = false
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    /// 메뉴를 열 때마다 권한·연결 상태를 다시 확인하고 메뉴를 새로 그린다
    func menuNeedsUpdate(_ menu: NSMenu) {
        keyTap.retryHardwareCapsLock()
        refresh()
        rebuild(menu)
    }
}
