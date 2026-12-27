#!/usr/bin/env bash
# What the reporter does with a hook payload: the parts that decide what a slot is called.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0; fail=0
check() { if [[ $2 == "$3" ]]; then echo "  ok   $1"; ((pass++)); else echo "  FAIL $1"; echo "       want: $3"; echo "       got:  $2"; ((fail++)); fi; }
unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME
S="$(mktemp -d)"
rc=0
fire() {  # fire <event> <agent> <payload>; keeps the exit code, because a hook that dies
          # takes the state write with it
  printf '%s' "$3" | HOME="$S" XDG_DATA_HOME="$S/share" AGENT_WS_NO_AI=1 AGENT_WS_AGENT_AS_TOLD=1 \
    python3 "$HERE/bin/agent-ws" hook "$1" --agent "$2" --state "$S/state" >"$S/err.txt" 2>&1
  rc=$?
}
field() { python3 -c "import json,sys;print((json.load(open(sys.argv[1])).get(sys.argv[2]) or {}).get(sys.argv[3],''))" "$S/state/sessions.json" "$1" "$2" 2>/dev/null; }
seed() { mkdir -p "$S/state"; python3 -c "
import json,sys,time
json.dump({sys.argv[1]: {'agent': sys.argv[2], 'open': True, 'workspace': 5, 'address': '0xaa',
                         'state': 'idle', 'state_at': 1.0, 'transcript': sys.argv[3]}},
          open(sys.argv[4], 'w'))" "$1" "$2" "${3:-}" "$S/state/sessions.json"; }

echo "an agent whose window title says only which folder it is in"
# A Codex transcript: the harness speaks first, then the user. Only the user names the work.
cat > "$S/rollout.jsonl" <<'JSON'
{"type":"session_meta","payload":{"session_id":"sid-codex","cwd":"/home/yotam"}}
{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>\n  <cwd>/home/yotam</cwd>\n</environment_context>"}]}}
{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"take a look at the boxes project and see if we can get better results there"}]}}
JSON
seed sid-codex codex "$S/rollout.jsonl"
fire UserPromptSubmit codex '{"session_id":"sid-codex","turn_id":"t1","cwd":"/home/yotam"}'
check "is named from the first thing it was asked, read out of its own transcript" \
  "$(field sid-codex about)" "take a look at the boxes project and see if we can get better results there"
check "and is marked as working by the same event" "$(field sid-codex state)" "working"

echo "the same agent, on a later prompt"
fire UserPromptSubmit codex '{"session_id":"sid-codex","turn_id":"t2","cwd":"/home/yotam","prompt":"now do something else entirely"}'
check "keeps the name it already has, so the slot does not rename itself all evening" \
  "$(field sid-codex about)" "take a look at the boxes project and see if we can get better results there"

echo "a payload that carries the prompt outright, on a session already under way"
seed sid-codex2 codex "$S/rollout.jsonl"
fire UserPromptSubmit codex '{"session_id":"sid-codex2","turn_id":"t1","prompt":"rename the odds column"}'
check "loses to the request the session opened with, which is what the workspace is for" \
  "$(field sid-codex2 about)" "take a look at the boxes project and see if we can get better results there"

echo "the first prompt of a brand-new session, which the hook sees before the transcript does"
seed sid-codex4 codex "$S/notyet.jsonl"
fire UserPromptSubmit codex '{"session_id":"sid-codex4","turn_id":"t1","prompt":"rename the odds column"}'
check "is taken from the payload instead" "$(field sid-codex4 about)" "rename the odds column"

echo "an agent that writes the work into its own window title"
seed sid-claude claude "$S/rollout.jsonl"
fire UserPromptSubmit claude '{"session_id":"sid-claude","turn_id":"t1","prompt":"rename the odds column"}'
check "keeps nothing: the bar reads its title for free" "$(field sid-claude about)" ""

echo "Grok, whose title changes as it works"
seed sid-grok grok ""
fire UserPromptSubmit grok '{"session_id":"sid-grok","turn_id":"t1","prompt":"please make a custom omarchy theme"}'
check "is named from the first thing it was asked" \
  "$(field sid-grok about)" "please make a custom omarchy theme"
fire UserPromptSubmit grok '{"session_id":"sid-grok","turn_id":"t2","prompt":"switch the letter above the number to g"}'
check "keeps that name when the next prompt arrives, so the slot does not rename itself all evening" \
  "$(field sid-grok about)" "please make a custom omarchy theme"
