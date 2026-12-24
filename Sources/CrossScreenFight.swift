import Cocoa
import SpriteKit

// MARK: - 隔空打雪仗：上下两块屏的小伙伴互相扔雪球，砸中得分，结束时亮比分
//
// fightAsk → fightOK 后两边各自计时开打。雪球过屏仍走 flyBall，只多带一个 fight 标记，
// 由接收方按自己屏上小伙伴的位置修正落点；被砸中的一方发 fightHit 给对方记分。

struct SnowFight {
    let up: Bool            // 对手在上方
    let peer: String
    let until: CGFloat
    var nextThrow: CGFloat
    var mine = 0
    var theirs = 0
}

extension SnowScene {
    private static let fightSeconds: CGFloat = 15

    func callFight(up: Bool) { manualFight = (up, t + 20) }

    private var canFight: Bool {
        canUseLadder && Cfg.snowballsEnabled && crossLadder == nil && ladderAsk == nil && !buddies.isEmpty
    }

    private func askForFight(up: Bool) {
        guard canFight, t > fightAskUntil, let peer = ladderPeer(up: up) else { return }
        fightAskUntil = t + 1.5
        SnowIPC.postPortal(["type": "fightAsk", "targetScreen": peer.localizedName, "from": hostScreen.localizedName, "up": up])
    }

    private func startFight(up: Bool, peer: String) {
        manualFight = nil
        fight = SnowFight(up: up, peer: peer, until: t + Self.fightSeconds, nextThrow: t + rnd(0.3, 0.8))
        for b in buddies where !b.falling {
            spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 34), hearts: false)
        }
    }

    func cancelFight() {
        manualFight = nil
        guard let f = fight else { return }
        fight = nil
        SnowIPC.postPortal(["type": "fightEnd", "targetScreen": f.peer])
    }

    func stepFight(_ dt: CGFloat) {
        guard var f = fight else {
            if let m = manualFight {
                if t > m.until { manualFight = nil } else { askForFight(up: m.up) }
                return
            }
            fightCooldown -= dt
            guard fightCooldown <= 0 else { return }
            fightCooldown = rnd(110, 200)
            if let up = [true, false].filter({ ladderPeer(up: $0) != nil }).randomElement() { askForFight(up: up) }
            return
        }
        guard Cfg.dockBuddyEnabled, Cfg.snowballsEnabled else { cancelFight(); return }
        if t >= f.until {
            fight = nil
            fightCooldown = rnd(110, 200)
            finishFight(f)
            return
        }
        // 最后两秒停手，让空中的雪球落完再算分
        if t >= f.nextThrow, t < f.until - 2 {
            f.nextThrow = t + rnd(0.35, 0.85)
            fight = f
            throwAcross(f)
        }
    }

    private func throwAcross(_ f: SnowFight) {
        guard let bt = ballTex, let st = speckTex, let peer = ladderPeer(up: f.up),
              let b = buddies.filter({ $0 !== draggedBuddy && !$0.falling && $0.wallSide == 0 && $0.ladderProgress < 0 && $0.climb == nil })
                .randomElement() else { return }
        let g = Cfg.gravity
        let from = CGPoint(x: b.x, y: b.y + 32)
        let seam = ladderSlots(with: peer)
        let crossX = max(seam.left, min(seam.right, b.x + rnd(-220, 220)))
        let vy: CGFloat, time: CGFloat
        if f.up {
            let left = rnd(480, 600)        // 冲过顶边时还剩的速度，决定在上屏飞多高
            vy = (left * left + 2 * g * max(0, size.height - from.y)).squareRoot()
            time = (vy - left) / g
        } else {
            vy = rnd(250, 340)
            time = (vy + (vy * vy + 2 * g * max(0, from.y - 20)).squareRoot()) / g
        }
        b.dir = crossX >= b.x ? 1 : -1
        b.root.xScale = b.dir
        b.jellyWobbleT = 0.3
        b.pawF.run(.sequence([.rotate(toAngle: 1.2, duration: 0.09), .rotate(toAngle: -0.7, duration: 0.12), .rotate(toAngle: 0, duration: 0.14)]))
        let ball = Snowball(body: bt, specks: st)
        ball.r = rnd(8, 11)
        ball.x = from.x
        ball.y = from.y
        ball.crossing = true
        ball.layout()
        ball.drop(vel: CGVector(dx: (crossX - from.x) / max(0.1, time), dy: vy), burst: true)
        world.addChild(ball.node)
        balls.append(ball)
    }

    /// 对面飞来的雪球：保留竖直速度，只修正横向速度，让它落向某个小伙伴（留一点失手）
    func aimedVelocity(from p: CGPoint, vel: CGVector) -> CGVector {
        let g = Cfg.gravity
        let shots = buddies.compactMap { b -> CGFloat? in
            let disc = vel.dy * vel.dy + 2 * g * (p.y - (b.y + 18))
            guard !b.falling, disc > 0 else { return nil }
            let time = (vel.dy + disc.squareRoot()) / g
            guard time > 0.15 else { return nil }
            let lead = b.action == .stroll ? b.dir * b.speed * time : 0
            let vx = (b.x + lead - p.x) / time
            return abs(vx) < 640 ? vx : nil
        }
        guard let vx = shots.randomElement() else { return vel }
        return CGVector(dx: vx + (Double.random(in: 0...1) < 0.3 ? rnd(-90, 90) : 0), dy: vel.dy)
    }

    func noteFightHit() {
        guard fight != nil else { return }
        fight?.theirs += 1
        if let peer = fight?.peer { SnowIPC.postPortal(["type": "fightHit", "targetScreen": peer]) }
    }

    private func finishFight(_ f: SnowFight) {
        let won = f.mine > f.theirs
        showBanner("\(won ? "🏆" : (f.mine == f.theirs ? "🤝" : "😵")) \(f.mine) : \(f.theirs)")
        guard won else { return }
        for b in buddies where !b.falling && b.climb == nil && b.wallSide == 0 && b.ladderProgress < 0 && b !== draggedBuddy {
            b.vy = rnd(190, 270)
            b.falling = true
            spawnBurstParticles(at: CGPoint(x: b.x, y: b.y + 34), hearts: true)
        }
    }

    func showBanner(_ text: String) {
        let label = SKLabelNode(text: text)
        label.fontName = "HelveticaNeue-Bold"
        label.fontSize = 46
        label.fontColor = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.26, alpha: 1)
        label.position = CGPoint(x: size.width / 2, y: 130)
        label.zPosition = 14
        label.setScale(0.2)
        world.addChild(label)
        label.run(.sequence([.scale(to: 1.15, duration: 0.18), .scale(to: 1, duration: 0.1), .wait(forDuration: 3),
                             .fadeOut(withDuration: 0.5), .removeFromParent()]))
    }

    func handleFightMessage(_ type: String, _ msg: [String: Any]) {
        switch type {
        case "fightAsk":
            guard canFight, let from = msg["from"] as? String else { return }
            let up = (msg["up"] as? Bool) ?? true
            startFight(up: !up, peer: from)
            SnowIPC.postPortal(["type": "fightOK", "targetScreen": from, "from": hostScreen.localizedName, "up": !up])
        case "fightOK":
            guard fight == nil, let from = msg["from"] as? String else { return }
            guard canFight else { SnowIPC.postPortal(["type": "fightEnd", "targetScreen": from]); return }
            startFight(up: !((msg["up"] as? Bool) ?? true), peer: from)
        case "fightHit":
            fight?.mine += 1
        case "fightEnd":
            fight = nil
        default:
            handleGondolaMessage(type, msg)
        }
    }
}
