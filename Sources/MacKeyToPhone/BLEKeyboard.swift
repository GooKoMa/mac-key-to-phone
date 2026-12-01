import CoreBluetooth
import Foundation

/// 맥을 BLE(HID over GATT) 키보드로 보이게 하는 부분.
///
/// 주의: CoreBluetooth는 16비트 짧은 UUID("1812" 등)로 HID 서비스를 등록하면 거부한다.
/// 같은 UUID를 128비트 전체 형식으로 쓰면 등록된다. 광고(advertising)에만 짧은 형식을 쓴다.
final class BLEKeyboard: NSObject {
    // MARK: UUID (Bluetooth SIG 기본 UUID 형식)

    private static func sig(_ short: String) -> CBUUID {
        CBUUID(string: "0000\(short)-0000-1000-8000-00805F9B34FB")
    }

    private enum UUIDs {
        static let hidService = BLEKeyboard.sig("1812")
        static let hidServiceAdvertised = CBUUID(string: "1812")
        static let deviceInfoService = BLEKeyboard.sig("180A")

        static let protocolMode = BLEKeyboard.sig("2A4E")
        static let report = BLEKeyboard.sig("2A4D")
        static let reportMap = BLEKeyboard.sig("2A4B")
        static let hidInformation = BLEKeyboard.sig("2A4A")
        static let hidControlPoint = BLEKeyboard.sig("2A4C")
        static let bootKeyboardInput = BLEKeyboard.sig("2A22")
        static let bootKeyboardOutput = BLEKeyboard.sig("2A32")

        static let reportReference = BLEKeyboard.sig("2908")

        static let manufacturerName = BLEKeyboard.sig("2A29")
        static let modelNumber = BLEKeyboard.sig("2A24")
        static let pnpID = BLEKeyboard.sig("2A50")
    }

    // MARK: HID 값

    static let reportID: UInt8 = 1
    /// 소비자 기기 리포트(Eject 등). Eject = 아이폰 화면 키보드 보이기/숨기기
    static let consumerReportID: UInt8 = 2
    static let consumerEject: UInt16 = 0x00B8

    /// 표준 키보드 리포트: [수식키, 예약, 키1..키6] = 8바이트, LED 출력 1바이트.
    /// 키 사용 코드 범위를 0x00–0xFF로 열어 LANG1(한/영, 0x90) 같은 키도 보낼 수 있게 했다.
    private static let reportMap = Data([
        0x05, 0x01,       // Usage Page (Generic Desktop)
        0x09, 0x06,       // Usage (Keyboard)
        0xA1, 0x01,       // Collection (Application)
        0x85, reportID,   //   Report ID (1)
        0x05, 0x07,       //   Usage Page (Keyboard/Keypad)
        0x19, 0xE0,       //   Usage Minimum (Left Control)
        0x29, 0xE7,       //   Usage Maximum (Right GUI)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x01,       //   Logical Maximum (1)
        0x75, 0x01,       //   Report Size (1)
        0x95, 0x08,       //   Report Count (8)
        0x81, 0x02,       //   Input (Data, Variable, Absolute) — 수식키 8비트
        0x95, 0x01,       //   Report Count (1)
        0x75, 0x08,       //   Report Size (8)
        0x81, 0x01,       //   Input (Constant) — 예약 바이트
        0x95, 0x05,       //   Report Count (5)
        0x75, 0x01,       //   Report Size (1)
        0x05, 0x08,       //   Usage Page (LEDs)
        0x19, 0x01,       //   Usage Minimum (Num Lock)
        0x29, 0x05,       //   Usage Maximum (Kana)
        0x91, 0x02,       //   Output (Data, Variable, Absolute) — LED 5비트
        0x95, 0x01,       //   Report Count (1)
        0x75, 0x03,       //   Report Size (3)
        0x91, 0x01,       //   Output (Constant) — LED 패딩
        0x95, 0x06,       //   Report Count (6)
        0x75, 0x08,       //   Report Size (8)
        0x15, 0x00,       //   Logical Minimum (0)
        0x26, 0xFF, 0x00, //   Logical Maximum (255)
        0x05, 0x07,       //   Usage Page (Keyboard/Keypad)
        0x19, 0x00,       //   Usage Minimum (0)
        0x2A, 0xFF, 0x00, //   Usage Maximum (255)
        0x81, 0x00,       //   Input (Data, Array) — 동시에 눌린 키 최대 6개
        0xC0,             // End Collection

        // 소비자 기기 컨트롤 (Report ID 2): 16비트 사용 코드 1개. Eject(0xB8)로 아이폰 화면 키보드를 토글한다.
        0x05, 0x0C,       // Usage Page (Consumer)
        0x09, 0x01,       // Usage (Consumer Control)
        0xA1, 0x01,       // Collection (Application)
        0x85, consumerReportID, //   Report ID (2)
        0x15, 0x00,       //   Logical Minimum (0)
        0x26, 0xFF, 0x03, //   Logical Maximum (1023)
        0x19, 0x00,       //   Usage Minimum (0)
        0x2A, 0xFF, 0x03, //   Usage Maximum (1023)
        0x75, 0x10,       //   Report Size (16)
        0x95, 0x01,       //   Report Count (1)
        0x81, 0x00,       //   Input (Data, Array)
        0xC0,             // End Collection
    ])

