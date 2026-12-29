#!/usr/bin/env bash

SOURCE=""
EVENT=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --source)
      if [ "$#" -ge 2 ]; then
        SOURCE="$2"
        shift 2
      else
        shift
      fi
      ;;
    --source=*)
      SOURCE="${1#--source=}"
      shift
      ;;
    --event)
      if [ "$#" -ge 2 ]; then
        EVENT="$2"
        shift 2
      else
        shift
      fi
      ;;
    --event=*)
      EVENT="${1#--event=}"
      shift
      ;;
    *)
      shift
      ;;
  esac
done

# Fail-open stdout emitted immediately before any parsing or network I/O.
if [ "$SOURCE" = "antigravity" ]; then
  if [ "$EVENT" = "Stop" ]; then
    printf '{"decision":"allow_stop"}\n'
  else
    printf '{}\n'
  fi
fi

if [ -z "${BROWNIE_BRIDGE_URL:-}" ] || [ -z "${BROWNIE_BRIDGE_TOKEN:-}" ]; then
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
  exit 0
fi

payload="$(
  BROWNIE_HOOK_SOURCE="$SOURCE" BROWNIE_HOOK_EVENT="$EVENT" python3 -c '
import json
import os
import re
import sys

DEEP_LINK_KEYS = [
    "deep_link_url",
    "deepLinkUrl",
    "deepLinkURL",
    "conversation_url",
    "conversationUrl",
]

IGNORE_TAG_RE = re.compile(r"\[\s*brownie\s*:\s*ignore\s*\]", re.IGNORECASE)
USER_REQUEST_RE = re.compile(r"<USER_REQUEST>\s*([\s\S]*?)\s*</USER_REQUEST>")
BOOTSTRAP_TAG_NAMES = [
    "environment_context",
    "permissions instructions",
    "INSTRUCTIONS",
    "user_instructions",
    "codex reminder",
    "collaboration_mode",
    "turn_aborted",
]
BOOTSTRAP_TAG_RES = [
    re.compile(
        rf"<{re.escape(name)}(?:\s[^>]*)?>[\s\S]*?</{re.escape(name)}>",
        re.IGNORECASE,
    )
    for name in BOOTSTRAP_TAG_NAMES
]
MAX_TRANSCRIPT_SCAN_BYTES = 131_072

def non_empty(value):
    if not isinstance(value, str):
        return None
    stripped = value.strip()
    return stripped if stripped else None

def strip_bootstrap_noise(text):
    working = text
    match = USER_REQUEST_RE.search(working)
    if match:
        body = match.group(1).strip()
        if body:
            working = body
    for regex in BOOTSTRAP_TAG_RES:
        working = regex.sub(" ", working)
    trimmed = working.strip()
    if not trimmed or trimmed.startswith("# AGENTS.md"):
        return ""
    return trimmed

def contains_ignore_tag(text, strip_bootstrap=True):
    if not isinstance(text, str) or not text:
        return False
    candidate = strip_bootstrap_noise(text) if strip_bootstrap else text
    if not candidate or "brownie" not in candidate.lower():
        return False
    return IGNORE_TAG_RE.search(candidate) is not None

def read_prefix_and_tail_slices(path, max_bytes=MAX_TRANSCRIPT_SCAN_BYTES):
    slices = []
    try:
        file_size = os.path.getsize(path)
        with open(path, "rb") as f:
            prefix = f.read(max_bytes)
            if prefix:
                slices.append((prefix, False))
            if file_size > max_bytes:
                start = max(0, file_size - max_bytes)
                f.seek(start)
                tail = f.read(max_bytes)
                if tail:
                    slices.append((tail, start > 0))
    except Exception:
        return []
    return slices

def decode_slice_text(raw_bytes, starts_mid_line):
    if not raw_bytes:
        return ""
    if starts_mid_line:
        nl = raw_bytes.find(b"\n")
        if nl == -1:
            return ""
        raw_bytes = raw_bytes[nl + 1:]
    return raw_bytes.decode("utf-8", errors="ignore")

