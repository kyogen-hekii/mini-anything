#!/bin/zsh
# Offline unit tests. Stubs every Carbon registration; writes only to ./build.
set -eu
cd "${0:A:h}"
mkdir -p build
flags=(-fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4)
clang $flags -Os -c Link.m -o build/Link.o
clang $flags -g -fsanitize=address,undefined -fno-sanitize-recover=undefined Link.m ../Compose/Text.m test.m \
  -framework Cocoa -framework Carbon -o build/link-test
./build/link-test vectors.json
