import AppKit

func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}
func vis(_ f: CGRect) -> CGRect { r(f.minX, f.minY, f.width, f.height - 25) }

let artifact = r(819, 32, 922, 1404)
let app = r(758, 32, 1044, 1404)
let mark = r(1152, 0, 256, 64)
let w = r(100, 100, 800, 600)

// 主画面 2560x1440 + 左右上下
let top: CGFloat = 1440
let primary = r(0, 0, 2560, 1440)
let left = r(-2560, 0, 2560, 1440)
let right = r(2560, 0, 2560, 1440)
let above = r(0, 1440, 2560, 1440)
let below = r(0, -1440, 2560, 1440)
let frames = [primary, left, right, above, below]

// ax
precondition(PadLayout.ax(primary, primaryTop: top) == primary)
precondition(PadLayout.ax(r(10, 20, 30, 40), primaryTop: top) == r(10, 1380, 30, 40))
precondition(PadLayout.ax(above, primaryTop: top) == r(0, -1440, 2560, 1440))
precondition(PadLayout.ax(below, primaryTop: top) == r(0, 1440, 2560, 1440))
for f in frames { precondition(PadLayout.ax(PadLayout.ax(f, primaryTop: top), primaryTop: top) == f) }

// target / screenIndex / marker
let expected: [(art: CGRect, app: CGRect, mark: CGRect, markAX: CGRect)] = [
    (r(819, 32, 922, 1404), r(758, 32, 1044, 1404), r(1152, 1376, 256, 64), r(1152, 0, 256, 64)),
    (r(-1741, 32, 922, 1404), r(-1802, 32, 1044, 1404), r(-1408, 1376, 256, 64), r(-1408, 0, 256, 64)),
    (r(3379, 32, 922, 1404), r(3318, 32, 1044, 1404), r(3712, 1376, 256, 64), r(3712, 0, 256, 64)),
    (r(819, -1408, 922, 1404), r(758, -1408, 1044, 1404), r(1152, 2816, 256, 64), r(1152, -1440, 256, 64)),
    (r(819, 1472, 922, 1404), r(758, 1472, 1044, 1404), r(1152, -64, 256, 64), r(1152, 1440, 256, 64)),
]
for (i, e) in expected.enumerated() {
    let s = frames[i], v = vis(s)
    precondition(PadLayout.target(local: artifact, screen: s, visible: v, primaryTop: top) == e.art)
    precondition(PadLayout.target(local: app, screen: s, visible: v, primaryTop: top) == e.app)
    precondition(PadLayout.screenIndex(window: e.art, frames: frames, primaryTop: top) == i)
    precondition(PadLayout.screenIndex(window: e.app, frames: frames, primaryTop: top) == i)
    precondition(PadLayout.marker(local: mark, screen: s) == e.mark)
    precondition(PadLayout.ax(e.mark, primaryTop: top) == e.markAX)
}

// 同サイズ2枚・50%超判定
let pair = [primary, right]
precondition(PadLayout.screenIndex(window: w, frames: pair, primaryTop: top) == 0)
precondition(PadLayout.screenIndex(window: r(2660, 100, 800, 600), frames: pair, primaryTop: top) == 1)
precondition(PadLayout.screenIndex(window: r(2660, 100, 800, 600), frames: [right, primary], primaryTop: top) == 0)
precondition(PadLayout.screenIndex(window: r(1960, 100, 1000, 800), frames: pair, primaryTop: top) == 0)
precondition(PadLayout.screenIndex(window: r(2160, 100, 1000, 800), frames: pair, primaryTop: top) == 1)
precondition(PadLayout.screenIndex(window: r(2060, 100, 1000, 800), frames: pair, primaryTop: top) == nil)
precondition(PadLayout.screenIndex(window: r(100, -400, 1000, 800), frames: [primary, above], primaryTop: top) == nil)
precondition(PadLayout.screenIndex(window: r(100, -500, 1000, 800), frames: [primary, above], primaryTop: top) == 1)
precondition(PadLayout.screenIndex(window: r(2060, 100, 1000, 800), frames: [primary], primaryTop: top) == nil)
precondition(PadLayout.screenIndex(window: r(1960, 100, 1000, 800), frames: [primary], primaryTop: top) == 0)
precondition(PadLayout.screenIndex(window: r(6000, 100, 800, 600), frames: frames, primaryTop: top) == nil)