def codex_content_contains_ignore_tag(raw_content):
    if isinstance(raw_content, str):
        return contains_ignore_tag(raw_content, strip_bootstrap=True)
    if isinstance(raw_content, list):
        for part in raw_content:
            if not isinstance(part, dict):
                continue
            part_type = part.get("type")
            if isinstance(part_type, str):
                part_type = part_type.lower()
            if part_type is None or part_type in ("input_text", "text"):
                text = part.get("text")
                if isinstance(text, str) and contains_ignore_tag(text, strip_bootstrap=True):
                    return True
    return False

def codex_rollout_is_ignored(transcript_path):
    if not transcript_path:
        return False
    expanded = os.path.expanduser(transcript_path)
    if not os.path.isfile(expanded):
        return False
    for raw_bytes, starts_mid_line in read_prefix_and_tail_slices(expanded):
        text = decode_slice_text(raw_bytes, starts_mid_line)
        if not contains_ignore_tag(text, strip_bootstrap=False):
            continue
        for raw_line in text.splitlines():
            line = raw_line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if not isinstance(obj, dict):
                continue
            entry_type = obj.get("type")
            payload = obj.get("payload")
            if not isinstance(payload, dict):
                continue
            if entry_type == "session_meta":
                title = first_str(payload, ["thread_name", "title"])
                if contains_ignore_tag(title, strip_bootstrap=False):
                    return True
            elif entry_type == "event_msg" and payload.get("type") == "user_message":
                message = payload.get("message")
                if isinstance(message, str) and contains_ignore_tag(message, strip_bootstrap=True):
                    return True
            elif (
                entry_type == "response_item"
                and payload.get("type") == "message"
                and isinstance(payload.get("role"), str)
                and payload.get("role").lower() == "user"
            ):
                if codex_content_contains_ignore_tag(payload.get("content")):
                    return True
    return False

def antigravity_transcript_file_is_ignored(file_path):
    for raw_bytes, starts_mid_line in read_prefix_and_tail_slices(file_path):
        text = decode_slice_text(raw_bytes, starts_mid_line)
        if not contains_ignore_tag(text, strip_bootstrap=False):
            continue
        for raw_line in text.splitlines():
            line = raw_line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if not isinstance(obj, dict):
                continue
            entry_type = obj.get("type")
            entry_type_upper = entry_type.upper() if isinstance(entry_type, str) else ""
            src = obj.get("source")
            src_lower = src.lower() if isinstance(src, str) else ""
            if entry_type_upper != "USER_INPUT" and src_lower != "user":
                continue
            content = obj.get("content")
            if isinstance(content, str) and contains_ignore_tag(content, strip_bootstrap=True):
                return True
            fallback = first_str(obj, ["text", "message", "prompt"])
            if contains_ignore_tag(fallback, strip_bootstrap=True):
                return True
    return False

def antigravity_transcript_is_ignored(transcript_path):
    if not transcript_path:
        return False
    expanded = os.path.expanduser(transcript_path)
    candidates = []
    if expanded.lower().endswith(".jsonl"):
        candidates.append(os.path.join(os.path.dirname(expanded), "transcript_full.jsonl"))
        candidates.append(expanded)
    else:
        logs_dir = os.path.join(expanded, ".system_generated", "logs")
        candidates.append(os.path.join(logs_dir, "transcript_full.jsonl"))
        candidates.append(os.path.join(logs_dir, "transcript.jsonl"))
    seen = set()
    for path in candidates:
        real_path = os.path.realpath(path)
        if real_path in seen:
            continue
        seen.add(real_path)
        if os.path.isfile(path) and antigravity_transcript_file_is_ignored(path):
            return True
    return False

def first_str(obj, keys):
    if not isinstance(obj, dict):
        return None
    for key in keys:
        found = non_empty(obj.get(key))
        if found is not None:
            return found
    return None

def first_str_in_list(obj, key):
    if not isinstance(obj, dict):
        return None
    items = obj.get(key)
    if not isinstance(items, list):
        return None
    for item in items:
        found = non_empty(item)
        if found is not None:
            return found
    return None

