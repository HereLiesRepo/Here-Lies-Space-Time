#!/usr/bin/env sh
# Bulk-stage guard -- see AGENT_AUTHORITY.md and the V5 ScarletManager packet,
# "no repository-wide `git add -A` in multi-worker execution".
#
# PreToolUse/Bash. Reads the hook payload on stdin, isolates the command field,
# and denies a repository-wide stage.
#
# Why this exists: this working tree is shared. On any given night several
# windows and workers hold in-flight edits in the SAME checkout -- twenty
# modified files belonging to other lanes is normal, not exceptional. A
# repository-wide stage sweeps every one of them into one agent's commit, under
# one agent's identity, with a message describing something else entirely. The
# work is not lost, but its authorship, its review and its claim boundary are,
# and the next window discovers its changes already pushed by someone who never
# read them.
#
# Exact-path staging is not a style preference here. It is how the claim system
# stays true: an agent commits the paths it claimed and nothing else.
#
# Deliberately jq-free -- AND NOT FOR THE REASON THIS COMMENT USED TO GIVE.
# It said "this machine has no jq on PATH". Measured 2026-09-09: /usr/bin/jq
# is jq-1.7, a system package dated 2025-07-16, so that premise was false for
# the whole life of this file. The DECISION stands and is now a choice rather
# than a necessity: the load-bearing half of the sentence -- a guard that
# silently no-ops is worse than no guard at all -- is a reason to depend on
# nothing, and it holds whether or not the tool happens to be installed.
# The command field is isolated
# with grep -o so a mention of "git add -A" in the description field cannot
# trigger a false deny.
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
# separator (; && || | newline) or an opening paren. Without this, `grep -n
# 'git add -A' docs/` denies itself: the phrase appears in the command text, and
# a guard that blocks you from searching for the thing it guards is a guard
# people switch off. Isolating the command field alone does not cover this,
# because the mention is inside the command, not the description.
# A newline inside the command arrives as the two characters \ and n, because
# the payload is JSON -- so a multi-line command puts every line after the first
# in the MIDDLE of the string, where ^ never matches. This guard shipped with
# that hole on 2026-08-27 and `cd foo\ngit add -A` was allowed; the sibling
# python guard had the same one, found the same day when several python3 calls
# ran before a single-line invocation finally tripped it.
#
# Splitting the literal \n pair first is what makes the anchor mean what the
# comment below says it means.
#
# A NEWLINE IS NOT THE ONLY WHITESPACE JSON ESCAPES, found 2026-09-19 by running
# it rather than by reading. A TAB arrives as the two characters \ and t, so
# `git<TAB>add -A` reached every matcher below as the literal text `git\tadd -A`
# -- in which `git` and `add` are separated by nothing [[:space:]] recognises,
# while the shell runs it exactly as if it were a space. \r is decoded to a
# newline for the same reason: it is a command boundary the splitter could not
# see. The guard was reading a different string from the one the shell would.
cmd=$(printf '%s' "$cmd" | sed 's/\\t/\t/g; s/\\r/\n/g; s/\\n/\n/g')

# A BACKSLASH AT END OF LINE IS A LINE CONTINUATION, and decoding the newline is
# what exposed it -- one command became two segments and neither one matched:
#
#     git \
#       add -A
#
# splits into `git \` and `  add -A`. The first has no subcommand and the second
# has no `git`. Join the continuation back into one line BEFORE splitting on
# separators, or every anchor below is reading half a command. Confirmed ALLOWED
# before this line existed.
#
# AND THAT REPAIR SUBSTITUTED A SPACE WHERE THE SHELL REMOVES THE PAIR ENTIRELY,
# which left the same hole one character narrower and in all three guards. POSIX
# deletes the backslash AND the newline before the input is split into tokens,
# so a continuation INSIDE a token is invisible to the shell and was a separator
# to this guard. Confirmed 2026-09-19 by running each against the installed
# guard, ALLOWED every one:
#
#     gi\<newline>t add -A        git ad\<newline>d -A
#     git m\<newline>v old new    pyth\<newline>on3 --version
#
# each confirmed by feeding the exact JSON payload to the installed script, and
# the repair is proved by a negative control: restore `s/\\\n/ /g` and exactly
# those cases flip back to ALLOW, with no other case moving in either direction.
#
# A THROWAWAY REPOSITORY CONFIRMED THE BLAST RADIUS AND NOT THE BYPASS, and the
# difference is worth writing down because the first draft of this comment got
# it wrong. `gi\<newline>t -C <path> add -A` was run in a scratch repo, it staged
# the entire tree, and that was recorded here as having "passed the live hook".
# It had not: the control -- a PLAIN `git -C <path> add -A`, which this script
# denies when invoked directly -- was allowed in the same session, and
# CLAUDE_PROJECT_DIR was empty. NO guard ran at all, so that run measured the
# shell's line-continuation rule and git's reach, both real, and measured
# nothing whatever about this guard. The evidence for the bypass is the direct
# invocation above plus the control; the scratch repo is evidence only that the
# joined command stages everything.
#
# Deleting rather than spacing is what the shell does, and it is strictly more
# faithful in BOTH directions rather than merely stricter: `git \<newline>  add
# -A` still joins, because the space before the backslash is its own character
# and survives; and `git\<newline>add -A` correctly stays ALLOWED, because the
# shell runs a command named `gitadd` and nothing is staged. A guard that reads
# a different string from the one the shell runs is the defect class this file
# already names twice above -- once for the tab, once for the newline.
cmd=$(printf '%s' "$cmd" | sed -e ':a' -e 'N' -e '$!ba' -e 's/\\\n//g')

