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
                // Caps Lock: 맥은 눌림/뗌을 따로 주지 않으므로 눌렀다 떼기를 한 번 보낸다.
                // 아이폰 설정에서 "Caps Lock으로 라틴 문자 전환"을 켜면 한/영 전환 키로 쓸 수 있다.
                keyboard.send(modifiers: modifiers, keys: pressed + [0x39])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self else { return }
                    self.keyboard.send(modifiers: self.modifiers, keys: self.pressed)
                }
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