    /// bcdHID 1.11, 국가 코드 0, 플래그 0x02(Normally Connectable)
    private static let hidInformation = Data([0x11, 0x01, 0x00, 0x02])

    /// PnP ID: 출처 0x02(USB VID), VID 0x1209(pid.codes 오픈소스용), PID 0x0001, 버전 0x0001 (리틀 엔디언)
    private static let pnpID = Data([0x02, 0x09, 0x12, 0x01, 0x00, 0x01, 0x00])

    static let emptyReport = Data(repeating: 0, count: 8)

    // MARK: 상태

    let advertisedName: String
    var onStatusChange: (() -> Void)?

    private(set) var bluetoothState: CBManagerState = .unknown
    private(set) var isAdvertising = false
    private(set) var lastError: String?
    var isConnected: Bool { !subscribers.isEmpty }

    private var manager: CBPeripheralManager?
    private var inputReportChar: CBMutableCharacteristic?
    private var consumerReportChar: CBMutableCharacteristic?
    private var bootInputChar: CBMutableCharacteristic?
    private var servicesAdded = false

    /// 구독 중인 호스트(아이폰). 키: central.identifier
    private var subscribers: [UUID: CBCentral] = [:]
    /// 전송 대기열. 키보드는 한 번이라도 빠지면 키가 눌린 채로 남을 수 있어서 버리지 않고 순서대로 보낸다.
    private enum Outgoing {
        case keyboard(Data)
        case consumer(Data)
    }
    private var queue: [Outgoing] = []
    private var lastReport = BLEKeyboard.emptyReport

    // MARK: 재연결 문제 대응
    //
    // 이미 페어링된 아이폰은 다시 연결될 때 "알림 구독(CCCD)"을 새로 쓰지 않는다.
    // (규격상 서버가 기억하고 있어야 하는 값이라서.) 그런데 앱이 재시작되면 맥 쪽은 그 구독을 잊는다.
    // → 연결은 됐는데 구독이 없어서 키를 못 보내는 상태가 된다. 예전엔 다시 페어링해야 풀렸다.
    // 해결: 아이폰이 접속한 흔적(읽기/쓰기)이 있는데 구독이 없으면, 임시 서비스를 추가/제거해서
    // "서비스 구성이 바뀌었다(Service Changed)" 신호를 보낸다. 그러면 아이폰이 서비스를 다시 탐색하고 다시 구독한다.

    /// 아이폰이 접속했지만 아직 구독하지 않은 상태 (읽기/쓰기 요청은 왔음)
    private(set) var isLinkedWithoutSubscription = false
    private var refreshService: CBMutableService?
    private var refreshPending = false
    private var refreshAttempts = 0
    private static let refreshDelay: TimeInterval = 2.0
    private static let maxAutoRefreshAttempts = 3

    init(advertisedName: String) {
        self.advertisedName = advertisedName
        super.init()
    }

