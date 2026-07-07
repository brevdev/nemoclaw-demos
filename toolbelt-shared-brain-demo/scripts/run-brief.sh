#!/usr/bin/env bash
# run-brief.sh — drive the toolbelt-shared-brain demo as sequential host turns (headless / cron path).
#
# The interactive demo uses `main` + `sessions_spawn` in the TUI (see the guide). This script is the
# HEADLESS path: a one-shot `nemoclaw <sb> agent --agent main` returns as soon as main yields to its
# spawned children, before main resumes to emit the synthesized brief — so a scripted one-shot never
# captures the brief text. To get a deterministic artifact for cron/CI, this driver invokes each agent
# as its own host turn, in sequence. `nemoclaw <sb> agent --agent <id>` runs EMBEDDED in the gateway,
# so the brief text is captured directly. The agents still never talk to each other; they coordinate
# only through the shared Toolbelt timeline (the demo's thesis: one shared brain, no agent-to-agent
# wiring). comms produces the final brief.
#
# Usage: ./scripts/run-brief.sh
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -f "$REPO/.env" ] && { set -a; . "$REPO/.env"; set +a; }
SB="${NEMOCLAW_SANDBOX_NAME:-toolbelt-shared-brain}"
# Run timestamp — used to title this tick's saved brief artifact (cron passes its own).
RUN_TS="${RUN_TS:-$(date -u +%Y-%m-%dT%H:%MZ)}"

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# Run one agent turn as a sibling and print its tool activity + visible output.
run_agent() {
  local id="$1" msg="$2"
  log "$id"
  # --thinking off: if the configured model has a reasoning mode, thinking ON tends to leak
  # chain-of-thought as the visible answer and suppress the tool calls (exposure/comms stall). The
  # OpenClaw --thinking off flag forces it off at inference time, which keeps the terse tool-calling
  # turns reliable. Harmless for models with no reasoning mode.
  nemoclaw "$SB" agent --agent "$id" --json --thinking off --session-id "${id}-brief" -m "$msg" 2>&1 \
    | grep -vaE "UNDICI|trace-warnings" \
    | python3 -c '
import sys,json
raw=sys.stdin.read().strip()
try:
    d=json.loads(raw); m=d["result"]["meta"]
except Exception:
    print("  (could not parse turn output)"); print("  "+raw[:300]); sys.exit(0)
ts=m.get("toolSummary") or {}
print("  tools: %s | calls=%s failures=%s" % (",".join(ts.get("tools") or []), ts.get("calls"), ts.get("failures")))
print("  ---")
txt=(m.get("finalAssistantVisibleText") or m.get("finalAssistantRawText") or "").strip()
for line in (txt or "(no visible text)").splitlines():
    print("  "+line)
'
}

run_agent watch    "Record the active severe warnings that have a mapped area to the shared timeline now, following your instructions exactly. Be terse, no narration."
run_agent exposure "Compute and record the geographic exposure for the active severe warnings now — population, buildings, policyholders, and insured value inside each warning area — following your instructions exactly. Be terse, no narration."
run_agent comms    "Write the severe-weather situation brief now: read the timeline, save it with the EXACT title 'Severe-Weather Brief $RUN_TS', then output it as your reply, following your instructions exactly. Be terse, no narration; the brief itself is your reply."

log "Done. Brief saved as 'Severe-Weather Brief $RUN_TS' in the namespace (and shown above)."
