import AppKit

// 메뉴 막대 전용 앱 (Dock 아이콘 없음)
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.accessory)
app.run()
