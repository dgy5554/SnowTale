import Cocoa
import SpriteKit

// MARK: - 专注雪人：专注 25 分钟，雪人一点点长高，到点完工放烟花；中途放弃就化掉
//
// 只在主进程里跑。起止时间存在 UserDefaults，退出重开后接着长。

@MainActor enum Focus {
    static let minutes = 25
    private static let startKey = "snowtale.focusStart", endKey = "snowtale.focusEnd"
    private(set) static var start: Date?
    private(set) static var end: Date?
    static var celebrate = false

    static var isOn: Bool { end != nil }
    static var minutesLeft: Int { end.map { max(1, Int(ceil($0.timeIntervalSinceNow / 60))) } ?? 0 }
    static var progress: CGFloat {
        guard let s = start, let e = end else { return 0 }
        return CGFloat(max(0, min(1, -s.timeIntervalSinceNow / e.timeIntervalSince(s))))
    }

    static func load() {
        let ud = UserDefaults.standard
        guard let s = ud.object(forKey: startKey) as? Date, let e = ud.object(forKey: endKey) as? Date else { return }
        if e > Date(), s < e { start = s; end = e } else { clear() }
    }

    static func begin() {
        start = Date()
        end = Date().addingTimeInterval(Double(minutes) * 60)
        celebrate = false
        UserDefaults.standard.set(start, forKey: startKey)
        UserDefaults.standard.set(end, forKey: endKey)
    }

    static func clear() {
        start = nil; end = nil
        UserDefaults.standard.removeObject(forKey: startKey)
        UserDefaults.standard.removeObject(forKey: endKey)
    }
}

@MainActor final class FocusSnowman {
    static let radii: [CGFloat] = [40, 29, 21]
    let x: CGFloat
    let parts: [Snowball]
    let sign = SKNode()
    private let label = SKLabelNode(text: "")
    var tick: CGFloat = 1
    var nextHelp: CGFloat = 4

    init(x: CGFloat, body: SKTexture, specks: SKTexture, parent: SKNode) {
        self.x = x
        parts = Self.radii.map { _ in Snowball(body: body, specks: specks) }
        for p in parts { p.x = x; parent.addChild(p.node) }
        let post = SKSpriteNode(color: NSColor(calibratedRed: 0.45, green: 0.28, blue: 0.14, alpha: 1), size: CGSize(width: 4, height: 34))
        post.position = CGPoint(x: 0, y: 17)
        let board = SKShapeNode(rectOf: CGSize(width: 54, height: 22), cornerRadius: 4)
        board.fillColor = NSColor(calibratedRed: 0.66, green: 0.43, blue: 0.23, alpha: 1)
        board.strokeColor = NSColor(calibratedRed: 0.45, green: 0.28, blue: 0.14, alpha: 1)
        board.lineWidth = 1.5
        board.position = CGPoint(x: 0, y: 42)
        label.fontName = "PingFangSC-Semibold"
        label.fontSize = 12.5
        label.fontColor = .white
        label.verticalAlignmentMode = .center
        label.position = board.position
        label.zPosition = 0.2
        for n in [post, board, label] { sign.addChild(n) }
        sign.position = CGPoint(x: x - 74, y: 0)
        sign.zPosition = 6.6
        parent.addChild(sign)
    }

    /// 0–40% 滚身子，40–70% 滚肚子，70–90% 滚脑袋，最后 10% 戴帽子围围巾
    func grow(to p: CGFloat, groundY: CGFloat) {
        let spans: [(CGFloat, CGFloat)] = [(0, 0.4), (0.4, 0.3), (0.7, 0.2)]
        var under: Snowball?
        for (i, part) in parts.enumerated() {
            let k = max(0, min(1, (p - spans[i].0) / spans[i].1))
            part.node.isHidden = i > 0 && k <= 0
            part.r = 7 + (Self.radii[i] - 7) * k
            part.y = under.map { $0.y + $0.r + part.r * 0.82 } ?? groundY + part.r - 1.5
            part.node.zPosition = 6.5 + CGFloat(i) * 0.3
            part.layout()
            under = part
        }
    }

    func showTime(_ minutes: Int) {
        let s = "\(minutes) 分钟"
        if label.text != s { label.text = s }
    }

    func setHidden(_ hidden: Bool) {
        sign.isHidden = hidden
        if hidden { for p in parts { p.node.isHidden = true } } else { tick = 1 }
    }
}

