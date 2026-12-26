import Foundation

enum FrameResult: Equatable {
    case waiting
    case received(String)
    case rejected(String)
}

/// 物理キー列（macOS仮想キーコード）からテキストを復元する。
/// 形式: Q, 長さ4桁, 本文(1バイト2桁), CRC32 8桁, R。16進0〜15は物理キーA〜P。
struct FrameDecoder {
    static let startKey: UInt16 = 12   // Q
    static let endKey: UInt16 = 15     // R
    static let maxBytes = 1024
    static let maxGap: Double = 2.0
    // A B C D E F G H I J K L M N O P
    private static let digitKeys: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35]

    private enum Phase { case idle, length, body, crc, end }

    private var phase = Phase.idle
    private var nibbles = 0
    private var acc: UInt32 = 0
    private var length = 0
    private var body: [UInt8] = []
    private var crc: UInt32 = 0
    private var last: Double = 0
    /// 現在のフレームで受理したキー数（待機中は0）
    private(set) var count = 0

    init() {}

    mutating func reset() {
        phase = .idle
        nibbles = 0
        acc = 0
        length = 0
        body = []
        crc = 0
        last = 0
        count = 0
    }

    mutating func feed(_ key: UInt16, now: Double) -> FrameResult {
        guard now.isFinite else { return fail("時刻が不正です") }
        if phase == .idle {
            guard key == Self.startKey else { return fail("開始キーではありません") }
            reset()
            phase = .length
            last = now
            count = 1
            return .waiting
        }
        guard now >= last else { return fail("時刻が不正です") }
        guard now - last <= Self.maxGap else { return fail("入力が2秒以上途切れました") }
        last = now
        count += 1

        if phase == .end {
            guard key == Self.endKey else { return fail("終了キーがありません") }
            return finish()
        }
        guard let d = Self.digitKeys.firstIndex(of: key) else { return fail("想定外のキーです") }
        acc = (acc << 4) | UInt32(d)
        nibbles += 1

        switch phase {
        case .length:
            if nibbles == 4 {
                length = Int(acc)
                guard (1...Self.maxBytes).contains(length) else { return fail("文字数が範囲外です") }
                body.reserveCapacity(length)
                phase = .body
                nibbles = 0
                acc = 0
            }
        case .body:
            if nibbles == 2 {
                body.append(UInt8(truncatingIfNeeded: acc))
                nibbles = 0
                acc = 0
                if body.count == length { phase = .crc }
            }
        case .crc:
            if nibbles == 8 {
                crc = acc
                nibbles = 0
                acc = 0
                phase = .end
            }
        case .idle, .end:
            break
        }
        return .waiting
    }

    private mutating func fail(_ message: String) -> FrameResult {
        reset()
        return .rejected(message)
    }

    private mutating func finish() -> FrameResult {
        let data = body
        let expected = crc
        reset()
        guard Self.crc32(data) == expected else { return .rejected("検査値が一致しません") }
        let text = String(decoding: data, as: UTF8.self)
        guard Array(text.utf8) == data else { return .rejected("UTF-8として不正です") }
        let bad = text.unicodeScalars.contains { u in
            (u.value < 0x20 && u.value != 0x0A && u.value != 0x09) || (0x7F...0x9F).contains(u.value)
        }
        guard !bad else { return .rejected("使用できない制御文字が含まれています") }
        return .received(text)
    }

    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    /// CRC32 IEEE
    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    /// 試験用: テキストを送出キー列に変換する（範囲外はnil）
    static func encode(_ text: String) -> [UInt16]? {
        let bytes = Array(text.utf8)
        guard (1...maxBytes).contains(bytes.count) else { return nil }
        func hex(_ v: UInt32, _ n: Int) -> [UInt16] {
            (0..<n).reversed().map { digitKeys[Int((v >> ($0 * 4)) & 0xF)] }
        }
        var keys: [UInt16] = [startKey]
        keys += hex(UInt32(bytes.count), 4)
        for b in bytes { keys += hex(UInt32(b), 2) }
        keys += hex(crc32(bytes), 8)
        keys.append(endKey)
        return keys
    }
}

/// 縦スクロールの平滑化。60Hzのtickで約8フレームに分配する。
struct Smoother {
    static let frames = 8
    static let limit = 240
    private(set) var pending = 0
    private var step = 0
    private let frames: Int
    private let limit: Int

    /// 既定は2.1までと同じ。Webスクロールは短い分割と小さい上限で使う
    init(frames: Int = Smoother.frames, limit: Int = Smoother.limit) {
        self.frames = max(1, frames)
        self.limit = max(1, limit)
    }

    mutating func push(_ pixels: Int) {
        guard pixels != 0 else { return }
        if (pending > 0 && pixels < 0) || (pending < 0 && pixels > 0) { pending = 0 }
        let p = max(-limit, min(limit, pixels))
        pending = max(-limit, min(limit, pending + p))
        step = (abs(pending) + frames - 1) / frames
    }

    mutating func tick() -> Int {
        guard pending != 0 else {
            step = 0
            return 0
        }
        let n = min(max(step, 1), abs(pending))
        let out = pending > 0 ? n : -n
        pending -= out
        if pending == 0 { step = 0 }
        return out
    }

    mutating func reset() {
        pending = 0
        step = 0
    }
}
