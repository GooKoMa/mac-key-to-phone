import AppKit
import CoreGraphics

/// 맥 ↔ 아이폰 입력 전환 단축키. UserDefaults에 저장된다.
struct Shortcut: Equatable {
    var keyCode: Int64
    var control: Bool
    var option: Bool
    var command: Bool
    var shift: Bool

    /// 기본값: ⌃⌥I
    static let `default` = Shortcut(keyCode: 0x22, control: true, option: true, command: false, shift: false)

    private static let defaultsKey = "toggleShortcut"

    static func load() -> Shortcut {
        guard let d = UserDefaults.standard.dictionary(forKey: defaultsKey),
              let code = d["keyCode"] as? Int else { return .default }
        return Shortcut(keyCode: Int64(code),
                        control: d["control"] as? Bool ?? false,
                        option: d["option"] as? Bool ?? false,
                        command: d["command"] as? Bool ?? false,
                        shift: d["shift"] as? Bool ?? false)
    }

    func save() {
        UserDefaults.standard.set([
            "keyCode": Int(keyCode),
            "control": control,
            "option": option,
            "command": command,
            "shift": shift,
        ], forKey: Self.defaultsKey)
    }

    init(keyCode: Int64, control: Bool, option: Bool, command: Bool, shift: Bool) {
        self.keyCode = keyCode
        self.control = control
        self.option = option
        self.command = command
        self.shift = shift
    }

    init(event: NSEvent) {
        let f = event.modifierFlags
        self.init(keyCode: Int64(event.keyCode),
                  control: f.contains(.control),
                  option: f.contains(.option),
                  command: f.contains(.command),
                  shift: f.contains(.shift))
    }

    /// ⇧만으로는 글자 입력과 겹치므로 ⌃ ⌥ ⌘ 중 하나는 있어야 한다
    var hasPrimaryModifier: Bool { control || option || command }

    func matches(keyCode: Int64, flags: CGEventFlags) -> Bool {
        keyCode == self.keyCode
            && flags.contains(.maskControl) == control
            && flags.contains(.maskAlternate) == option
            && flags.contains(.maskCommand) == command
            && flags.contains(.maskShift) == shift
    }

    var displayString: String {
        var s = ""
        if control { s += "⌃" }
        if option { s += "⌥" }
        if shift { s += "⇧" }
        if command { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }

    /// 메뉴 오른쪽에 단축키를 표시하기 위한 값 (글자·숫자·기호 키만 가능)
    var menuKeyEquivalent: String? { KeyNames.menuCharacter(for: keyCode) }

    var menuModifierMask: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if control { m.insert(.control) }
        if option { m.insert(.option) }
        if shift { m.insert(.shift) }
        if command { m.insert(.command) }
        return m
    }
}

/// 맥 키코드 → 화면에 보여줄 이름
enum KeyNames {
    private static let characters: [Int64: String] = [
        0x00: "a", 0x0B: "b", 0x08: "c", 0x02: "d", 0x0E: "e", 0x03: "f", 0x05: "g", 0x04: "h",
        0x22: "i", 0x26: "j", 0x28: "k", 0x25: "l", 0x2E: "m", 0x2D: "n", 0x1F: "o", 0x23: "p",
        0x0C: "q", 0x0F: "r", 0x01: "s", 0x11: "t", 0x20: "u", 0x09: "v", 0x0D: "w", 0x07: "x",
        0x10: "y", 0x06: "z",
        0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8",
        0x19: "9", 0x1D: "0",
        0x1B: "-", 0x18: "=", 0x21: "[", 0x1E: "]", 0x2A: "\\", 0x29: ";", 0x27: "'", 0x32: "`",
        0x2B: ",", 0x2F: ".", 0x2C: "/",
    ]

    private static let special: [Int64: String] = [
        0x31: "Space", 0x24: "↩", 0x30: "⇥", 0x35: "⎋", 0x33: "⌫", 0x75: "⌦",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        0x73: "↖", 0x77: "↘", 0x74: "⇞", 0x79: "⇟",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14",
        0x71: "F15", 0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
    ]

    static func name(for keyCode: Int64) -> String {
        if let c = characters[keyCode] { return c.uppercased() }
        if let s = special[keyCode] { return s }
        return "키 \(keyCode)"
    }

    static func menuCharacter(for keyCode: Int64) -> String? {
        characters[keyCode]
    }
}
