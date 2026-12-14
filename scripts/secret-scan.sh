#!/bin/sh
# Secret scan for a PUBLIC repo (SPEC section 6).
#   sh scripts/secret-scan.sh --staged   what is about to be committed (pre-commit hook)
#   sh scripts/secret-scan.sh --all      every tracked file (CI)
# Fails on: private paths, key-shaped strings, and the literal values in the local .env.
set -u
mode="${1:---staged}"
fail=0

# Paths that must never be tracked. .env.example is the one allowed .env file.
PATH_RE='(^|/)\.env(\..+)?$|(^|/)PRIVATE\.md$|^(data|logs|builds)/|\.(ipa|mobileprovision|p12|cer|pem)$'
# Key shapes: Anthropic, GitHub, AWS, Tailscale, PEM private keys.
KEY_RE='sk-ant-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16}|tskey-[a-z]+-[A-Za-z0-9-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----'

if [ "$mode" = "--all" ]; then
  files=$(git ls-files)
else
  files=$(git diff --cached --name-only --diff-filter=ACMR)
fi

bad_paths=$(printf '%s\n' "$files" | grep -v -E '(^|/)\.env\.example$' | grep -E -e "$PATH_RE" || true)
if [ -n "$bad_paths" ]; then
  echo "secret-scan: these paths must not be committed:"
  printf '%s\n' "$bad_paths" | sed 's/^/  /'
  fail=1
fi

# Text to search: added lines only for --staged, whole tracked tree for --all.
search() { # $1 = grep flag (-E or -F), $2 = pattern; prints matching lines
  if [ "$mode" = "--all" ]; then
    git grep -n -I "$1" -e "$2" -- . || true
  else
    git diff --cached -U0 --diff-filter=ACMR | grep '^+' | grep -v '^+++' | grep "$1" -e "$2" || true
  fi
}

hits=$(search -E "$KEY_RE")
if [ -n "$hits" ]; then
  echo "secret-scan: key-shaped strings found:"
  # Show only the start of each line so the secret is not echoed in full.
  printf '%s\n' "$hits" | cut -c1-60 | sed 's/^/  /'
  fail=1
fi

# Local only: block the real values from .env, whatever they look like.
if [ -f .env ]; then
  for name in ANTHROPIC_API_KEY SIDEKICK_BEARER_TOKEN; do
    value=$(sed -n "s/^$name=//p" .env | head -n 1 | tr -d '\r')
    if [ "${#value}" -ge 16 ]; then
      if [ -n "$(search -F "$value")" ]; then
        echo "secret-scan: the value of $name from .env is in the commit."
        fail=1
      fi
    fi
  done
fi

if [ "$fail" -ne 0 ]; then
  echo "secret-scan: FAILED. Remove the items above; this repo is public."
  exit 1
fi
echo "secret-scan: clean ($mode)"
