#!/bin/zsh
# Akapen Pad 1.0: Claude Code (CLI) 用スキルを ~/.claude/skills/akapen-pad にインストールします。
# - このファイルと同じフォルダ（相対パス）の内容だけを使います。ネットワーク通信なし。
# - 既にある場合は何も変更せず終了します。他のスキル・設定・認証情報には触れません。
# - Mac アプリ (Akapen Pad.app) は別配布物のためコピーしません。
emulate -R zsh
set -euo pipefail
umask 022

die() { print -u2 -- "エラー: $*"; exit 1; }

(( EUID != 0 )) || die "管理者(root/sudo)では実行しないでください。"
[[ -n ${HOME:-} && $HOME == /* && -d $HOME ]] || die "ホームフォルダを確認できません。"

src=${0:A:h}
skills=$HOME/.claude/skills
dest=$skills/akapen-pad
items=(SKILL.md assets scripts examples vendor README.md PROVENANCE.md)

[[ -f $src/SKILL.md && ! -L $src/SKILL.md ]] || die "SKILL.md がありません。akapen-pad フォルダ内の install.command を実行してください。"

if [[ -e $dest || -L $dest ]]; then
  print -- "既にインストールされています: $dest"
  print -- "上書きはしません。入れ替える場合は既存フォルダを自分で退避してから再実行してください。"
  exit 0
fi

copy=()
for i in "${items[@]}"; do
  p=$src/$i
  [[ -e $p || -L $p ]] || { print -- "注意: $i が無いためスキップします。"; continue; }
  [[ -z $(find "$p" ! -type f ! -type d -print -quit) ]] || die "$i に通常のファイル/フォルダ以外（シンボリックリンク等）が含まれるため中止します。"
  copy+=("$i")
done

print -- "インストール先: $dest"
print -- "コピーするもの: ${copy[*]}"
if ! read -q "?インストールしますか? [y/N] "; then
  print; print -- "中止しました。何も変更していません。"; exit 0
fi
print

stage=
cleanup() { [[ -z $stage ]] || rm -rf -- "$stage"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p -- "$skills"
stage=$(mktemp -d "$skills/.akapen-pad.XXXXXX")
chmod 755 "$stage"
for i in "${copy[@]}"; do
  cp -R -- "$src/$i" "$stage/"
done
[[ ! -e $dest && ! -L $dest ]] || die "インストール中に $dest が作成されたため中止します。"
mv -- "$stage" "$dest"
stage=

print -- "インストールしました: $dest"
print
print -- "使い方:"
print -- "  1. ターミナルで claude を起動します（起動中なら新しいセッションを開始）。"
print -- "  2. 「akapen-pad スキルを使って…」と頼むと SKILL.md の手順に沿って動きます。"
print -- "  3. サンプルは $dest/examples、詳細は SKILL.md / README.md を参照。"
print -- "  削除するときは $dest フォルダを削除するだけです。"
print

node_bin=$(command -v node 2>/dev/null || true)
for c in /opt/homebrew/bin/node /usr/local/bin/node; do
  if [[ -z $node_bin && -x $c ]]; then node_bin=$c; fi
done
if [[ -n $node_bin ]]; then
  print -- "Node.js: $node_bin ($("$node_bin" --version 2>/dev/null || print 不明))"
else
  print -- "Node.js が見つかりません。scripts を使うには Node.js が必要です。"
  print -- "  https://nodejs.org/ から LTS 版を入れるか、Homebrew があれば brew install node で導入してください（自動導入はしません）。"
fi
