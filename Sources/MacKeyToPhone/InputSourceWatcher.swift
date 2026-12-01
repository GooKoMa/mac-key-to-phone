import Carbon
import Foundation

/// 맥의 현재 입력 소스(한국어/ABC 등)가 바뀌는 것을 감시한다.
final class InputSourceWatcher: NSObject {
    var onChange: (() -> Void)?
    private var lastID = ""

    func start() {
        lastID = Self.currentID()
        Log.write("입력 소스 감시 시작: \(lastID)")
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(selectedSourceChanged),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc private func selectedSourceChanged() {
        let id = Self.currentID()
        guard id != lastID else { return }
        Log.write("입력 소스 변경: \(lastID) → \(id)")
        lastID = id
        onChange?()
    }

    static func currentID() -> String {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}