def first_int(obj, keys):
    if not isinstance(obj, dict):
        return None
    for key in keys:
        raw = obj.get(key)
        if raw is None or isinstance(raw, bool):
            continue
        if isinstance(raw, int):
            return raw
        if isinstance(raw, float) and raw.is_integer():
            return int(raw)
        if isinstance(raw, str):
            text = raw.strip()
            if text:
                try:
                    return int(text)
                except ValueError:
                    pass
    return None

def extract_prompt(obj, keys):
    if not isinstance(obj, dict):
        return None
    for key in keys:
        val = obj.get(key)
        direct = non_empty(val)
        if direct is not None:
            return direct
        if isinstance(val, list):
            for item in reversed(val):
                item_str = non_empty(item)
                if item_str is not None:
                    return item_str
                if isinstance(item, dict):
                    nested = first_str(item, ["text", "content", "prompt"])
                    if nested is not None:
                        return nested
    return None

def extract_codex_command(data):
    direct = first_str(data, ["command"])
    if direct is not None:
        return direct
    tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else data.get("toolInput")
    if isinstance(tool_input, dict):
        cmd = first_str(tool_input, ["command", "cmd", "script", "path", "file_path", "filePath", "query"])
        if cmd is not None:
            return cmd
    tool_call = data.get("tool_call") if isinstance(data.get("tool_call"), dict) else data.get("toolCall")
    if isinstance(tool_call, dict) and isinstance(tool_call.get("args"), dict):
        cmd = first_str(tool_call["args"], ["command", "cmd", "script"])
        if cmd is not None:
            return cmd
    return first_str(data, ["tool_name", "toolName", "tool"])

def extract_question(raw_args):
    args = None
    if isinstance(raw_args, dict):
        args = raw_args
    elif isinstance(raw_args, str):
        try:
            parsed = json.loads(raw_args)
            if isinstance(parsed, dict):
                args = parsed
        except Exception:
            return None
    if not isinstance(args, dict):
        return None
    direct = first_str(args, ["question", "prompt", "message", "title", "text"])
    if direct is not None:
        return direct
    questions = args.get("questions")
    if isinstance(questions, list):
        for item in questions:
            if isinstance(item, dict):
                text = first_str(item, ["question", "prompt", "text", "title"])
                if text is not None:
                    return text
            else:
                text = non_empty(item)
                if text is not None:
                    return text
    return None

def resolve_session_id(explicit, source, cwd, has_content):
    if explicit is not None:
        return explicit
    if not has_content:
        return None
    if cwd is not None:
        return f"{source}:{cwd}"
    return f"{source}-unknown"

