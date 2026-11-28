#!/usr/bin/env sh
# Resolve the version string embedded into the binary at compile time.
#
# Reads version.txt (repo root). The build invokes this via a Crystal macro
# backtick in src/version.cr, so a non-zero exit here fails the compilation.
#
#   version.txt == "dev"      -> "dev.<commits-on-main>.<short-sha>"
#                                (or plain "dev" when there is no .git)
#   version.txt == "a.b.c" or "a.b.c-suffix" (suffix: a-z, 0-9)
#                             -> used verbatim (release tag)
#   anything else / missing   -> exit 1 (compile error)
set -eu

raw=$(cat version.txt 2>/dev/null) || { echo "version.txt missing" >&2; exit 1; }

if [ "$raw" = dev ]; then
  if git rev-parse >/dev/null 2>&1; then
    printf 'dev.%s.%s' "$(git rev-list --count HEAD)" "$(git rev-parse --short HEAD)"
  else
    printf 'dev'
  fi
elif printf '%s' "$raw" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9]+)?$'; then
  printf '%s' "$raw"
else
  echo "version.txt: '$raw' is not 'dev', a.b.c or a.b.c-suffix" >&2
  exit 1
fi
