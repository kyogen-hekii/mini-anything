import Foundation

final class ClaudeRunner {
    private var process: Process?
    private var outHandle: FileHandle?
    private var errHandle: FileHandle?
    private var workDir: URL?
    private var timeoutItem: DispatchWorkItem?
    private var onUpdate: ((String) -> Void)?
    private var onDone: ((String?) -> Void)?
    private var token = 0
    private var running = false
    private var exited = false
    private var eof = false
    private var gotResult = false
    private var resultError: String?
    private var outBuf = Data()
    private var errTail = Data()
    private var output = ""

    init() {}

    deinit { if let p = process, p.isRunning { p.terminate() } }

    func start(_ text: String, update: @escaping (String) -> Void, done: @escaping (String?) -> Void) {
        func fail(_ m: String) { DispatchQueue.main.async { done(m) } }
        if running { fail("Claudeはすでに実行中です。停止してから送ってください。"); return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { fail("指示が空です。"); return }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        guard let cli = [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first(where: { fm.isExecutableFile(atPath: $0) }) else {
            fail("Claude Codeが見つかりません。通常の方法でインストールしてログインしてください。"); return
        }
        let dir = fm.temporaryDirectory.appendingPathComponent("MiniKVMClaude-" + UUID().uuidString, isDirectory: true)
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { fail("作業用の空フォルダを作成できませんでした。"); return }

        let src = ProcessInfo.processInfo.environment
        var env = ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": src["LANG"] ?? "en_US.UTF-8", "NO_COLOR": "1"]
        for k in ["USER", "LOGNAME", "TMPDIR"] { if let v = src[k] { env[k] = v } }

        let p = Process(), inP = Pipe(), outP = Pipe(), errP = Pipe()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = ["--safe-mode", "--tools", "", "--strict-mcp-config", "--disable-slash-commands",
                       "--permission-mode", "dontAsk", "--no-session-persistence", "--verbose",
                       "--include-partial-messages", "--output-format", "stream-json", "-p"]
        p.currentDirectoryURL = dir
        p.environment = env
        p.standardInput = inP
        p.standardOutput = outP
        p.standardError = errP

        token &+= 1
        let t = token
        running = true; exited = false; eof = false; gotResult = false; resultError = nil
        outBuf = Data(); errTail = Data(); output = ""
        process = p; workDir = dir; onUpdate = update; onDone = done
        outHandle = outP.fileHandleForReading
        errHandle = errP.fileHandleForReading

        outHandle?.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            DispatchQueue.main.async { self?.receive(d, t) }
        }
        errHandle?.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receiveErr(d, t) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.processExited(t) }
        }

        do { try p.run() } catch {
            _ = cleanup()
            fail("Claude Codeを起動できませんでした。")
            return
        }

        let w = inP.fileHandleForWriting
        _ = fcntl(w.fileDescriptor, F_SETNOSIGPIPE, 1)
        let data = Data(text.utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            try? w.write(contentsOf: data)
            try? w.close()
        }

        let item = DispatchWorkItem { [weak self] in
            guard let self, self.token == t, self.running else { return }
            self.terminateProcess()
            self.finish("10分を超えたため中止しました。")
        }
        timeoutItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 600, execute: item)
    }

    func stop() {
        guard running else { return }
        terminateProcess()
        finish("停止しました。")
    }

    private func terminateProcess() {
        guard let p = process, p.isRunning else { return }
        p.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }

    private func receive(_ d: Data, _ t: Int) {
        guard t == token, running else { return }
        var changed = false
        if d.isEmpty {
            eof = true
            if !outBuf.isEmpty { changed = parse(outBuf); outBuf = Data() }
            if changed { onUpdate?(output) }
            complete()
            return
        }
        outBuf.append(d)
        while let i = outBuf.firstIndex(of: 10) {
            if parse(outBuf[outBuf.startIndex..<i]) { changed = true }
            outBuf = Data(outBuf[outBuf.index(after: i)...])
        }
        if outBuf.count > 16 << 20 {
            terminateProcess()
            finish("Claudeの出力が大きすぎるため中止しました。")
            return
        }
        if changed { onUpdate?(output) }
    }

    private func parse(_ line: Data) -> Bool {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = o["type"] as? String else { return false }
        if type == "stream_event", let e = o["event"] as? [String: Any],
           e["type"] as? String == "content_block_delta",
           let dl = e["delta"] as? [String: Any], dl["type"] as? String == "text_delta",
           let s = dl["text"] as? String {
            output += s
            return true
        }
        if type == "result" {
            gotResult = true
            let r = o["result"] as? String
            if (o["is_error"] as? Bool) == true || (o["subtype"] as? String) != "success" {
                resultError = r ?? (o["subtype"] as? String) ?? "不明なエラー"
            } else if let r, !r.isEmpty, r != output {
                output = r
                return true
            }
        }
        return false
    }

    private func receiveErr(_ d: Data, _ t: Int) {
        guard t == token, running else { return }
        errTail.append(d)
        if errTail.count > 4096 { errTail = Data(errTail.suffix(2048)) }
    }

    private func processExited(_ t: Int) {
        guard t == token, running else { return }
        exited = true
        complete()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.token == t, self.running else { return }
            self.eof = true
            self.complete()
        }
    }

    private func complete() {
        guard running, exited, eof, let p = process else { return }
        let st = p.terminationStatus
        if let e = resultError {
            finish("Claudeがエラーを返しました。ログイン状態を確認してください。\n" + String(e.prefix(300)))
        } else if gotResult && st == 0 && p.terminationReason == .exit {
            finish(nil)
        } else if !gotResult && st == 0 && p.terminationReason == .exit {
            finish("Claudeから結果を受け取れませんでした。")
        } else {
            let detail = String(decoding: errTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            finish("Claude Codeが異常終了しました（コード\(st)）。ログイン状態とバージョンを確認してください。"
                   + (detail.isEmpty ? "" : "\n" + String(detail.suffix(300))))
        }
    }

    private func finish(_ msg: String?) {
        guard running else { return }
        let d = cleanup()
        d?(msg)
    }

    private func cleanup() -> ((String?) -> Void)? {
        running = false
        token &+= 1
        timeoutItem?.cancel(); timeoutItem = nil
        outHandle?.readabilityHandler = nil
        errHandle?.readabilityHandler = nil
        outHandle = nil; errHandle = nil
        process?.terminationHandler = nil
        process = nil
        if let dir = workDir { try? FileManager.default.removeItem(at: dir) }
        workDir = nil
        let d = onDone
        onDone = nil; onUpdate = nil
        return d
    }
}
