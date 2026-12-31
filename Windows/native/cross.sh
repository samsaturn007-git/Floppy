#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
prefix="${LLVM_MINGW:-$PWD/build/cross}/bin/x86_64-w64-mingw32"
if [[ ! -x "$prefix-clang++" ]]; then
  mkdir -p build/cross
  curl -fLsS --retry 3 https://github.com/mstorsjo/llvm-mingw/releases/download/20261215/llvm-mingw-20261215-ucrt-macos-universal.tar.xz -o build/cross.tar.xz
  echo 'b4351e7d29b9b0a706802a29e9006b0c617e06608d8d781d521d463c783bf46c  build/cross.tar.xz' | shasum -a 256 -c -
  tar xf build/cross.tar.xz -C build/cross --strip-components=1
fi
mkdir -p build/sdk
if [[ ! -f build/sdk/cfapi.h ]]; then
 curl -fLsS --retry 3 https://raw.githubusercontent.com/microsoft/win32metadata/28f487f630b0b9233bb2aad4fd29f5a94c3cc41d/generation/WinSDK/RecompiledIdlHeaders/um/cfapi.h -o build/sdk/cfapi.h
fi
echo '9926ab4f658d2e84f10c82bb90ef8026fcfc79f16e06cbc4340106cbabae3e89  build/sdk/cfapi.h' | shasum -a 256 -c -
{ echo "LIBRARY cldapi.dll"; echo EXPORTS; grep -hoE 'Cf[A-Z][A-Za-z]+\(' native/Cloud*.cpp | tr -d '(' | sort -u; } >build/sdk/cldapi.def
"$prefix-dlltool" -d build/sdk/cldapi.def -l build/sdk/libcldapi.a
"$prefix-clang++" -std=c++17 -O2 -static -s -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNTDDI_VERSION=0x0A00000C -Ibuild/sdk native/CloudRoot.cpp -Lbuild/sdk -lcldapi -lshell32 -lole32 -luuid -lbcrypt -o build/floppy-cloud.exe
# Check both field targets here too. Only the broker ships in the portable app.
"$prefix-clang++" -std=c++17 -O2 -static -s -municode -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DNTDDI_VERSION=0x0A00000C -Ibuild/sdk native/CloudProbe.cpp -Lbuild/sdk -lcldapi -lshell32 -lole32 -luuid -o build/Floppy-Cloud-Probe.exe
"$prefix-clang++" -std=c++17 -shared -O2 -static -s -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 native/ExplorerCommand.cpp native/ExplorerCommand.def -lshell32 -lole32 -luuid -lshlwapi -o build/FloppyCommand.dll
