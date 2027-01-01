# mini-anything

## [MiniKVM Portrait 0.4.7（Mac・iPad）](MiniKVM-Portrait-Mac/はじめに.md)

[Mac用ZIPとiPad用TXTをダウンロード](https://github.com/kyogen-hekii/mini-anything/releases/tag/portrait-v0.4.7)

iPad miniの縦画面でRex、Chrome、Claude Desktopのウィンドウを切り替え、追随を速めたスクロール、3段階のスクロール量、2本指ピンチによる拡大・縮小、下部の矢印・BS・Delの連打と長押し、⌘C・⌘Vなどの編集ショートカット、左右スワイプの横スクロール、Haas Dictationの音声入力を使える試用版です。[音声入力の初期設定](MiniKVM-Portrait-Mac/音声入力.md)を確認してください。Macアプリと[iPad用ブックマーク](MiniKVM-Portrait-Mac/iPad/bookmark.txt)は、ともに0.4.7を使用してください。

公開版のブックマークを使う前に、手元のコピーで `comet.example.invalid` または `comet-alt.example.invalid` を実際の接続先ホスト名かIPアドレスに置き換えてください。接続先を設定したファイルは公開しないでください。

## [MiniKVM Portrait Lab 0.1.0](MiniKVM-Portrait-Lab/はじめに.md)

Macの縦長画面を横向きに転送し、iPadで縦に戻す試作です。[比較デモ](MiniKVM-Portrait-Lab/Compare.html)をダウンロードしてブラウザで開くと、変換前後の文字を見比べられます。

実機で使う場合は、手元の `MiniKVM-Portrait-Lab/iPad` 内の `bookmark.txt` と `Install.html` で `comet.example.invalid` または `comet-alt.example.invalid` を接続先のホスト名かIPアドレスに置き換えてください。再ビルド時は `Source/Client/src/live.js` にも同じ変更が必要です。接続先を設定したファイルは公開しないでください。

## [Akapen Pad 1.0](Akapen-Pad/はじめに.md)

iPad miniからKVM経由でMacの承認画面を読み、項目ごとに判断できます。[Macアプリとデモ](Akapen-Pad/)と[Claude Code用スキル](Akapen-Pad/akapen-pad/)を収録しています。

## MiniKVM 7.4.0

[MiniKVM Desk 2.3.0](MiniKVM-KVM/README.md) では、RexとChromeのウィンドウを登録して切り替えられます。2.3.0ではChromeとClaude Desktopで読み取りスクロールを使えます。[iPad用ブックマーク](MiniKVM-KVM/iPad/bookmark.txt)とコピー用の [Install.html](MiniKVM-KVM/iPad/Install.html) は7.4.0です。読みやすい形式の mini.js と既存の試験コードは4.0用です。Chrome拡張 [MiniKVM Tabs 1.0](MiniKVM-KVM/Chrome/) で専用ウィンドウのタブを切り替えられます。

iPadからComet Pro経由でMacを操作するためのアプリです。[導入と操作手順](MiniKVM-KVM/はじめに.md)をご覧ください。

公開版では接続先を `comet.example.invalid` と `comet-alt.example.invalid` に置き換えています。利用前に、ローカルの [iPad フォルダ](MiniKVM-KVM/iPad) 内の各ファイルで、使用する接続先に対応する例示用ホスト名を実際のホスト名またはIPアドレスに置き換えてください。変更したファイルは公開しないでください。

Macアプリはローカル署名版で、Appleの公証は取得していません。