fire PreToolUse grok '{"session_id":"sid-grok","turn_id":"t2"}'
check "and a tool call does not overwrite it either" \
  "$(field sid-grok about)" "please make a custom omarchy theme"

echo "a Grok session that Claude's hook line had already filed as Claude"
seed sid-grok-as-claude claude ""
fire PreToolUse grok '{"session_id":"sid-grok-as-claude","turn_id":"t1","prompt":"please make a custom omarchy theme"}'
check "is corrected to grok on the next event, so the letter becomes G" \
  "$(field sid-grok-as-claude agent)" "grok"
check "and is named from that prompt, now that it is an agent whose title cannot be trusted" \
  "$(field sid-grok-as-claude about)" "please make a custom omarchy theme"

echo "a transcript that says nothing usable"
: > "$S/empty.jsonl"
seed sid-codex3 codex "$S/empty.jsonl"
fire UserPromptSubmit codex '{"session_id":"sid-codex3","turn_id":"t1"}'
check "leaves the slot unnamed rather than inventing one" "$(field sid-codex3 about)" ""
check "and still marks it working" "$(field sid-codex3 state)" "working"

echo "a transcript record that is not shaped the way any agent writes one"
cat > "$S/odd.jsonl" <<'JSON'
{"payload":{"role":"user","content":[{"type":"input_text","text":null}]}}
{"payload":{"role":"user","content":[{"type":"input_text","text":"rename the odds column"}]}}
JSON
seed sid-odd codex "$S/odd.jsonl"
fire UserPromptSubmit codex '{"session_id":"sid-odd","turn_id":"t1"}'
check "does not take the state write down with it" "$rc" "0"
check "and the session is still marked working" "$(field sid-odd state)" "working"
check "and the next record that does read as a request is the one used" \
  "$(field sid-odd about)" "rename the odds column"

echo "a payload whose prompt key holds an object rather than a line of text"
seed sid-obj codex "$S/rollout.jsonl"
fire UserPromptSubmit codex '{"session_id":"sid-obj","turn_id":"t1","message":{"role":"user","content":[{"text":"hi"}]}}'
check "is ignored, so no slot is named after a dump of a data structure" \
  "$(field sid-obj about)" "take a look at the boxes project and see if we can get better results there"

echo "a multi-line prompt"
seed sid-multi codex ""
fire UserPromptSubmit codex '{"session_id":"sid-multi","turn_id":"t1","prompt":"first line\n\nsecond line"}'
check "is kept as one line" "$(field sid-multi about)" "first line second line"

echo "a prompt from a session nothing has ever recorded"
python3 -c "import json;json.dump({}, open('$S/state/sessions.json','w'))"
fire UserPromptSubmit codex '{"session_id":"ghost-1","turn_id":"t1","prompt":"fix the odds table"}'
check "creates no record, because an id we have never seen owns no window" \
  "$(python3 -c "import json;print(len(json.load(open('$S/state/sessions.json'))))")" "0"

echo "an agent that hands its hook no transcript at all"
# Muse says its transcript is nothing on every event, but keeps a log of its own, in a tree
# by date, in a directory named for the session.
M="$S/share/muse/sessions/2026/09/07/sid-muse"; mkdir -p "$M"
cat > "$M/session.jsonl" <<'JSON'
{"payload_type":"session.name.changed","payload":{"new_name":"pine-antares"}}
{"payload_type":"runtime.user_intent.accepted","payload":{"refill_blocks":[{"kind":"text","text":"give me a million dollar startup idea"}]}}
JSON
seed sid-muse muse ""
fire UserPromptSubmit muse '{"session_id":"sid-muse","turn_id":"t1","transcript_path":null,"cwd":"/home/yotam"}'
check "is named from the log it keeps for itself, found by session id" \
  "$(field sid-muse about)" "give me a million dollar startup idea"
check "and not from the codename it gives itself, which says nothing about the work" \
  "$(test "$(field sid-muse about)" = "pine-antares" && echo codename || echo request)" "request"

echo "the same agent, before it has written anything down"
seed sid-muse2 muse ""
fire UserPromptSubmit muse '{"session_id":"sid-muse2","turn_id":"t1","transcript_path":null}'
check "leaves the slot unnamed" "$(field sid-muse2 about)" ""
check "and still marks it working" "$(field sid-muse2 state)" "working"

