#!/bin/sh
# manager_door.sh <hook script>: a session opened in any repository of the portfolio is held by the Manager.
# MGR-FIX-THE-MASTER-CAN-WORK-AROUND-MANAGER-UNSEEN-20261224; owner OWNER-ad0285ce-71f83cb4b950, 2026-12-29: "make the shit and hooks
# actually enforceable it's dumb as fuck manager is just a suggestion to you".
#
# Measured that day in a cloud session opened in HereLiesScarlet: the user-level hooks main-sync installs run only in a session rooted at
# the portfolio parent, and the repository's own settings.json carried no job guard, no fence, no intake and no closeout. The same Edit was
# let through there and refused no_live_lease by the fence itself. Claude Code reads hooks only from the folder a session is opened in,
# so the door stands in every repository. It holds no rule of its own: it finds the ScarletManager checkout and hands the payload to the
# Manager's own hook of the given name, with CLAUDE_PROJECT_DIR naming the Manager, and gives back that hook's answer and exit code.
#
# With no ScarletManager checkout there is nothing to ask, and that is not a way out: an edit inside a repository and a git commit or push
# are refused, and the refusal names the steps that bring the Manager. Reading, files outside a repository and those steps stay open. A
# file written by a shell command is not seen in that state; it cannot be committed or pushed until the Manager is there and judges it.
# There is no variable that turns the door off. Court: make -C native_c_body -f Makefile.presence_hook manager-door-court.
hook=${1:-job_required_guard.sh}
case $hook in */*|.*|'') exit 0 ;; esac
proj=$(CDPATH= cd -- "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null && pwd -P) || proj=$(pwd -P)

# The Manager's checkout: beside the repository or any folder above it (a worktree stands deeper), else under $HOME.
manager_at() { [ -f "$1/.claude/hooks/job_required_guard.sh" ] && [ -d "$1/native_c_body" ] && root=$(CDPATH= cd -- "$1" && pwd -P); }
root=
manager_at "$proj" && exit 0   # the Manager's own checkout registers these hooks itself
d=$proj
while [ -z "$root" ]; do
    d=$(dirname -- "$d")
    manager_at "$d/ScarletManager" || manager_at "$d/scarletmanager" || [ "$d" != / ] || break
done
[ -n "$root" ] || manager_at "${HOME:-/root}/ScarletManager" || manager_at "${HOME:-/root}/scarletmanager"

if [ -n "$root" ]; then
    [ -f "$root/.claude/hooks/$hook" ] || exit 0   # an older Manager without this hook
    unset SCARLET_ROOT                             # the root is the one found here, not one a shell left behind
    CLAUDE_PROJECT_DIR=$root exec sh "$root/.claude/hooks/$hook"
fi

steps="attach it with add_repo (HereLiesRepo/ScarletManager, access push), clone it to $(dirname -- "$proj")/scarletmanager, build it with make -C native_c_body -f Makefile.dual _manager-linux, then take a job with manager-tools next-job"
steps=$(printf '%s' "$steps" | sed 's/\\/\\\\/g; s/"/\\"/g')
case $hook in
owner_prompt_intake.sh)
    cat >/dev/null 2>&1
    printf 'ScarletManager is not in this container, so this message is not saved, no job covers the work, and edits, commits and pushes are refused. First: %s. Then save this message with manager-tools owner-intake --from-chat.\n' "$steps"
    exit 0 ;;
job_required_guard.sh) ;;
*) cat >/dev/null 2>&1; exit 0 ;;
esac

# Escaped backslashes and quotes are set aside, so a value ends at its own closing quote.
esc=$(cat | tr '\n' ' ' | sed 's/\\\\/\x02/g; s/\\"/\x01/g')
field() { printf '%s' "$esc" | grep -oE "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -1 | sed "s/^\"$1\"[[:space:]]*:[[:space:]]*\"//; s/\"\$//" | sed 's/\x01/"/g; s/\x02/\\/g'; }
deny() {
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"manager_absent: %s is refused: ScarletManager is not in this container, so no job covers it. Do this: %s."}}\n' "$1" "$steps"
    exit 0
}
path=$(field file_path)
[ -n "$path" ] || path=$(field notebook_path)
if [ -n "$path" ]; then
    case $path in /*) ;; *) path=$(field cwd)/$path ;; esac
    d=$(dirname -- "$path")
    while [ ! -d "$d" ] && [ "$d" != / ]; do d=$(dirname -- "$d"); done
    git -C "$d" rev-parse --show-toplevel >/dev/null 2>&1 || exit 0   # in no repository: scratch
    deny "an edit in a repository"
fi
# git commit and git push, wherever they stand in the command and whatever options come before the verb (the job guard's own reading).
printf '%s' "$(field command)" | sed 's/\\n/\n/g; s/[;&|(]/\n/g' |
    grep -qE '^[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|[{!]|do|then|else)[[:space:]]+)*(/[^[:space:]]*/)?git([[:space:]]+(-C[[:space:]]+[^[:space:]]+|-c[[:space:]]+[^[:space:]]+|--[a-z-]+(=[^[:space:]]+)?))*[[:space:]]+(commit|push)([[:space:]]|$)' &&
    deny "a git commit or push"
exit 0