    func start() {
        guard manager == nil else { return }
        Log.write("BLE: 블루투스 관리자 시작")
        manager = CBPeripheralManager(delegate: self, queue: nil,
                                      options: [CBPeripheralManagerOptionShowPowerAlertKey: true])
    }

    // MARK: 리포트 전송

    /// modifiers: HID 수식 비트, keys: 눌린 키(최대 6개)
    func send(modifiers: UInt8, keys: [UInt8]) {
        var bytes: [UInt8] = [modifiers, 0, 0, 0, 0, 0, 0, 0]
        for (i, k) in keys.prefix(6).enumerated() { bytes[2 + i] = k }
        let data = Data(bytes)
        guard data != lastReport else { return }
        lastReport = data
        enqueue(.keyboard(data))
    }

    /// 소비자 기기 키를 한 번 눌렀다 뗀다 (예: Eject → 아이폰 화면 키보드 토글)
    func tapConsumer(_ usage: UInt16) {
        guard isConnected else { return }
        enqueue(.consumer(Data([UInt8(usage & 0xFF), UInt8(usage >> 8)])))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.enqueue(.consumer(Data([0, 0])))
        }
    }

    func releaseAll() {
        send(modifiers: 0, keys: [])
    }

    private func enqueue(_ item: Outgoing) {
        guard isConnected else { return }
        queue.append(item)
        drain()
    }

    private func drain() {
        guard let manager, let reportChar = inputReportChar else { return }
        while let next = queue.first {
            switch next {
            case .keyboard(let data):
                let ok = manager.updateValue(data, for: reportChar, onSubscribedCentrals: nil)
                if !ok { return } // peripheralManagerIsReady(toUpdateSubscribers:)에서 다시 시도
                if let boot = bootInputChar {
                    _ = manager.updateValue(data, for: boot, onSubscribedCentrals: nil)
                }
            case .consumer(let data):
                if let consumer = consumerReportChar {
                    let ok = manager.updateValue(data, for: consumer, onSubscribedCentrals: nil)
                    if !ok { return }
                }
            }
            queue.removeFirst()
        }
    }

    // MARK: GATT 구성

    private func buildDeviceInfoService() -> CBMutableService {
        let service = CBMutableService(type: UUIDs.deviceInfoService, primary: true)
        service.characteristics = [
            CBMutableCharacteristic(type: UUIDs.manufacturerName, properties: .read,
                                    value: Data("Open Source".utf8), permissions: .readable),
            CBMutableCharacteristic(type: UUIDs.modelNumber, properties: .read,
                                    value: Data("MacKeyToPhone".utf8), permissions: .readable),
            CBMutableCharacteristic(type: UUIDs.pnpID, properties: .read,
                                    value: Self.pnpID, permissions: .readable),
        ]
        return service
    }

    private func buildHIDService() -> CBMutableService {
        let service = CBMutableService(type: UUIDs.hidService, primary: true)

        // HID 쪽 값은 모두 동적(value: nil)으로 두고 읽기 요청에 직접 답한다. 전부 암호화(페어링) 필수.
        let protocolMode = CBMutableCharacteristic(
            type: UUIDs.protocolMode, properties: [.read, .writeWithoutResponse], value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired])

        let hidInfo = CBMutableCharacteristic(
            type: UUIDs.hidInformation, properties: .read, value: nil,
            permissions: .readEncryptionRequired)

        let controlPoint = CBMutableCharacteristic(
            type: UUIDs.hidControlPoint, properties: .writeWithoutResponse, value: nil,
            permissions: .writeEncryptionRequired)

        let reportMap = CBMutableCharacteristic(
            type: UUIDs.reportMap, properties: .read, value: nil,
            permissions: .readEncryptionRequired)

        let input = CBMutableCharacteristic(
            type: UUIDs.report, properties: [.read, .notifyEncryptionRequired], value: nil,
            permissions: .readEncryptionRequired)
        input.descriptors = [
            CBMutableDescriptor(type: UUIDs.reportReference, value: NSData(data: Data([Self.reportID, 0x01]))),
        ]

        let output = CBMutableCharacteristic(
            type: UUIDs.report, properties: [.read, .write, .writeWithoutResponse], value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired])
        output.descriptors = [
            CBMutableDescriptor(type: UUIDs.reportReference, value: NSData(data: Data([Self.reportID, 0x02]))),
        ]

        let consumer = CBMutableCharacteristic(
            type: UUIDs.report, properties: [.read, .notifyEncryptionRequired], value: nil,
            permissions: .readEncryptionRequired)
        consumer.descriptors = [
            CBMutableDescriptor(type: UUIDs.reportReference, value: NSData(data: Data([Self.consumerReportID, 0x01]))),
        ]

        let bootInput = CBMutableCharacteristic(
            type: UUIDs.bootKeyboardInput, properties: [.read, .notifyEncryptionRequired], value: nil,
            permissions: .readEncryptionRequired)

        let bootOutput = CBMutableCharacteristic(
            type: UUIDs.bootKeyboardOutput, properties: [.read, .write, .writeWithoutResponse], value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired])

        inputReportChar = input
        consumerReportChar = consumer
        bootInputChar = bootInput
        service.characteristics = [protocolMode, hidInfo, controlPoint, reportMap,
                                   input, output, consumer, bootInput, bootOutput]
        return service
    }

    private func startAdvertising() {
        guard let manager, !isAdvertising else { return }
        manager.startAdvertising([
            CBAdvertisementDataLocalNameKey: advertisedName,
            CBAdvertisementDataServiceUUIDsKey: [UUIDs.hidServiceAdvertised],
        ])
    }

    private func readValue(for characteristic: CBCharacteristic) -> Data? {
        switch characteristic.uuid {
        case UUIDs.reportMap: return Self.reportMap
        case UUIDs.hidInformation: return Self.hidInformation
        case UUIDs.protocolMode: return Data([0x01]) // Report Protocol
        case UUIDs.report, UUIDs.bootKeyboardInput:
            if characteristic === consumerReportChar { return Data([0, 0]) }
            if characteristic === inputReportChar || characteristic === bootInputChar
                || characteristic.properties.contains(.notifyEncryptionRequired) {
                return lastReport
            }
            return Data([0x00]) // 출력 리포트(LED)
        case UUIDs.bootKeyboardOutput: return Data([0x00])
        default: return nil
        }
    }

    /// 아이폰이 뭔가를 읽거나 썼을 때 호출. 구독이 없으면 잠시 뒤 서비스 새로고침을 건다.
    private func noteCentralActivity(_ central: CBCentral) {
        guard subscribers.isEmpty else { return }
        if !isLinkedWithoutSubscription {
            isLinkedWithoutSubscription = true
            Log.write("BLE: 아이폰 접속 감지(\(central.identifier)) — 아직 구독 없음")
            notifyStatus()
        }
        guard !refreshPending, refreshAttempts < Self.maxAutoRefreshAttempts else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.refreshDelay) { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            guard self.subscribers.isEmpty else { return }
            self.refreshAttempts += 1
            Log.write("BLE: 구독이 안 와서 서비스 새로고침 (자동 \(self.refreshAttempts)/\(Self.maxAutoRefreshAttempts))")
            self.refreshGATT()
        }
    }

    /// 임시 서비스를 추가/제거해서 아이폰이 서비스를 다시 탐색하게 만든다. 메뉴에서 수동으로도 부를 수 있다.
    func refreshGATT() {
        guard let manager, manager.state == .poweredOn, servicesAdded else { return }
        if let service = refreshService {
            manager.remove(service)
            refreshService = nil
            Log.write("BLE: 임시 서비스 제거 (Service Changed)")
        } else {
            let service = CBMutableService(type: CBUUID(nsuuid: UUID()), primary: true)
            service.characteristics = [
                CBMutableCharacteristic(type: CBUUID(nsuuid: UUID()), properties: .read,
                                        value: Data([0]), permissions: .readable),
            ]
            refreshService = service
            manager.add(service)
            Log.write("BLE: 임시 서비스 추가 (Service Changed)")
        }
    }

    /// 메뉴의 "연결 새로고침": 자동 시도 횟수 제한도 초기화한다.
    func manualRefresh() {
        refreshAttempts = 0
        Log.write("BLE: 수동 새로고침")
        refreshGATT()
    }

    private func notifyStatus() {
        onStatusChange?()
    }
}