extension SnowScene {
    func stepFocus(_ dt: CGFloat) {
        guard !Cfg.isWorkerProcess, !hasFullscreenApp else { return }
        guard Focus.isOn || Focus.celebrate else {
            if let f = focusSnowman { meltFocus(f) }
            return
        }
        if focusSnowman == nil, let bt = ballTex, let st = speckTex {
            let x = min(size.width - 70, max(size.width - 210, (dockRect?.maxX ?? 0) + 120))
            focusSnowman = FocusSnowman(x: x, body: bt, specks: st, parent: world)
        }
        guard let f = focusSnowman else { return }
        if Focus.celebrate { finishFocus(f); return }
        f.tick += dt
        if f.tick >= 0.5 {
            f.tick = 0
            let p = Focus.progress
            f.grow(to: p, groundY: ground?.topY ?? 0)
            f.showTime(Focus.minutesLeft)
            if p >= 0.9, f.parts[2].decor == nil { makeSnowman(f.parts) }
        }
        f.nextHelp -= dt
        if f.nextHelp <= 0 {
            f.nextHelp = rnd(18, 34)
            guard canUseLadder else { return }
            buddies.filter { readyToClimb($0) }.min { abs($0.x - f.x) < abs($1.x - f.x) }?.errand = rnd(2.4, 4)
        }
    }

    /// 跑去给雪人添雪，拍一拍再走
    func stepHelper(_ b: SnowBuddy, _ dt: CGFloat) -> Bool {
        guard var left = b.errand else { return false }
        guard let f = focusSnowman, Focus.isOn else { b.errand = nil; return false }
        if b.falling { return false }
        let gap = f.parts[0].r + 15
        guard walkBuddy(b, to: b.x > f.x ? f.x + gap : f.x - gap, speed: 120, dt: dt) else { return true }
        b.dir = b.x < f.x ? 1 : -1
        b.root.xScale = b.dir
        b.pawF.zRotation = 0.5 + sin(t * 13) * 0.6
        if CGFloat.random(in: 0...1) < dt * 7 {
            spawnClump(at: CGPoint(x: b.x + b.dir * 12, y: b.y + rnd(14, 34)), vel: CGVector(dx: b.dir * rnd(10, 50), dy: rnd(20, 70)),
                       sourceID: -3, discardOnLanding: true)
        }
        left -= dt
        b.errand = left > 0 ? left : nil
        if left <= 0 {
            b.pawF.zRotation = 0
            b.groundSide = b.x < size.width / 2 ? -1 : 1
            b.action = .stroll; b.timer = rnd(2.5, 4.5)
        }
        return true
    }

    private func finishFocus(_ f: FocusSnowman) {
        Focus.celebrate = false
        focusSnowman = nil
        f.grow(to: 1, groundY: ground?.topY ?? 0)
        f.sign.run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
        // 完工后变成普通雪人，可以拖、可以被砸
        for (i, p) in f.parts.enumerated() {
            if i == 0 { p.pile = ground } else { p.below = f.parts[i - 1] }
            balls.append(p)
        }
        if f.parts[2].decor == nil { makeSnowman(f.parts) }
        showBanner("🎉 专注完成")
        for i in 0..<7 {
            world.run(.sequence([.wait(forDuration: Double(i) * 0.38), .run { [weak self] in
                guard let self, !self.hasFullscreenApp else { return }
                self.spawnFireworkBurst(at: CGPoint(x: f.x + rnd(-170, 120), y: rnd(210, 400)))
            }]))
        }
        for b in buddies where readyToClimb(b) {
            b.vy = rnd(200, 280)
            b.falling = true
            spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 34), hearts: true)
        }
    }

    private func meltFocus(_ f: FocusSnowman) {
        focusSnowman = nil
        f.sign.run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
        for (i, p) in f.parts.enumerated() {
            let sink = SKAction.group([.moveTo(y: 3, duration: 2.6), .scaleX(to: 1.5, duration: 2.6), .scaleY(to: 0.12, duration: 2.6)])
            sink.timingMode = .easeIn
            p.node.run(.sequence([.wait(forDuration: Double(2 - i) * 0.12), sink, .fadeOut(withDuration: 0.9), .removeFromParent()]))
        }
    }
}
