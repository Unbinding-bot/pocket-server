#!/usr/bin/env bash
# Structural checks from ADR-0009 (Tier 1). Run from the repo root:
#   bash scripts/check-structure.sh
# Exits non-zero on any failure. CI and later tickets reuse this script.
set -u

# Fail closed: a missing rg would make every `! rg` predicate report success.
command -v rg >/dev/null 2>&1 || { echo "FAIL rg (ripgrep) is required"; exit 2; }
command -v grep >/dev/null 2>&1 || { echo "FAIL grep is required"; exit 2; }
[ -r pubspec.yaml ] || { echo "FAIL pubspec.yaml is not readable"; exit 2; }

fail=0

check() {
    local name="$1"; shift
    if "$@"; then
        echo "OK   $name"
    else
        echo "FAIL $name"
        fail=1
    fi
}

# grep-based predicate: fails (1) when a pattern IS found, succeeds (0) when absent.
absent_in() {
    # $1 = pattern (extended regex), $2 = path to search
    ! rg -i --no-messages -e "$1" "$2" >/dev/null
}

# 1. The JNI launcher ADR-0002 retired must stay gone (no dlopen-of-libjli path).
check_no_jni_launcher() {
    absent_in 'native_launcher|libjli|System\.loadLibrary' android/
}

# 2. No full-archive in-memory decoding (ADR-0005: streamed extraction only).
check_no_full_decode() {
    absent_in 'decodeBytes|GZipDecoder\(\)\.decode\(|readAsBytesSync' lib/
}

# 3. No dead upstream URLs — assets come from the project mirror (ADR-0002/0006).
check_no_dead_urls() {
    absent_in 'adoptium/temurin|playit-agent/releases/latest' lib/
}

# 4. The packages ADR-0008 cut must stay out of pubspec.yaml.
# Pattern is anchored to the dependency key (start of line, two-space indent)
# so `path_provider:` doesn't false-positive on `provider`.
check_no_cut_packages() {
    local pats='^  (process_run|wakelock_plus|flutter_background_service|google_sign_in|googleapis|googleapis_auth|provider):'
    ! grep -Eq "$pats" pubspec.yaml
}

check "no-jni-launcher"  check_no_jni_launcher
check "no-full-decode"   check_no_full_decode
check "no-dead-urls"     check_no_dead_urls
check "no-cut-packages"  check_no_cut_packages

exit "$fail"
