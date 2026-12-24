import Cocoa

// Check if launched as a dedicated secondary-display worker process (isolates 60Hz external VSync
// from 120Hz ProMotion main thread so SpriteKit's SKDisplayLink never stalls either screen!)
let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--worker-screen"), idx + 1 < args.count {
    Cfg.isWorkerProcess = true
    Cfg.workerScreenName = args[idx + 1]
    if let pIdx = args.firstIndex(of: "--parent-pid"), pIdx + 1 < args.count,
       let ppid = Int32(args[pIdx + 1]) {
        Cfg.parentPID = ppid
    }
} else {
    let lockFD = open("/tmp/winter-is-coming.\(getuid()).lock", O_CREAT | O_RDWR, 0o644)
    if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
        print("❄︎ 冬雪已经在飘了 — 请查看菜单栏的 ❄︎ 图标。")
        exit(0)
    }
}

Cfg.load()

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // no Dock icon
    app.run()
}
