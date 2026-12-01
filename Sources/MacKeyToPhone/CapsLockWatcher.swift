import Foundation
import IOKit.hid

/// Caps Lock(한/A) 키를 키보드 하드웨어 수준에서 직접 읽는다.
///
/// 맥에서 Caps Lock을 한/영 전환에 쓰면 macOS가 키를 먼저 가져가서,
/// 일반 키 이벤트(flagsChanged)로는 눌림/뗌이 제대로 안 들어오거나 아예 안 들어올 수 있다.
/// IOHIDManager로 실제 눌림/뗌을 받아서 아이폰에 같은 타이밍으로 전달한다.
/// "입력 모니터링" 권한이 필요하다. 권한이 없으면 KeyTap이 flagsChanged로 대신 처리한다.
final class CapsLockWatcher {
    /// true = 눌림, false = 뗌
    var onChange: ((Bool) -> Void)?
    private(set) var isActive = false

    private var manager: IOHIDManager?
    private var isDown = false
    private var loggedMissingPermission = false

    static func requestPermission() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    static var hasPermission: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// requestIfNeeded: 권한이 없을 때 시스템 권한 요청을 띄울지. 주기적인 재확인에서는 false.
    @discardableResult
    func start(requestIfNeeded: Bool) -> Bool {
        if isActive { return true }
        if Self.hasPermission && loggedMissingPermission {
            Log.write("Caps Lock 감시: 입력 모니터링 권한 확인됨, 시작 시도")
        }
        guard Self.hasPermission else {
            if requestIfNeeded { Self.requestPermission() }
            if !loggedMissingPermission {
                loggedMissingPermission = true
                Log.write("Caps Lock 감시: 입력 모니터링 권한 없음 → 대체 방식 사용")
            }
            return false
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let watcher = Unmanaged<CapsLockWatcher>.fromOpaque(context).takeUnretainedValue()
            let element = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(element) == UInt32(kHIDPage_KeyboardOrKeypad),
                  IOHIDElementGetUsage(element) == UInt32(kHIDUsage_KeyboardCapsLock) else { return }
            watcher.handle(pressed: IOHIDValueGetIntegerValue(value) != 0)
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            Log.write("Caps Lock 감시: IOHIDManagerOpen 실패 (\(result)) → 대체 방식 사용")
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return false
        }
        self.manager = manager
        isActive = true
        Log.write("Caps Lock 감시 시작 (하드웨어 수준)")
        return true
    }

    private func handle(pressed: Bool) {
        // 키보드가 여러 개 연결돼 있으면 같은 값이 중복으로 올 수 있어 상태가 바뀔 때만 알린다
        guard pressed != isDown else { return }
        isDown = pressed
        onChange?(pressed)
    }
}