def main():
    source = (os.environ.get("BROWNIE_HOOK_SOURCE") or "").strip().lower()
    event = (os.environ.get("BROWNIE_HOOK_EVENT") or "").strip()
    if source not in ("antigravity", "codex"):
        return

    raw = sys.stdin.read()
    if not raw or not raw.strip():
        return
    try:
        data = json.loads(raw)
    except Exception:
        return
    if not isinstance(data, dict):
        return

    deep_link_url = first_str(data, DEEP_LINK_KEYS)
    title = None
    pending_command = None
    summary = None
    cwd = None
    status = None
    session_id = None

    if source == "antigravity":
        effective_event = event or first_str(data, ["hookEventName"])
        if not effective_event:
            return
        explicit_id = first_str(data, ["conversationId", "sessionId", "session_id"])
        cwd = first_str(data, ["cwd"]) or first_str_in_list(data, "workspacePaths")
        prompt_text = first_str(data, ["lastUserInput", "prompt"])
        conversation_title = first_str(data, ["conversationTitle", "conversation_title", "sessionTitle", "session_title", "title"])
        transcript_path = first_str(data, ["transcriptPath", "transcript_path", "artifactDirectoryPath", "artifact_directory_path"])
        if (
            contains_ignore_tag(prompt_text, strip_bootstrap=True)
            or contains_ignore_tag(conversation_title, strip_bootstrap=False)
            or antigravity_transcript_is_ignored(transcript_path)
        ):
            return

        if effective_event == "PreInvocation":
            invocation_num = first_int(data, ["invocationNum"])
            if invocation_num is None:
                invocation_num = 0
            status = "running"
            if invocation_num == 0:
                title = prompt_text
        elif effective_event == "PreToolUse":
            tool_call = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else None
            tool_name = (first_str(tool_call, ["name"]) if tool_call else None) or first_str(data, ["toolName", "tool_name"])
            if tool_name != "ask_question":
                return
            status = "waiting"
            question = extract_question(tool_call.get("args") if tool_call else None)
            pending_command = question or "ask_question"
            summary = question
        elif effective_event == "PostToolUse":
            tool_call = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else None
            tool_name = (first_str(tool_call, ["name"]) if tool_call else None) or first_str(data, ["toolName", "tool_name"])
            if tool_name != "ask_question":
                return
            status = "running"
        elif effective_event == "Stop":
            termination_reason = first_str(data, ["terminationReason"])
            error_text = first_str(data, ["error"])
            if termination_reason and termination_reason.upper() == "ERROR":
                status = "error"
                summary = error_text or termination_reason
            else:
                status = "done"
                summary = error_text
        else:
            return

        has_content = (
            prompt_text is not None
            or pending_command is not None
            or summary is not None
            or (effective_event == "Stop" and data.get("terminationReason") is not None)
        )
        session_id = resolve_session_id(explicit_id, source, cwd, has_content)
    else:
        effective_event = event or first_str(data, ["hook_event_name", "hookEventName", "event"])
        if not effective_event:
            return
        explicit_id = first_str(data, ["session_id", "sessionId", "thread-id", "thread_id", "threadId"])
        cwd = first_str(data, ["cwd", "working_directory", "workingDirectory"])
        prompt_text = extract_prompt(data, ["prompt", "last_user_prompt", "lastUserPrompt", "input-messages", "input_messages", "inputMessages"])
        conversation_title = first_str(data, ["thread_name", "threadName", "conversation_title", "conversationTitle", "session_title", "sessionTitle", "title"])
        transcript_path = first_str(data, ["transcript_path", "transcriptPath", "rollout_path", "rolloutPath"])
        if (
            contains_ignore_tag(prompt_text, strip_bootstrap=True)
            or contains_ignore_tag(conversation_title, strip_bootstrap=False)
            or codex_rollout_is_ignored(transcript_path)
        ):
            return
        assistant_summary = first_str(data, ["last_assistant_message", "last-assistant-message", "lastAssistantMessage", "summary", "message"])

        if effective_event == "UserPromptSubmit":
            status = "running"
            title = prompt_text
        elif effective_event == "PermissionRequest":
            status = "waiting"
            pending_command = extract_codex_command(data)
            summary = first_str(data, ["reason", "message"])
        elif effective_event == "PostToolUse":
            status = "running"
        elif effective_event == "Stop":
            status = "done"
            summary = assistant_summary
        elif effective_event == "SessionEnd":
            status = "ended"
            summary = assistant_summary
        else:
            return

        has_content = prompt_text is not None or pending_command is not None or summary is not None
        session_id = resolve_session_id(explicit_id, source, cwd, has_content)

    if not session_id or not status:
        return

    payload = {
        "source": source,
        "isRemote": True,
        "sessionId": session_id,
        "title": title,
        "status": status,
        "pendingCommand": pending_command,
        "summary": summary,
        "cwd": cwd,
        "deepLinkURL": deep_link_url,
    }
    sys.stdout.write(json.dumps(payload, ensure_ascii=False))

try:
    main()
except Exception:
    pass
' 2>/dev/null
)" || true

if [ -n "$payload" ]; then
  printf '%s' "$payload" | curl -sS --max-time 1 -X POST "${BROWNIE_BRIDGE_URL%/}/v1/event" \
    -H "Content-Type: application/json" \
    -H "X-Brownie-Token: $BROWNIE_BRIDGE_TOKEN" \
    --data-binary @- >/dev/null 2>&1 || true
fi

exit 0
