#!/bin/sh
# portfolio_presence.sh: every session in every repository of the portfolio is on the Manager's board and answers its mail.
# (MGR-FIX-SESSIONS-IN-EVERY-REPO-REGISTER-AND-MUST-ACK-THEIR-MESSAGES-20261218; owner 2026-12-17 23:30 CST: "Yet again why
# isn't it automatically Registering sessions and forcing them to fucking acknowledge messages".)
#
# Measured the same night: a Claude session working in the Shop Ops repository could not be reached at all. Only the
# ScarletManager repository's own hooks published a session on the board, so a session started anywhere else was never
# registered, and a message to it waited until it happened to run `coord-board inbox`.
#
# One script, two hook events, told apart by the hook input's "hook_event_name":
#   SessionStart  publishes the session (identity Claude-session-<first 8 of its session id>, scope <Repo>/) in the
#                 background and prints its unread messages, so the session starts on the board and sees its mail.
#   Stop          refuses to end the turn while the session has an unread direct message, or an urgent broadcast posted
#                 after it started that it has not acknowledged, naming each and the command that reads and acks it.
#                 The same set of messages is refused once: if the session ends the turn again with exactly that set
#                 unacknowledged (for example the board will not take its ack), the turn ends, so a session is never
#                 trapped.
# The Manager is found at $SCARLET_ROOT, else beside the repository (../ScarletManager, ../scarletmanager), else under
# $HOME. With no Manager the hook says so and stops nothing. SCARLET_PRESENCE_HOOK=0 turns the whole hook off (control).
[ "${SCARLET_PRESENCE_HOOK:-1}" = 0 ] && exit 0
input=$(cat 2>/dev/null)
field() { printf '%s' "$input" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1; }
event=$(field hook_event_name)
sid=$(field session_id)
[ -n "$sid" ] || sid="${CLAUDE_CODE_SESSION_ID:-}"
proj="${CLAUDE_PROJECT_DIR:-$(pwd)}"
root=""
for d in "${SCARLET_ROOT:-}" "$proj" "$proj/../ScarletManager" "$proj/../scarletmanager" "${HOME:-/root}/ScarletManager" "${HOME:-/root}/scarletmanager"; do
    [ -n "$d" ] && [ -x "$d/native_c_body/bin/scarlet_modular_manager" ] && { root=$(cd "$d" && pwd); break; }
done
if [ -z "$root" ]; then
    [ "$event" = SessionStart ] && printf 'ScarletManager is not beside this repository, so this session is not on the board and cannot receive messages: attach HereLiesRepo/ScarletManager to the session.\n'
    exit 0
fi
bin="$root/native_c_body/bin/scarlet_modular_manager"
clean=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9' | cut -c1-8)
[ ! -r "$(dirname -- "$0")/cloud_session.sh" ] || . "$(dirname -- "$0")/cloud_session.sh"   # the cloud session's id, also after a restart of the worker
# The declared name first, as the other hooks read it (owner_session_common.sh): the session's own file, the cloud session's, then the board's
# binding. Read from the environment alone, this hook told a named session on every start that it was Claude-session-<id>, counted that
# stranger's mail and, from another repository, published it on the board (measured 2026-12-25).   # PP:declared
ids="$root/state/session_identity"
name() { head -1 "$1" 2>/dev/null | tr -cd 'A-Za-z0-9._-'; }
full=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-')
ccr=$(printf '%s' "${CLAUDE_CODE_REMOTE_SESSION_ID:-}" | tr -cd 'A-Za-z0-9_-')
who=""
[ -z "$full" ] || who=$(name "$ids/$full")
[ -n "$who" ] || [ -z "$ccr" ] || who=$(name "$ids/ccr/$ccr")
if [ -z "$who" ] && [ -n "$ccr" ]; then
    who=$(cd "$root" && SCARLET_ROOT="$root" timeout 20 "$bin" manager-tools coord-board whois-ccr --ccr "$ccr" --plain --as "${SCARLET_CLAUDE_AGENT:-whois}" 2>/dev/null | head -1)
    case "$who" in *[!A-Za-z0-9._-]*|scheduler-*|Manager-dispatcher|*-auto-*) who="" ;; esac
