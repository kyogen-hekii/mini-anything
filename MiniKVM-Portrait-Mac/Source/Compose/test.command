#!/bin/zsh
# Offline unit tests on synthetic text. Touches nothing outside this folder.
set -eu
cd "${0:A:h}"
mkdir -p build
flags=(-fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4)
node test.js
clang $flags -Os -c Text.m -o build/Text.o
clang $flags -g -fsanitize=address,undefined -fno-sanitize-recover=undefined Text.m test.m \
  -framework Foundation -o build/text-test
./build/text-test build/vectors.json