echo "Grok firing Claude's hook line"
# Grok loads ~/.claude/settings.json, so the line says --agent claude. The process is grok.
who() {
  AWS="$HERE/bin/agent-ws" NEAR="$1" NAMED="$2" python3 -c '
from importlib.machinery import SourceFileLoader
import os
m = SourceFileLoader("aws", os.environ["AWS"]).load_module()
near, named = os.environ["NEAR"], os.environ["NAMED"]
os.environ.pop("AGENT_WS_AGENT_AS_TOLD", None)
m.nearest_agent = (lambda n=near: (m.AGENT_ROWS[n], [n], 0)) if near != "none" else (lambda: (None, [], -1))
row, _, _ = m.settle_who_fired(m.AGENT_ROWS[named], [], -1)
print(row["name"])
'
}
check "a grok process on Claude's hook line is still grok" "$(who grok claude)" "grok"
check "a grok process on Grok's own hook line stays grok" "$(who grok grok)" "grok"
check "a claude process on Claude's hook line stays claude" "$(who claude claude)" "claude"
check "and with no process at all, the hook line is believed, so tests still work" "$(who none claude)" "claude"

echo "Gemini, whose payloads are camelCase and carry the latest request on every event"
cat > "$S/agy.jsonl" <<'JSON'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","content":"<USER_REQUEST>\nport the odds table\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: x\n</ADDITIONAL_METADATA>"}
JSON
g() { printf '{"conversationId":"%s","rootConversationId":"%s","cwd":"/home/yotam","lastUserInput":"and now the footer","transcriptPath":"%s/agy.jsonl"%s}' "$1" "$2" "$S" "${3:-}"; }
seed sid-agy gemini "$S/agy.jsonl"
fire PreInvocation gemini "$(g sid-agy sid-agy ',"invocationNum":1')"
check "is working before each model call" "$(field sid-agy state)" "working"
check "and is named from the request it opened with, without the notes around it" "$(field sid-agy about)" "port the odds table"
fire Stop gemini "$(g sid-agy sid-agy ',"fullyIdle":false')"
check "is still working when it stops only to wait for a helper" "$(field sid-agy state)" "working"
fire Stop gemini "$(g helper-1 sid-agy ',"fullyIdle":true')"
check "a helper stopping changes nothing" "$(field sid-agy state)" "working"
fire PreInvocation gemini "$(g helper-1 sid-agy ',"invocationNum":0')"
check "and a helper gets no record" "$(field helper-1 agent)" ""
fire Stop gemini "$(g sid-agy sid-agy ',"fullyIdle":true')"
check "is idle when the work is over" "$(field sid-agy state)" "idle"

echo "a Gemini conversation that is reopened, which fires no session start"
mkdir -p "$S/hypr"
cat > "$S/hypr/hyprctl" <<STUB
#!/bin/sh
echo '[{"address":"0xbb","pid":$$,"title":"","workspace":{"id":7,"name":"7"}}]'
STUB
chmod +x "$S/hypr/hyprctl"
echo '{}' > "$S/state/sessions.json"
PATH="$S/hypr:$PATH" fire PreInvocation gemini "$(g sid-back sid-back ',"invocationNum":0')"
check "is recorded on its first turn, in the window it is in now" \
  "$(field sid-back workspace) $(field sid-back address) $(field sid-back state)" "7 bb working"
check "and named from its first request, not the latest" "$(field sid-back about)" "port the odds table"

echo "a background Gemini run"
hl() { AWS="$HERE/bin/agent-ws" python3 -c '
from importlib.machinery import SourceFileLoader
import os, sys
m = SourceFileLoader("aws", os.environ["AWS"]).load_module()
print(m.headless(m.AGENT_ROWS["gemini"], sys.argv[1:], 0))' "$@"; }
check "agy -p is one" "$(hl agy -p hello --model x)" "True"
check "agy --print=hello is one" "$(hl agy --print=hello)" "True"
check "agy server is one" "$(hl agy server run)" "True"
check "agy --resume is not" "$(hl agy --dangerously-skip-permissions --resume abc)" "False"
check "agy -i with a first prompt is not, even when the prompt is a subcommand's name" "$(hl agy -i server)" "False"

rm -rf "$S"
echo
if ((fail)); then echo "$fail of $((pass+fail)) checks failed"; exit 1; fi
echo "all $pass checks passed"
