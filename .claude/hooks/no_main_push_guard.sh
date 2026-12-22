#!/usr/bin/env sh
# Main-push guard: RETIRED on the owner's direct order, 2026-11-10
# (OWNER-6f789dad-99661dd16f18, his words: "UNDO THR FUCKING HOOK"; and
# OWNER-6f789dad-47caa4190fdf: "I DONT WANT MOTHER FUCKING SHIT LANDED ON MAIN
# I WANT MAIN EDITED ITSELF ... STRAIGHT TO MAIN").
#
# Until then this hook denied every `git push` whose destination was `main`,
# so main could change only through the Manager's `git accept-commit`. The
# owner stopped Manager use on 2026-11-10 while the Manager is audited and
# repaired, and ordered commits made directly on main.
#
# It now allows every command. The previous guard is in git history at
# af17a4085b8 (.claude/hooks/no_main_push_guard.sh); restore it from there
# when the owner orders main closed again.
cat >/dev/null 2>&1
exit 0
