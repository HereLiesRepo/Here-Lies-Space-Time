#!/usr/bin/env sh
# LAW 1 guard -- see AGENT_AUTHORITY.md, "LAW 1 - names are specification".
#
# PreToolUse/Bash. Reads the hook payload on stdin, isolates the command field,
# and denies a tracked rename.
#
# Deliberately jq-free -- AND NOT FOR THE REASON THIS COMMENT USED TO GIVE.
# It said "this machine has no jq on PATH". Measured 2026-09-09: /usr/bin/jq
# is jq-1.7, a system package dated 2025-07-16, so that premise was false for
# the whole life of this file. The DECISION stands and is now a choice rather
# than a necessity: the load-bearing half of the sentence -- a guard that
# silently no-ops is worse than no guard at all -- is a reason to depend on
# nothing, and it holds whether or not the tool happens to be installed.
# The command field is isolated
# with grep -o so a mention of "git mv" in the description field cannot trigger
# a false deny.
payload=$(cat)
# Two ways the old extraction let a command through unexamined, both found on
# 2026-08-27 and one of them live. A payload spelling the key with a space after
# the colon -- "command": "..." -- matched nothing at all. And an ESCAPED QUOTE
# inside the command truncated [^"]* at the backslash-quote, so everything after
# the first embedded quote went unscanned:
#
#     sed -i \"s/a/b/\" f.c; python3 --version
#
# That second one is not hypothetical. It is how a python3 call actually ran on
# 2026-08-27 while the worker believed it was being checked, and it was found
# because that worker reported its own slip rather than because any guard fired.
#
# So: fold \" to a byte that cannot appear in JSON text, scan, fold it back, and
# allow whitespace around the colon.
# Fold order matters and cost a real miss. An escaped backslash immediately
# before the CLOSING quote -- the JSON "...-A\\" -- was mis-scanned when \" was
# folded first: the second backslash paired with the real closing quote, the
# string never terminated where it should, and the command came back mangled.
# So \ is folded FIRST, then \", and both are unfolded in the reverse order.
esc=$(printf '%s' "$payload" | sed 's/\\\\/\x02/g; s/\\"/\x01/g')
cmd=$(printf '%s' "$esc" \
  | grep -oE '"command"[[:space:]]*:[[:space:]]*"[^"]*"' \
  | sed 's/^"command"[[:space:]]*:[[:space:]]*"//; s/"$//' \
  | sed 's/\x01/"/g; s/\x02/\\/g')

# Only match git at a COMMAND position -- start of the line, or just after a
# separator (; && || | newline) or an opening paren. This guard SHIPPED WITHOUT
# that anchor and matched the rename verb anywhere in the command text, so
# searching the docs for the phrase denied itself, and so did editing this file.
# Nobody noticed because the old extraction truncated at the first escaped quote
# and the phrase usually vanished before the match ran -- one defect hiding
# another. CLAUDE.md meanwhile stated that all three guards anchor to command
# position. Two of them did.
#
# A newline arrives as the two characters \ and n because the payload is JSON,
# so a multi-line command puts every line after the first in the MIDDLE of the
# string where ^ never matches. Splitting that pair first is what makes the
# anchor mean what this comment says.
#
# A NEWLINE IS NOT THE ONLY WHITESPACE JSON ESCAPES, found 2026-09-19 by running
# it rather than by reading. A TAB arrives as the two characters \ and t, so
# `git<TAB>mv a b` reached the matcher below as the literal text `git\tmv a b`
# -- in which `git` and `mv` are separated by nothing [[:space:]] recognises,
# while the shell runs it exactly as if it were a space. \r is decoded to a
# newline for the same reason: it is a command boundary the splitter could not
# see. The guard was reading a different string from the one the shell would.
cmd=$(printf '%s' "$cmd" | sed 's/\\t/\t/g; s/\\r/\n/g; s/\\n/\n/g')

