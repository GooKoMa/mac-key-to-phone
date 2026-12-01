import ApplicationServices
import CoreGraphics
import Foundation

/// 맥 키보드 입력을 가로챈다.
/// - 맥 모드: 모든 키를 그대로 맥에 전달한다. 전환 단축키만 먹는다.
/// - 폰 모드: 글자 키는 맥에 전달하지 않고 아이폰으로만 보낸다.
///   수식 키(⌘⌥⌃⇧)는 맥에도 그대로 넘긴다. 맥 쪽 수식 키 상태가 꼬이지 않게 하려는 것이고,
///   글자 키가 막혀 있으니 맥에서 단축키가 실행되지는 않는다.
final class KeyTap {
    /// 전환 단축키 (설정 창에서 바꿀 수 있음)
    var shortcut = Shortcut.load()
    /// 설정 창에서 새 단축키를 기록하는 동안에는 기존 단축키도 그냥 통과시킨다
    var suspendHotkey = false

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

    /// 한/영 전환을 아이폰에 보내는 방식 (설정 창에서 바꿀 수 있고 저장된다)
    /// false: Caps Lock → 아이폰의 "Caps Lock으로 언어 전환"이 한국어 ↔ 라틴(영어)만 오감
    /// true : Control+Space → 추가된 키보드를 순서대로 돎 (일본어 키보드도 포함)
    static let capsAsControlSpaceKey = "capsLockSendsControlSpace"
    var capsLockSendsControlSpace: Bool {
        get { UserDefaults.standard.bool(forKey: Self.capsAsControlSpaceKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.capsAsControlSpaceKey) }
    }

    private let keyboard: BLEKeyboard
    private var tapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?

    /// 아이폰에 "눌려 있다"고 알려준 키들(순서 유지, 최대 6개)
    private var pressed: [UInt8] = []
    private var modifiers: UInt8 = 0
    /// 전환 단축키의 keyUp도 먹어야 해서 기억해 둔다
    private var swallowKeyUp: Set<Int64> = []

    /// 한/영 전환 감지: 한/A 키를 직접 읽지 않고 "맥의 입력 소스가 바뀌었는지"를 본다.
    /// 그래서 한/A, ⌃Space, Karabiner로 바꾼 키 등 맥에서 한/영을 바꾸는 어떤 방법이든 그대로 따라간다.
    /// 별도 권한(입력 모니터링)도 필요 없다.
    private let inputSource = InputSourceWatcher()

    init(keyboard: BLEKeyboard) {
        self.keyboard = keyboard
        inputSource.onChange = { [weak self] in self?.macInputSourceChanged() }
        inputSource.start()
    }

    // MARK: 한/영 전환

    private static let capsLockUsage: UInt8 = 0x39
    private static let spaceUsage: UInt8 = 0x2C

    private func macInputSourceChanged() {
        guard isPhoneMode else { return }
        if capsLockSendsControlSpace {
            sendControlSpace()
        } else {
            sendCapsLockTap()
        }
    }

    /// 짧게 눌렀다 떼기 (길게 누르면 아이폰이 Caps Lock으로 처리하므로 짧게)
    private func sendCapsLockTap() {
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
            if !suspendHotkey, shortcut.matches(keyCode: keyCode, flags: flags) {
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
            // Caps Lock(한/A)은 아이폰에 직접 보내지 않는다. 맥으로 넘겨서 맥의 입력 소스가 바뀌면
            // InputSourceWatcher가 그걸 보고 아이폰에도 전환 키를 보낸다(중복 전환 방지).
            if keyCode != 0x39 {
                modifiers = KeyMap.hidModifiers(fromRawFlags: flags.rawValue)
                keyboard.send(modifiers: modifiers, keys: pressed)
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
