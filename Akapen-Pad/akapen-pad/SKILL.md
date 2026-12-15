---
name: akapen-pad
description: iPad miniからKVM越しに、akapenのラウンドを一件ずつ読み、判断して回答するための縦型HTMLを作る。「akapen-padで」「iPadで承認」「KVM用にカードを出す」「縦画面で赤ペンを確認」など、akapen-deckやakapen-cardの内容を縦長に表示したいときに使う。元のラウンド、既存のスキル、OSの設定を変更しない。
---

# Akapen Pad

## 作るもの

対象ラウンドを1つ特定する。元の `rNN.json`、その `doc` が指す本文、あれば隣の `rNN.cards.json` を使う。新規案件のときは既存の akapen-core でラウンドを用意する。承認する人の代わりに回答や決定を作らない。

1. スキルが置かれたフォルダを `PAD` に、対象ラウンドのパスを `ROUND` に設定する。出力先は原稿とは別の書き込み可能な場所を指定する。
2. 次を実行する。Node.js 18以上が必要。コアの必要部分は同梱している。

```sh
node "$PAD/scripts/build-pad.mjs" "$ROUND" --out "$OUTPUT"
```

3. `OUTPUT` は `.pad.html` で終わるファイル名にする。別のカード資料を使う場合は `--cards "$CARDS"`。既存のカード情報を再生成したり、追加のAIサービスに資料を送ったりする必要はない。エラーがあれば何が不足しているかを確認する。IDや選択肢を勝手に変更しない。
4. 生成したHTMLをリンクで渡す。接続先Macの枠アプリを利用する場合は `open -a "Akapen Pad" "$OUTPUT"` で開ける。アプリ未導入のときもブラウザで開ける。bb内では実際に保存できた場合だけ `$BB_THREAD_STORAGE/akapen/<topic>-rNN.pad.html` に対応する `::inline-vis{source="thread-storage" file="akapen/<topic>-rNN.pad.html"}` を提示する。枠で開けるようにHTMLへの導線も残す。
5. 受け取った回答は元のラウンドと突き合わせる。たとえば新しい `rNN.reply.md` に保存し、次を実行する。下記は隣の `rNN.reply.json` に結果を書くため、既存回答を上書きしない場所で実行する。

```sh
node "$PAD/vendor/akapen-core/scripts/parse-reply.mjs" "$REPLY_MD" --round "$ROUND"
```

`unknownLines` や `unseen` がある場合は該当する項目を分けて報告する。特に `unseen` は人が明示的に同意したものとして扱わない。保留も同様。回答をどこに反映するかは元の akapen-core の手順に従う。自動で送信・マージ・公開しない。

## 画面の合わせ方

「左半分」をMacの枠とiPadのMiniKVMで同じように選ぶ。縦向きを最大限使う場合はMacのiPad mini用の枠に合わせて、iPadの「範囲」で四隅を合わせ「ここに固定」を押す。本文を大きくするにはPad内の文字サイズを使う。詳細は README.md。