# `)` CLOSES A COMMAND POSITION AS SURELY AS `(` OPENS ONE, and the splitter
# broke on one of the pair. Two live consequences, both confirmed by running
# them: `(git add -A)` left the token as `-A)`, where every matcher below wants
# whitespace or end-of-line after it, and `case x in y) git add -A;; esac` never
# reached a command position at all. The sibling rename guard happened to survive
# the first of those, because its token is `mv` and the paren lands after the
# ARGUMENTS rather than after the token -- one law, two matchers, and only one of
# them exposed. That is the argument for fixing the splitter rather than the
# character class.
#
# AND A BACKTICK OPENS A COMMAND POSITION TOO, which this splitter did not know
# until 2026-09-19. `` `git add -A` `` reached no matcher at all, because the
# backtick is neither a separator here nor whitespace, so the segment began with
# a backtick and every anchor below wants `git` as its first word. Confirmed
# ALLOWED against the installed guard, and confirmed end to end in a throwaway
# repository where the backtick form staged the WHOLE TREE -- byte for byte the
# blast radius of `git add -A`, which is the act this file exists to refuse.
# Every one of these was ALLOWED before this character was added:
#
#     `git add -A`    echo `git add -A`    x=`git add -A`
#
# One character rather than a second matcher, for the reason the paren pair took
# one: the backtick both OPENS and CLOSES the substitution, so a single class
# entry covers both ends. `$(...)` was already covered by the parens, which is
# why only the older spelling was still open -- the commoner form being closed
# is exactly how this hole stayed invisible, the same way `&&` hid the keyword
# hole on 2026-09-17.
cmd=$(printf '%s' "$cmd" | sed 's/[;&|()`]/\n/g')

# A SHELL KEYWORD HOLDS A COMMAND POSITION TOO, and this guard was blind to
# three forms until 2026-09-17: `for f in a; do git add -A; done`,
# `if true; then git add -A; fi` and `{ git commit -a -m x; }`. The splitter
# above breaks on ; & | ( and newline, so the segment reads " do git add -A"
# and the anchor below wants `git` first. Confirmed by running all three, not
# by reading. See no_python_guard.sh for how it was found.
#
# AND SO DOES A WRAPPER. This guard had NO wrapper strip at all until
# 2026-09-19, although its sibling no_python_guard.sh grew one on 2026-09-03 for
# precisely this reason. The repair was made once, for one guard, and never given
# to the other two -- a fix that lands in one copy of a law and not the others,
# which is the drift this portfolio gates against everywhere else. Every one of
# these was confirmed ALLOWED by RUNNING it against the installed guard:
#
#     time git add -A      exec git add -A      eval git add -A
#     command git add -A   env git add -A       nohup git add -A
#     timeout 5 git add -A sudo git add -A      FOO=1 git add -A
#     sh -c "git add -A"   >out git add -A      \git add -A
#
# ENUMERATED, never a wildcard: a wildcard leading token would eat `git` itself
# and turn every deny into an allow. The two SHAPE rules are not wildcards
# either, and that is checkable rather than asserted -- a NAME=VALUE assignment
# must contain an `=` and a redirection must start with `<` or `>`, and `git`
# has neither, so neither rule can consume the word this guard is looking for.
#
# One loop for keywords AND wrappers, because they nest and alternate:
# `sudo sh -c "if true; then git add -A; fi"` needs three strips in two classes.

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

deny=""

