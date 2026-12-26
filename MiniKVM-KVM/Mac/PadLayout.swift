import AppKit

enum PadLayout {
    private static let requiredWidth: CGFloat = 2560
    private static let requiredHeight: CGFloat = 1440
    private static let eps: CGFloat = 0.001

    /// AppKit(左下基準) <-> AX(主画面左上基準・下向き)。対合なので双方向に使える。
    static func ax(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        let r = rect.standardized
        return CGRect(x: r.minX, y: primaryTop - r.maxY, width: r.width, height: r.height)
    }

    static func screenIndex(window: CGRect, frames: [CGRect], primaryTop: CGFloat) -> Int? {
        let w = window.standardized
        guard primaryTop.isFinite, isValid(w) else { return nil }
        let win = ax(w, primaryTop: primaryTop)
        let half = win.width * win.height * 0.5
        var found: Int?
        for (i, raw) in frames.enumerated() {
            let f = raw.standardized
            guard isValid(f) else { continue }
            let inter = win.intersection(f)
            guard !inter.isNull else { continue }
            if inter.width * inter.height > half {
                if found != nil { return nil }
                found = i
            }
        }
        guard let idx = found else { return nil }
        let s = frames[idx].standardized
        guard abs(s.width - requiredWidth) <= eps,
              abs(s.height - requiredHeight) <= eps else { return nil }
        return idx
    }

    static func target(local: CGRect, screen: CGRect, visible: CGRect, primaryTop: CGFloat) -> CGRect? {
        let l = local.standardized
        let s = screen.standardized
        let v = visible.standardized
        guard primaryTop.isFinite, isValid(l), isValid(s), isValid(v) else { return nil }
        let g = marker(local: l, screen: s)
        guard g.minX >= v.minX - eps, g.minY >= v.minY - eps,
              g.maxX <= v.maxX + eps, g.maxY <= v.maxY + eps else { return nil }
        return ax(g, primaryTop: primaryTop)
    }

    static func marker(local: CGRect, screen: CGRect) -> CGRect {
        let l = local.standardized
        let s = screen.standardized
        return CGRect(x: s.minX + l.minX, y: s.maxY - l.maxY, width: l.width, height: l.height)
    }

    private static func isValid(_ r: CGRect) -> Bool {
        r.minX.isFinite && r.minY.isFinite && r.width.isFinite && r.height.isFinite
            && r.width > 0 && r.height > 0
    }
}