fi
[ -n "$who" ] || who="${SCARLET_CLAUDE_AGENT:-}"
[ -n "$who" ] || { [ -n "$clean" ] && who="Claude-session-$clean"; }
[ -n "$who" ] || exit 0
repo=$(basename "$(git -C "$proj" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$proj")")
state="$root/state/portfolio_presence"
mkdir -p "$state" 2>/dev/null
case "$event" in
SessionStart)
    [ -f "$state/$who.start" ] || date +%s > "$state/$who.start" 2>/dev/null
    # the ScarletManager checkout's own SessionStart hook publishes its session; elsewhere this hook does
    [ "$(cd "$proj" 2>/dev/null && pwd)" = "$root" ] || ( cd "$root" && SCARLET_ROOT="$root" timeout 120 "$bin" manager-tools coord-board session --renew --as "$who" \
        --scope "$repo/" --note "portfolio presence ($repo)" --repo "$root" >> "$state/$who.log" 2>&1 ) >/dev/null 2>&1 &
    n=$(cd "$root" && SCARLET_ROOT="$root" timeout 8 "$bin" manager-tools coord-board inbox --unread-count --as "$who" --repo "$root" 2>/dev/null |
        sed -n 's/.*"unread":\(-\{0,1\}[0-9]*\).*/\1/p' | head -1)
    printf 'ScarletManager board: this session is %s (working in %s). Unread messages: %s. Read them with %s manager-tools coord-board inbox --pending --as %s --repo %s and acknowledge each with coord-board ack <id> --decision received --as %s.\n' \
        "$who" "$repo" "${n:-unknown}" "$bin" "$who" "$root" "$who"
    ;;
Stop)
    list=""
    n=$(cd "$root" && SCARLET_ROOT="$root" timeout 8 "$bin" manager-tools coord-board inbox --unread-count --as "$who" --repo "$root" 2>/dev/null |
        sed -n 's/.*"unread":\([0-9]*\).*/\1/p' | head -1)
    [ "${n:-0}" -gt 0 ] 2>/dev/null && list="$n unread direct message(s)"
    start=$(cat "$state/$who.start" 2>/dev/null)
    ref="refs/remotes/origin/board/global"
    if [ -n "$start" ] && git -C "$root" rev-parse --verify --quiet "$ref" >/dev/null 2>&1; then
        acks=$(git -C "$root" ls-tree --name-only "$ref" -- coordination/acks/ 2>/dev/null)
        # one git grep prints every urgent record (one line each) with its path; no spawn per notice
        new=$(git -C "$root" grep -h -F -e '"urgent":true' "$ref" -- coordination/notices/ 2>/dev/null | grep -F '"broadcast":true' |
            sed -n 's/.*"id":"\([^"]*\)".*"posted_at":"\([^"]*\)".*/\2 \1/p')
        printf '%s\n' "$new" | while read -r at id; do
            [ -n "$id" ] || continue
            ep=$(date -d "$at" +%s 2>/dev/null) || continue
            [ "$ep" -ge "$start" ] || continue
            printf '%s\n' "$acks" | grep -qxF "coordination/acks/$id--$who.json" && continue
            printf '%s\n' "$id"
        done > "$state/$who.urgent"
        for id in $(cat "$state/$who.urgent" 2>/dev/null); do list="$list${list:+, }urgent broadcast $id"; done
    fi
    [ -n "$list" ] || { rm -f "$state/$who.blocked"; exit 0; }
    digest=$(printf '%s' "$list" | cksum | cut -d' ' -f1)
    [ "$(cat "$state/$who.blocked" 2>/dev/null)" = "$digest" ] && exit 0   # refused once for this exact set: never trap the session
    printf '%s\n' "$digest" > "$state/$who.blocked"
    reason="Unacknowledged Manager messages for $who: $list. Before ending the turn read them with $bin manager-tools coord-board inbox --pending --as $who --repo $root, act on what they ask, and acknowledge each with $bin manager-tools coord-board ack <id> --decision received --as $who --repo $root."
    reason=$(printf '%s' "$reason" | sed 's/\\/\\\\/g; s/"/\\"/g')
    printf '{"decision":"block","reason":"%s"}\n' "$reason"
    ;;
esac
exit 0
