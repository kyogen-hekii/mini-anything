#!/bin/zsh
# 実機・画面・ネットワークを使わない試験。結果はresults.logに残す。
# 実行ファイルを作らず、ソースをまとめてswiftインタープリタで実行する。
set -eu
set -o pipefail
cd "${0:A:h}/.."
cat Mac/{Core,Control,PadLayout,PadKeys,WorkspaceCore,Workspace,WebScrollCore,WebScroll}.swift Tests/{WorkspaceTests,WebScrollTests,main}.swift \
 | swift -suppress-warnings -swift-version 5 - Mac/rex-init-example.lua 2>&1 | tee Tests/results.log