// MARK: - CBPeripheralManagerDelegate

extension BLEKeyboard: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        bluetoothState = peripheral.state
        Log.write("BLE: 상태 = \(peripheral.state.rawValue) (5=켜짐, 4=꺼짐, 3=권한 없음)")
        switch peripheral.state {
        case .poweredOn:
            // 블루투스가 (다시) 켜질 때마다 서비스를 처음부터 등록한다.
            // Apple 문서: 꺼졌다 켜지면 로컬 GATT 데이터베이스가 지워지므로 서비스를 다시 추가해야 한다.
            // 기기 정보 → HID 순서로 추가 (didAdd 콜백에서 이어서 진행)
            peripheral.removeAllServices()
            servicesAdded = false
            peripheral.add(buildDeviceInfoService())
        default:
            servicesAdded = false
            inputReportChar = nil
            consumerReportChar = nil
            bootInputChar = nil
            isAdvertising = false
            subscribers.removeAll()
            isLinkedWithoutSubscription = false
            refreshService = nil
            queue.removeAll()
        }
        notifyStatus()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            lastError = "서비스 추가 실패: \(error.localizedDescription)"
            Log.write("BLE: \(lastError!) [\(service.uuid)]")
            notifyStatus()
            return
        }
        Log.write("BLE: 서비스 추가됨 \(service.uuid)")
        if service.uuid == UUIDs.deviceInfoService {
            peripheral.add(buildHIDService())
        } else if service.uuid == UUIDs.hidService {
            servicesAdded = true
            startAdvertising()
        }
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if let error {
            isAdvertising = false
            lastError = "광고 시작 실패: \(error.localizedDescription)"
            Log.write("BLE: \(lastError!)")
        } else {
            isAdvertising = true
            lastError = nil
            Log.write("BLE: '\(advertisedName)' 이름으로 광고 중")
        }
        notifyStatus()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didSubscribeTo characteristic: CBCharacteristic) {
        Log.write("BLE: 구독 \(central.identifier) → \(characteristic.uuid)")
        guard characteristic.uuid == UUIDs.report || characteristic.uuid == UUIDs.bootKeyboardInput else { return }
        let wasConnected = isConnected
        subscribers[central.identifier] = central
        isLinkedWithoutSubscription = false
        refreshAttempts = 0
        // 구독 직후 "아무 키도 안 눌림" 리포트를 한 번 보내야 일부 호스트가 멈추지 않는다.
        lastReport = Self.emptyReport
        queue.append(.keyboard(Self.emptyReport))
        drain()
        if !wasConnected { Log.write("BLE: 아이폰 연결됨") }
        notifyStatus()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didUnsubscribeFrom characteristic: CBCharacteristic) {
        Log.write("BLE: 구독 해제 \(central.identifier) ← \(characteristic.uuid)")
        // 키보드 리포트 구독이 풀릴 때만 연결이 끊긴 것으로 본다 (소비자 리포트도 같은 UUID라 객체로 구분)
        if characteristic === inputReportChar
            || (characteristic.uuid == UUIDs.report && characteristic !== consumerReportChar) {
            subscribers.removeValue(forKey: central.identifier)
            if subscribers.isEmpty {
                queue.removeAll()
                isLinkedWithoutSubscription = false
                Log.write("BLE: 아이폰 연결 끊김")
            }
            notifyStatus()
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        drain()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        noteCentralActivity(request.central)
        guard let value = readValue(for: request.characteristic) else {
            peripheral.respond(to: request, withResult: .attributeNotFound)
            return
        }
        guard request.offset <= value.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = value.subdata(in: request.offset ..< value.count)
        peripheral.respond(to: request, withResult: .success)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        if let first = requests.first { noteCentralActivity(first.central) }
        for r in requests {
            // LED 상태(Caps Lock 등)나 프로토콜 모드 변경. 키보드 동작에는 필요 없어서 기록만 한다.
            let hex = (r.value ?? Data()).map { String(format: "%02X", $0) }.joined()
            Log.write("BLE: 쓰기 \(r.characteristic.uuid) = \(hex)")
        }
        if let first = requests.first {
            peripheral.respond(to: first, withResult: .success)
        }
    }
}