// 無効サイズ
precondition(PadLayout.screenIndex(window: w, frames: [r(0, 0, 1920, 1080)], primaryTop: 1080) == nil)
precondition(PadLayout.screenIndex(window: w, frames: [r(0, 0, 2560, 1600)], primaryTop: 1600) == nil)
precondition(PadLayout.screenIndex(window: w, frames: [r(0, 0, 1440, 2560)], primaryTop: 2560) == nil)
let mixed = [primary, r(2560, 0, 3840, 2160)]
precondition(PadLayout.screenIndex(window: w, frames: mixed, primaryTop: top) == 0)
precondition(PadLayout.screenIndex(window: r(2660, 100, 800, 600), frames: mixed, primaryTop: top) == nil)
precondition(PadLayout.screenIndex(window: w, frames: [], primaryTop: top) == nil)
precondition(PadLayout.screenIndex(window: r(100, 100, 0, 600), frames: frames, primaryTop: top) == nil)

// 主画面 1440x900 + 外部 2560x1440
let top9: CGFloat = 900
let laptop = r(0, 0, 1440, 900)
let ext = r(1440, 0, 2560, 1440)
let extUp = r(-560, 900, 2560, 1440)
precondition(PadLayout.ax(ext, primaryTop: top9) == r(1440, -540, 2560, 1440))
precondition(PadLayout.ax(extUp, primaryTop: top9) == r(-560, -1440, 2560, 1440))
let ea = r(2259, -508, 922, 1404)
precondition(PadLayout.target(local: artifact, screen: ext, visible: vis(ext), primaryTop: top9) == ea)
precondition(PadLayout.target(local: app, screen: ext, visible: vis(ext), primaryTop: top9) == r(2198, -508, 1044, 1404))
precondition(PadLayout.screenIndex(window: ea, frames: [laptop, ext], primaryTop: top9) == 1)
precondition(PadLayout.screenIndex(window: w, frames: [laptop, ext], primaryTop: top9) == nil)
precondition(PadLayout.target(local: artifact, screen: laptop, visible: vis(laptop), primaryTop: top9) == nil)
precondition(PadLayout.marker(local: mark, screen: ext) == r(2592, 1376, 256, 64))
precondition(PadLayout.ax(PadLayout.marker(local: mark, screen: ext), primaryTop: top9) == r(2592, -540, 256, 64))
let ua = r(259, -1408, 922, 1404)
precondition(PadLayout.target(local: artifact, screen: extUp, visible: vis(extUp), primaryTop: top9) == ua)
precondition(PadLayout.screenIndex(window: ua, frames: [laptop, extUp], primaryTop: top9) == 1)
precondition(PadLayout.marker(local: mark, screen: extUp) == r(592, 2276, 256, 64))

// 可視範囲不足
func t(_ l: CGRect, _ v: CGRect) -> CGRect? {
    PadLayout.target(local: l, screen: primary, visible: v, primaryTop: top)
}
precondition(t(artifact, r(0, 0, 2560, 1400)) == nil)
precondition(t(artifact, r(0, 80, 2560, 1335)) == nil)
precondition(t(artifact, r(0, 0, 1700, 1415)) == nil)
precondition(t(app, r(800, 0, 1760, 1415)) == nil)
precondition(t(artifact, r(800, 0, 1760, 1415)) == r(819, 32, 922, 1404))
precondition(t(r(819, 40, 922, 1404), primary) == nil)
precondition(t(artifact, r(819, 4, 922, 1404)) == r(819, 32, 922, 1404))
precondition(t(app, r(70, 0, 2490, 1415)) == r(758, 32, 1044, 1404))
precondition(PadLayout.target(local: artifact, screen: left, visible: vis(primary), primaryTop: top) == nil)

print("PASS MULTI")
runWorkspaceTests()
runWebScrollTests()
