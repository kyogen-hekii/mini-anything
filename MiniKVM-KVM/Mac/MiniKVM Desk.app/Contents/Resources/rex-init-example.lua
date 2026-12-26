-- MiniKVM Desk 2.0／2.1 用: Rexの「前／次のセッション」の割り当て例
-- お使いのRexのinit.luaに次の2行を追加し、Rexに設定を読み込ませてください。
-- 同じキーを別の用途で使っている場合は追加しないでください。
rex.bind("ctrl+shift+cmd+j", "session.previous")
rex.bind("ctrl+shift+cmd+k", "session.next")

-- 一覧（session.switch）はRexの既定の cmd+k を使うため、追加は不要です。
-- cmd+k を変更している場合、Deskの「一覧」は動作しません。
-- 文字サイズ（Desk 2.1の⌃⌥⇧Y/H）もRexの既定の cmd+= ／ cmd+- を使うため、追加は不要です。
