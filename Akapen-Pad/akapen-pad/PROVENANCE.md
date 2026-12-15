# 出典

利用者提供の QR-Pack-f228384e にある akapen-core、akapen-card、akapen-deck の入力形式と操作仕様を基にした追加スキルです。配布先は同じスキル群を使う利用者の環境を想定しています。

- vendor/akapen-core/scripts 配下の build.mjs、parse-reply.mjs、lib/config.mjs、lib/markdown.mjs、lib/reply-format.mjs は、提供された akapen-core の同名ファイルです。ビルドは検証と描画用の関数を読み込みます。元のviewerの生成や外部サービスを起動するための一式は含めていません。
- scripts/lib/plan.mjs は提供された akapen-card の同名ファイルです。scripts/build-pad.mjs はそのカード生成処理を参考にしています。
- examples は架空のギャラリーツアーを題材にした確認専用データです。提供された案件例と、その案件の生成済み画面は配布物から除外しています。
- vendor/mermaid/mermaid.min.js は Mermaid 11.17.2 のブラウザ用バンドルです。ライセンスは vendor/mermaid/LICENSE にあります。Mermaid 図を含む案件のみ、生成HTML内にも同梱します。
