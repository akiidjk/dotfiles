#!/usr/bin/env bash
# Coding agent hooks → Dynamic Island:  claude-island.sh <start|stop|notify> [claude|codex]
#   Claude Code (~/.claude/settings.json) and Codex (~/.codex/hooks.json) share the same hook protocol:
#   UserPromptSubmit   remembers when the turn started
#   Stop               a turn that ran CLAUDE_ISLAND_MIN seconds or more (default 20) reports back: "✓ Claude · project"
#   Notification / PermissionRequest   the agent is waiting for you
# Run from T3 Code (it drives Claude/Codex itself) the island shows T3 Code's logo instead.
# Falls back to notify-send when the island is off (MacShell's `island notify` does that itself).
ev=$1
agent=${2:-claude}
in=$(cat)
sid=$(jq -r '.session_id // "x"' <<<"$in")
dir="${XDG_RUNTIME_DIR:-/tmp}/claude-island"
icons=~/.config/hypr-macshell/icons
mkdir -p "$dir"

case $agent in codex) name=Codex ;; *) name=Claude ;; esac
logo=$icons/$agent.png
# ponytail: ancestor walk by process name, breaks if T3 Code renames its binary
p=$PPID
while (( p > 1 )); do
    [[ $(</proc/$p/comm) == t3code* ]] && { logo=$icons/t3code.png; name="T3 Code · $name"; break; }
    p=$(awk '{print $4}' /proc/$p/stat 2>/dev/null) || break
done

say() { qs -c MacShell ipc call island notify "$1" "$2" "$logo" >/dev/null 2>&1 || notify-send -a "$name" -i "$logo" "$1" "$2"; }

case $ev in
    start) date +%s > "$dir/$sid" ;;
    stop)
        [ -f "$dir/$sid" ] || exit 0
        t0=$(<"$dir/$sid")
        rm -f "$dir/$sid"
        d=$(( $(date +%s) - t0 ))
        (( d >= ${CLAUDE_ISLAND_MIN:-20} )) || exit 0
        say "✓ $name · $(basename "$(jq -r '.cwd // empty' <<<"$in")")" "$(( d / 60 ))m $(( d % 60 ))s"
        ;;
    notify) say "$name needs you" "$(jq -r '.message // (if .tool_name then "Approve " + .tool_name else empty end) // "Waiting for input"' <<<"$in")" ;;
esac
exit 0
