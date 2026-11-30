import ApplicationServices
import CoreGraphics
import Foundation

/// 맥 키보드 입력을 가로챈다.
/// - 맥 모드: 모든 키를 그대로 맥에 전달한다. 전환 단축키만 먹는다.
/// - 폰 모드: 글자 키는 맥에 전달하지 않고 아이폰으로만 보낸다.
///   수식 키(⌘⌥⌃⇧)는 맥에도 그대로 넘긴다. 맥 쪽 수식 키 상태가 꼬이지 않게 하려는 것이고,
///   글자 키가 막혀 있으니 맥에서 단축키가 실행되지는 않는다.
final class KeyTap {
    /// 전환 단축키: ⌃⌥I (Control + Option + I)
    static let toggleKeyCode: Int64 = 0x22
    static let toggleDescription = "⌃⌥I"

    var isPhoneMode = false {
        didSet {
            if oldValue && !isPhoneMode {
                pressed.removeAll()
                modifiers = 0
                keyboard.releaseAll()
            }
        }
    }

    var onToggleRequested: (() -> Void)?

    /// Caps Lock 처리 방식 (메뉴에서 바꿀 수 있고 저장된다)
    /// false: 아이폰에 Caps Lock 그대로 → 아이폰의 "Caps Lock으로 언어 전환"이 한국어 ↔ 라틴(영어)만 오감
    /// true : 아이폰에 Control+Space → 추가된 키보드를 순서대로 돎 (일본어 키보드도 포함)
    static let capsAsControlSpaceKey = "capsLockSendsControlSpace"
    var capsLockSendsControlSpace: Bool {
        get { UserDefaults.standard.bool(forKey: Self.capsAsControlSpaceKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.capsAsControlSpaceKey) }
    }

    private let capsWatcher = CapsLockWatcher()
    var isHardwareCapsLockActive: Bool { capsWatcher.isActive }

    private let keyboard: BLEKeyboard
    private var tapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?

    /// 아이폰에 "눌려 있다"고 알려준 키들(순서 유지, 최대 6개)
    private var pressed: [UInt8] = []
    private var modifiers: UInt8 = 0
    /// 전환 단축키의 keyUp도 먹어야 해서 기억해 둔다
    private var swallowKeyUp: Set<Int64> = []

    init(keyboard: BLEKeyboard) {
        self.keyboard = keyboard
        capsWatcher.onChange = { [weak self] pressed in
            self?.capsLockHardware(pressed: pressed)
        }
    }

    /// 입력 모니터링 권한이 생겼을 수 있으니 다시 시도 (메뉴를 열 때 등)
    func retryHardwareCapsLock() {
        capsWatcher.start()
    }

    // MARK: Caps Lock(한/A)

    private static let capsLockUsage: UInt8 = 0x39
    private static let spaceUsage: UInt8 = 0x2C

    /// 하드웨어 수준에서 읽은 실제 눌림/뗌
    private func capsLockHardware(pressed: Bool) {
        guard isPhoneMode else { return }
        if capsLockSendsControlSpace {
            if pressed { sendControlSpace() }
            return
        }
        if pressed {
            if !self.pressed.contains(Self.capsLockUsage) { self.pressed.append(Self.capsLockUsage) }
        } else {
            self.pressed.removeAll { $0 == Self.capsLockUsage }
        }
        keyboard.send(modifiers: modifiers, keys: self.pressed)
    }

    /// 하드웨어 감시를 못 쓸 때: flagsChanged 한 번 = 짧게 눌렀다 뗀 것으로 보낸다
    private func capsLockFallbackTap() {
        if capsLockSendsControlSpace {
            sendControlSpace()
            return
        }
        keyboard.send(modifiers: modifiers, keys: pressed + [Self.capsLockUsage])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.keyboard.send(modifiers: self.modifiers, keys: self.pressed)
        }
    }

    private func sendControlSpace() {
        keyboard.send(modifiers: modifiers | KeyMap.Modifier.leftControl, keys: pressed + [Self.spaceUsage])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.keyboard.send(modifiers: self.modifiers | KeyMap.Modifier.leftControl, keys: self.pressed)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self else { return }
                self.keyboard.send(modifiers: self.modifiers, keys: self.pressed)
            }
        }
    }

    var isRunning: Bool { tapPort != nil }

    static func hasAccessibilityPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// 권한이 생길 때까지 2초마다 재시도한다.
    func start() {
        capsWatcher.start()
        if tryCreateTap() { return }
        _ = Self.hasAccessibilityPermission(prompt: true)
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if self.tryCreateTap() {
                timer.invalidate()
                self.retryTimer = nil
                self.onPermissionGranted?()
            }
        }
    }

    var onPermissionGranted: (() -> Void)?

    private func tryCreateTap() -> Bool {
        guard tapPort == nil else { return true }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue()
            return tap.handle(type: type, event: event)
        }

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tapPort = port
        runLoopSource = source
        Log.write("키 입력 가로채기 시작")
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // 시스템이 탭을 꺼버리는 경우(응답 지연 등) 다시 켠다
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tapPort { CGEvent.tapEnable(tap: tapPort, enable: true) }
            Log.write("키 탭이 꺼져서 다시 켬 (\(type.rawValue))")
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags

        switch type {
        case .keyDown:
            if keyCode == Self.toggleKeyCode,
               flags.contains(.maskControl), flags.contains(.maskAlternate),
               !flags.contains(.maskCommand) {
                swallowKeyUp.insert(keyCode)
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    onToggleRequested?()
                }
                return nil
            }
            guard isPhoneMode else { return Unmanaged.passUnretained(event) }
            // 길게 누를 때 반복 입력은 아이폰이 알아서 하므로 맥의 반복 이벤트는 버린다
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
            if let usage = KeyMap.hidUsage[keyCode] {
                if !pressed.contains(usage) {
                    if pressed.count >= 6 { pressed.removeFirst() }
                    pressed.append(usage)
                }
                modifiers = KeyMap.hidModifiers(fromRawFlags: flags.rawValue)
                keyboard.send(modifiers: modifiers, keys: pressed)
            } else {
                Log.write("매핑 없는 키코드: \(keyCode)")
            }
            return nil

        case .keyUp:
            if swallowKeyUp.remove(keyCode) != nil { return nil }
            guard isPhoneMode else { return Unmanaged.passUnretained(event) }
            if let usage = KeyMap.hidUsage[keyCode] {
                pressed.removeAll { $0 == usage }
                modifiers = KeyMap.hidModifiers(fromRawFlags: flags.rawValue)
                keyboard.send(modifiers: modifiers, keys: pressed)
            }
            return nil

        case .flagsChanged:
            guard isPhoneMode else { return Unmanaged.passUnretained(event) }
            if keyCode == 0x39 {
                // Caps Lock(한/A): 하드웨어 감시가 켜져 있으면 그쪽이 처리한다(중복 방지).
                if !capsWatcher.isActive { capsLockFallbackTap() }
            } else {
                modifiers = KeyMap.hidModifiers(fromRawFlags: flags.rawValue)
                keyboard.send(modifiers: modifiers, keys: pressed)
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
