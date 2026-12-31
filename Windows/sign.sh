#!/bin/bash
# Set both paths only in the private release environment. No passwords in argv.
set -euo pipefail
if [[ -z ${FLOPPY_SIGN_PFX:-} && -z ${FLOPPY_SIGN_PASSWORD_FILE:-} ]]; then
  if [[ ${FLOPPY_REQUIRE_SIGNATURE:-0} == 1 ]]; then echo "Missing Windows signing identity." >&2; exit 1; fi
  echo "Unsigned development build"
  exit 0
fi
: "${FLOPPY_SIGN_PFX:?Missing signing identity}" "${FLOPPY_SIGN_PASSWORD_FILE:?Missing private password file}"
for file in "$@"; do
  osslsigncode sign -pkcs12 "$FLOPPY_SIGN_PFX" -readpass "$FLOPPY_SIGN_PASSWORD_FILE" -h sha256 \
    -ts "${FLOPPY_TIMESTAMP_URL:?Set the approved RFC 3161 timestamp service}" -in "$file" -out "$file.signed"
  osslsigncode verify -in "$file.signed"
  mv "$file.signed" "$file"
done