# `git add -A`, `git add --all`, `git add .` -- the whole tree, however spelled.
# `-A` is matched inside a combined short-flag cluster (-Av, -uA) too.
#
# THREE MORE SPELLINGS OF THE SAME REACH, all confirmed ALLOWED on 2026-09-19.
# `git stage` is a documented synonym for `git add` and this matcher was spelled
# `add`. `-u` / `--update` with no pathspec stages every tracked modification in
# the repository -- the same blast radius as `-A` minus untracked files, which is
# still every other lane's in-flight edit, and it is the spelling a worker
# reaches for when `-A` is refused. `:/` is that reach written as a pathspec and
# a bare `*` is `.` written as a glob. A guard that refuses one spelling of an
# act and admits four others has not refused the act.
#
# AND THE SENTENCE ABOVE WAS FALSIFIED BY ITS OWN COMMIT, found 2026-09-19 by
# fuzzing the installed guard rather than by reading it. The pathspec alternative
# was `[.]` followed by a terminator, so `.` was refused and A TRAILING SLASH
# WALKED PAST: `git add ./`, `git add .//`, `git add ./.`, `git add .///`,
# `git add -- ./` and `git stage ./` were every one of them ALLOWED. Each was
# confirmed in a throwaway repository to stage THE ENTIRE TREE -- byte for byte
# the blast radius of `git add .`, which sits one alternative away in the same
# regex being refused. `./` is not an exotic spelling either; it is what tab
# completion produces for the current directory.
#
# The repair is `[.][./]*` rather than a wildcard, for the reason every other
# matcher in this file is enumerated: `[./]*` can only ever consume dots and
# slashes, so it cannot reach a pathspec that names a real file. Checked in both
# directions rather than asserted -- `git add ./src/file.c` and
# `git add .gitignore` stay ALLOWED, because the character after the dots is a
# name character and no terminator follows. `git add ..` now denies, and that is
# correct rather than collateral: from a subdirectory it stages the parent
# recursively, and from the root git refuses it anyway.
#
# AND A TRAILING GLOB WALKED PAST BOTH, found 2026-10-22
# (BUGSWEEP-20261022-BULK-STAGE-GLOB-SPELLINGS): `*` and `:/` were refused while
# `git add ./*` and `git add ':/*'` were ALLOWED, and each staged every path of
# a throwaway repository. The dot and colon alternatives now take an optional
# trailing `*`; `git add ./src/*.c` stays allowed, since a name follows.
if printf '%s' "$cmd" | grep -qE "^[[:space:]]*git[[:space:]]+(add|stage)([[:space:]]+--?[A-Za-z-]+)*[[:space:]]+[\"']?(-[A-Za-z]*[Au][A-Za-z]*|--all|--update|--no-ignore-removal|[.][./]*[*]?|[*]|:[/]?[*]?)[\"']?([[:space:]]|[\\]|[\"]|[']|[)]|\$)"; then
  deny="git add -A / --all / -u / . / :/ "
fi

# `git commit -a` stages every tracked modification without ever saying "add".
# Same blast radius, different spelling. `-am` and `-a -m` both count.
if printf '%s' "$cmd" | grep -qE "^[[:space:]]*git[[:space:]]+commit([[:space:]]+--?[A-Za-z-]+)*[[:space:]]+-[A-Za-z]*a[A-Za-z]*([[:space:]]|[\\]|[\"]|[']|[)]|\$)"; then
  deny="git commit -a"
fi
# AN OPTION THAT TAKES A VALUE HID THE -a (BUGSWEEP-20261022-BULK-STAGE-COMMIT-A-AFTER-ARG):
# the rule above admits only value-less option words before the cluster, so
# `git commit -m x -a`, `-m "fix it" -a`, `--message=x -a` and `-F msg.txt -a`
# were ALLOWED and `git commit -m x -a` committed an unstaged tracked edit. The
# command is re-read with every quoted string collapsed to one word, so a value
# of any spelling is one token and a message that merely CONTAINS -a is not a flag.
qcmd=$(printf '%s' "$cmd" | sed -E "s/\"[^\"]*\"/Q/g; s/'[^']*'/Q/g")
if printf '%s' "$qcmd" | grep -qE "^[[:space:]]*git[[:space:]]+commit([[:space:]]+[^[:space:]]+)*[[:space:]]+-[A-Za-z]*a[A-Za-z]*([[:space:]]|\$)"; then
  deny="git commit -a"
fi
if printf '%s' "$cmd" | grep -qE "^[[:space:]]*git[[:space:]]+commit([[:space:]]+[^[:space:]\"]+)*[[:space:]]+--all([[:space:]]|[\\]|[\"]|[']|[)]|\$)"; then
  deny="git commit --all"
fi

if [ -n "$deny" ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Repository-wide staging is refused (%s). This checkout is shared: other windows and workers hold in-flight edits in it right now, and a whole-tree stage commits their work under your identity, inside your message, outside your claim. Stage the exact paths you claimed and changed -- `git add path/one path/two` -- and commit those. Run `git status --porcelain` first if you are unsure what else is dirty; anything you did not touch is somebody else late in their own task. If a sweep is genuinely wanted, that is the architect'"'"'s call: show him the exact file list and stop."}}' "$deny"
fi
exit 0