# A BACKSLASH AT END OF LINE IS A LINE CONTINUATION, and decoding the newline is
# what exposed it -- one command became two segments and neither one matched:
#
#     git \
#       mv a b
#
# splits into `git \` and `  mv a b`. The first has no subcommand and the second
# has no `git`. Join the continuation back into one line BEFORE splitting on
# separators. Confirmed ALLOWED before this line existed.
#
# AND THAT REPAIR SUBSTITUTED A SPACE WHERE THE SHELL REMOVES THE PAIR ENTIRELY,
# which left the same hole one character narrower and in all three guards. POSIX
# deletes the backslash AND the newline before the input is split into tokens,
# so a continuation INSIDE a token is invisible to the shell and was a separator
# to this guard: `git m\<newline>v old new` is `git mv old new` to the shell and
# was `git m v old new` here -- no match, and ALLOWED. Confirmed 2026-09-19 by
# running it against the installed guard, alongside `gi\<newline>t add -A` and
# `pyth\<newline>on3 --version` in the two sibling guards.
#
# Deleting rather than spacing is what the shell does, and it is strictly more
# faithful in BOTH directions rather than merely stricter: `git \<newline>  mv a
# b` still joins, because the space before the backslash is its own character
# and survives; and `git\<newline>mv a b` correctly stays ALLOWED, because the
# shell runs a command named `gitmv` and nothing is renamed.
cmd=$(printf '%s' "$cmd" | sed -e ':a' -e 'N' -e '$!ba' -e 's/\\\n//g')

# `)` CLOSES A COMMAND POSITION AS SURELY AS `(` OPENS ONE, and the splitter
# broke on one of the pair, so `case x in y) git mv a b;; esac` never reached a
# command position at all. This guard happened to survive `(git mv a b)` where
# the bulk-stage guard did not, because `mv` is followed by its arguments rather
# than by the paren -- one law, two matchers, and only one of them exposed. That
# is the argument for repairing the splitter both guards share rather than the
# character class one of them happened to fail on.
#
# AND A BACKTICK OPENS A COMMAND POSITION TOO, unknown to this splitter until
# 2026-09-19. `` `git mv a b` `` reached no matcher, because the segment began
# with a backtick and the anchor below wants `git` as its first word. Confirmed
# ALLOWED against the installed guard. Unlike the paren pair, this one exposed
# all three guards equally -- there is no argument position for the backtick to
# land harmlessly in, because it comes FIRST.
#
# One character rather than a second matcher: the backtick both opens and closes
# the substitution, so a single class entry covers both ends. `$(...)` was
# already covered by the parens, and the commoner form being closed is exactly
# how this older spelling stayed invisible.
cmd=$(printf '%s' "$cmd" | sed 's/[;&|()`]/\n/g')

# A SHELL KEYWORD HOLDS A COMMAND POSITION TOO, and this guard was blind to
# two forms until 2026-09-17: `for f in a; do git mv a b; done` and
# `if true; then git mv a b; fi`. The splitter above breaks on ; & | ( and
# newline, so the segment reads " do git mv a b" and the anchor below wants
# `git` first. Confirmed by running both. See no_python_guard.sh for how the
# class was found.
#
# AND SO DOES A WRAPPER. This guard had NO wrapper strip at all until
# 2026-09-19, although its sibling no_python_guard.sh grew one on 2026-09-03 for
# precisely this reason. The repair was made once, for one guard, and never given
# to the other two -- a fix that lands in one copy of a law and not the others,
# which is the drift this portfolio gates against everywhere else. Every one of
# these was confirmed ALLOWED by RUNNING it against the installed guard:
#
#     time git mv a b      exec git mv a b      eval git mv a b
#     command git mv a b   env git mv a b       nohup git mv a b
#     timeout 5 git mv a b sudo git mv a b      FOO=1 git mv a b
#     sh -c "git mv a b"   >out git mv a b      \git mv a b
#
# ENUMERATED, never a wildcard: a wildcard leading token would eat `git` itself
# and turn every deny into an allow. The two SHAPE rules are not wildcards
# either, and that is checkable rather than asserted -- a NAME=VALUE assignment
# must contain an `=` and a redirection must start with `<` or `>`, and `git`
# has neither, so neither rule can consume the word this guard is looking for.
#
# One loop for keywords AND wrappers, because they nest and alternate:
# `sudo sh -c "if true; then git mv a b; fi"` needs three strips in two classes.

# A quoted word and a path to git run exactly what the bare word runs, so
# git 'add' -A, "git" commit and /usr/bin/git mv are read as their bare forms
# (BUGSWEEP-20261022-GUARDS-QUOTED-OR-PATHED-GIT; no_main_push_guard.sh strips
# both per token). Only a quoted word holding no space is unquoted, so a
# quoted phrase being searched for stays one argument.
while :; do
  next=$(printf '%s' "$cmd" | sed -E \
    -e "s/(^|[[:space:]])'([^[:space:]']*)'([[:space:]]|\$)/\1\2\3/" \
    -e "s/(^|[[:space:]])\"([^[:space:]\"]*)\"([[:space:]]|\$)/\1\2\3/" \
    -e 's/(^|[[:space:]])[^[:space:]]*\/git([[:space:]]|$)/\1git\2/')
  [ "$next" = "$cmd" ] && break
  cmd=$next
