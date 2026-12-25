#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

HOOK_BIN=""
if [[ $# -ge 1 && -n "${1}" ]]; then
    if [[ -x "$1" ]]; then
        HOOK_BIN="$1"
    else
        echo "Error: specified brownie-hook path is missing or not executable: $1" >&2
        exit 1
    fi
else
    for candidate in \
        "$ROOT_DIR/build/Brownie.app/Contents/Helpers/brownie-hook" \
        "$ROOT_DIR/.build/debug/brownie-hook" \
        "$ROOT_DIR/.build/release/brownie-hook" \
        "$ROOT_DIR/.build/out/Products/Debug/brownie-hook" \
        "$ROOT_DIR/.build/out/Products/Release/brownie-hook"; do
        if [[ -x "$candidate" ]]; then
            HOOK_BIN="$candidate"
            break
        fi
    done
fi

if [[ -z "$HOOK_BIN" ]]; then
    echo "Error: could not find an executable brownie-hook binary." >&2
    echo "Checked:" >&2
    echo "  $ROOT_DIR/build/Brownie.app/Contents/Helpers/brownie-hook" >&2
    echo "  $ROOT_DIR/.build/debug/brownie-hook" >&2
    echo "  $ROOT_DIR/.build/release/brownie-hook" >&2
    echo "Build first with 'swift build' or './Scripts/bundle_app.sh', or pass a path as \$1." >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

ESCAPED_CWD="$(json_escape "$PWD")"
PASS_COUNT=0
FAIL_COUNT=0

run_check() {
    local label="$1"
    local source="$2"
    local event="$3"
    local payload="$4"
    local expected_mode="$5" # "empty" | "exact_line"
    local expected_line="${6:-}"

    local stdin_file="$TMP_DIR/stdin.json"
    local stdout_file="$TMP_DIR/stdout.bin"
    local stderr_file="$TMP_DIR/stderr.txt"
    local expected_file="$TMP_DIR/expected.bin"

    printf '%s' "$payload" > "$stdin_file"
    if [[ "$expected_mode" == "empty" ]]; then
        : > "$expected_file"
    else
        printf '%s\n' "$expected_line" > "$expected_file"
    fi

    local exit_code=0
    set +e
    "$HOOK_BIN" --source "$source" --event "$event" < "$stdin_file" > "$stdout_file" 2> "$stderr_file"
    exit_code=$?
    set -e

    local stdout_bytes
    stdout_bytes="$(wc -c < "$stdout_file" | tr -d '[:space:]')"

    local ok=1
    local reason=""

    if [[ "$exit_code" -ne 0 ]]; then
        ok=0
        reason="expected exit 0, got $exit_code"
    elif [[ "$expected_mode" == "empty" && "$stdout_bytes" -ne 0 ]]; then
        ok=0
        reason="expected 0 bytes stdout, got ${stdout_bytes} bytes: $(cat -v "$stdout_file")"
    elif [[ "$expected_mode" == "exact_line" ]] && ! cmp -s "$stdout_file" "$expected_file"; then
        ok=0
        reason="expected exact '$(cat -v "$expected_file")', got ${stdout_bytes} bytes: '$(cat -v "$stdout_file")'"
    fi

    if [[ "$ok" -eq 1 ]]; then
        PASS_COUNT=$((PASS_COUNT + 1))
        if [[ "$expected_mode" == "empty" ]]; then
            echo "PASS  $label (exit=0, stdout=0 bytes)"
        else
            echo "PASS  $label (exit=0, stdout=${expected_line})"
        fi
    else
        FAIL_COUNT=$((FAIL_COUNT + 1))
        echo "FAIL  $label ($reason)" >&2
        if [[ -s "$stderr_file" ]]; then
            echo "      stderr: $(cat "$stderr_file")" >&2
        fi
    fi
}

echo "Using hook binary: $HOOK_BIN"
echo ""

# 1. Codex PermissionRequest -> MUST emit 0 bytes and exit 0
CODEX_PERM_PAYLOAD="$(printf '{"session_id":"demo-codex-1","prompt":"跑支付集成测试","command":"pnpm test:integration","cwd":"%s"}' "$ESCAPED_CWD")"
run_check \
    "Codex PermissionRequest" \
    "codex" \
    "PermissionRequest" \
    "$CODEX_PERM_PAYLOAD" \
    "empty"

# 2. Antigravity PreInvocation -> MUST emit exact {}\n and exit 0
AG_PRE_1_PAYLOAD="$(printf '{"invocationNum":0,"conversationId":"demo-ag-1","lastUserInput":"实现 Unix Socket 监听","cwd":"%s"}' "$ESCAPED_CWD")"
run_check \
    "Antigravity PreInvocation (demo-ag-1)" \
    "antigravity" \
    "PreInvocation" \
    "$AG_PRE_1_PAYLOAD" \
    "exact_line" \
    "{}"

# 3. Antigravity PreInvocation -> Stop sequence -> MUST emit {}\n then {"decision":"allow_stop"}\n
AG_PRE_2_PAYLOAD="$(printf '{"invocationNum":0,"conversationId":"demo-ag-2","lastUserInput":"优化定价页响应式布局","cwd":"%s"}' "$ESCAPED_CWD")"
run_check \
    "Antigravity PreInvocation (demo-ag-2)" \
    "antigravity" \
    "PreInvocation" \
    "$AG_PRE_2_PAYLOAD" \
    "exact_line" \
    "{}"

sleep 0.15

AG_STOP_2_PAYLOAD="$(printf '{"conversationId":"demo-ag-2","terminationReason":"NO_TOOL_CALL","fullyIdle":true,"cwd":"%s"}' "$ESCAPED_CWD")"
run_check \
    "Antigravity Stop (demo-ag-2)" \
    "antigravity" \
    "Stop" \
    "$AG_STOP_2_PAYLOAD" \
    "exact_line" \
    '{"decision":"allow_stop"}'

# 4. Codex malformed JSON -> MUST fail-open with 0 bytes stdout and exit 0
run_check \
    "Codex malformed JSON (fail-open)" \
    "codex" \
    "PermissionRequest" \
    "{not-valid-json" \
    "empty"

echo ""
echo "Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed."

if [[ "$FAIL_COUNT" -ne 0 ]]; then
    exit 1
fi

echo "If Brownie.app is running, check the menu bar popover for the demo sessions."
