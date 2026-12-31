#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ ${FLOPPY_M9_LOW_PRIORITY:-} != 1 ]]; then
  export FLOPPY_M9_LOW_PRIORITY=1
  exec nice -n 19 /usr/sbin/taskpolicy -b -c utility /bin/bash "$PWD/Scripts/test-m9-rollback.sh"
fi
# Pinned pre-milestone sources. Never switch the working tree or replace a user profile.
commit=a6fd6bc112baa48a6a87d91c990d0f3a9267a190
work=$(mktemp -d)
profile=$(mktemp -d "$TMPDIR/M9-rollback.XXXXXXXX")
cleanup() {
  if [[ -e "$profile/Journal/history.sqlite" && -x "$work/old" ]]; then
    "$work/old" "$profile" cleanup || { echo "Check fixture at $profile" >&2; return 1; }
  fi
  rm -rf "$profile" "$work"
}
trap cleanup EXIT
git archive "$commit" Package.swift Sources Scripts/Info.plist | tar -xf - -C "$work"
[[ $(plutil -extract CFBundleVersion raw "$work/Scripts/Info.plist") == 35 ]]
swift build -j 2 --package-path "$work" --target Core
old=$(swift build --package-path "$work" --show-bin-path)
swift build -j 2 --target Core
new=$(swift build --show-bin-path)
xcrun swiftc -j 2 -swift-version 5 -parse-as-library -D PREVIOUS -I "$old" "$old/Core.o" Scripts/M9Rollback.swift -o "$work/old"
xcrun swiftc -j 2 -swift-version 5 -parse-as-library -I "$new" "$new/Core.o" Scripts/M9Rollback.swift -o "$work/new"
"$work/old" "$profile" seed
"$work/new" "$profile" upgrade
"$work/old" "$profile" rollback
"$work/new" "$profile" verify