done
while :; do
  next=$(printf '%s' "$cmd" | sed -E \
    -e 's/^([[:space:]]*)(do|then|else|elif|if|while|until|[{]|!)[[:space:]]+/\1/' \
    -e 's/^([[:space:]]*)(env([[:space:]]+[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*)*|nohup|nice|ionice([[:space:]]+-[^[:space:]]+)*|time|winpty|exec|eval|command|builtin|doas|sudo([[:space:]]+-[^[:space:]]+)*|stdbuf[[:space:]]+[^[:space:]]+|timeout([[:space:]]+-[^[:space:]]+)*[[:space:]]+[^[:space:]]+|xargs([[:space:]]+-[^[:space:]]+)*([[:space:]]+[0-9]+)?)[[:space:]]+/\1/' \
    -e 's/^([[:space:]]*)(sh|bash|dash|zsh|ksh)[[:space:]]+-c[[:space:]]+/\1/' \
    -e 's/^([[:space:]]*)[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+/\1/' \
    -e 's/^([[:space:]]*)[0-9]*[<>]{1,2}&?[[:space:]]*[^[:space:]]+[[:space:]]+/\1/' \
    -e 's/^([[:space:]]*)\\+/\1/' \
    -e "s/^([[:space:]]*)[\"']+/\1/")
  [ "$next" = "$cmd" ] && break
  cmd=$next
done

# git accepts GLOBAL options BEFORE the subcommand: `git -C <path> add -A`,
# `git --no-pager mv a b`, `git -c k=v commit -a`. Every anchor below expects
# `git` and its subcommand to be ADJACENT, so all of those walked straight past
# this guard until 2026-09-03. `git -C <path>` is not an exotic form -- it is
# exactly what a worktree-pinned session must use to reach the shared canonical
# checkout, which is the one situation this guard exists for. The guard was
# blind in its own scenario.
#
# The options are ENUMERATED, not wildcarded. A wildcard like `-[^ ]*` would
# also eat a future subcommand-shaped token and silently turn a real deny into
# an allow -- the failure this file keeps relearning. The loop re-runs because
# the options repeat: `git -C x -c k=v add -A`.
while :; do
  next=$(printf '%s' "$cmd" | sed -E 's/(^|[[:space:]])git[[:space:]]+(-C[[:space:]]+[^[:space:]]+|-c[[:space:]]+[^[:space:]]+|--git-dir=[^[:space:]]+|--work-tree=[^[:space:]]+|--namespace=[^[:space:]]+|--exec-path=[^[:space:]]*|--super-prefix=[^[:space:]]+|--attr-source=[^[:space:]]+|--no-pager|--paginate|--bare|--literal-pathspecs|--glob-pathspecs|--noglob-pathspecs|--icase-pathspecs|--no-replace-objects|--no-optional-locks|-P|-p)[[:space:]]+/\1git /g')
  [ "$next" = "$cmd" ] && break
  cmd=$next
done

# `git-mv` is the dashed form of the same subcommand -- git's own historical
# spelling, still resolvable through the exec path -- and a matcher wanting
# whitespace between `git` and `mv` let it through. Confirmed ALLOWED on
# 2026-09-19. `[-[:space:]]` is not a widening: it admits exactly one more
# character in exactly one position, and `git mvfoo` is still allowed because
# the trailing class after `mv` is unchanged.
if printf '%s' "$cmd" | grep -qE "^[[:space:]]*git([[:space:]]+|-)mv([[:space:]]|[\\]|[\"]|[']|[)]|\$)"; then
  printf '%s' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"LAW 1 (AGENT_AUTHORITY.md): names are specification. The architect names files, functions and identifiers deliberately, so the names force reasoning about the actual connections alongside his mathematics. No agent renames his names. A name that looks wrong, redundant or misspelled is almost always a deliberate constraint. Correct the REFERENCE to match the name, never the name to match the reference. If a rename is genuinely required that is his call alone: surface the exact conflict and stop."}}'
fi
exit 0
