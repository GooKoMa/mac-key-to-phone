import Combine
import Foundation

/// 메뉴·설정 창이 함께 보는 앱 상태
final class AppState: ObservableObject {
    enum Link: Equatable {
        case bluetoothOff
        case bluetoothUnauthorized
        case unsupported
        case starting
        case waiting       // 광고 중, 아이폰 연결 기다림
        case linking       // 아이폰이 접속했지만 아직 키보드 준비 안 됨
        case connected
    }

    @Published var isPhoneMode = false
    @Published var link: Link = .starting
    @Published var accessibilityOK = false
    @Published var inputMonitoringOK = false
    @Published var isRecordingShortcut = false
    /// 아이폰 블루투스 목록에 보이는 이 맥의 이름
    @Published var macBluetoothName = "이 맥"
    @Published var shortcut: Shortcut = Shortcut.load() {
        didSet { shortcut.save() }
    }

    struct Actions {
        var openAccessibility: () -> Void = {}
        var openInputMonitoring: () -> Void = {}
        var refreshPermissions: () -> Void = {}
        var refreshConnection: () -> Void = {}
        var openLog: () -> Void = {}
        var resetPermissions: () -> Void = {}
        var relaunch: () -> Void = {}
    }

    var actions = Actions()

    var linkTitle: String {
        switch link {
        case .bluetoothOff: return "블루투스가 꺼져 있음"
        case .bluetoothUnauthorized: return "블루투스 권한이 없음"
        case .unsupported: return "이 맥은 지원하지 않음"
        case .starting: return "준비 중…"
        case .waiting: return "아이폰 연결 대기 중"
        case .linking: return "아이폰 연결 중…"
        case .connected: return "아이폰 연결됨"
        }
    }
}
