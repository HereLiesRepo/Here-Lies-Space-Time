#!/usr/bin/env sh
# PermissionRequest hook (MGR-PERMISSION-PROMPTS-ANSWERED-WITH-NOBODY-AWAKE-20261106, owner OWNER-2967422f-ebc6f033d805 and
# OWNER-2967422f-4664f0634e3f: "the CLI itself must grant permissions, not a polling loop").
#
# Claude Code runs this when a tool call would otherwise stop at a permission prompt, in the lane's own CLI, at the moment
# of the prompt: no polling loop, no sessions API, no model turn, nothing that depends on the master or its host. It prints
#   {"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}
# to grant the request, or prints nothing, which lets the request fall through to the normal prompt.
#
# It grants everything that reaches it EXCEPT a short list, where it prints nothing:
#   1. a credential store: a Bash command naming .scarlet-acct, .credentials.json, auth.json, oauth_token, state/credentials,
#      .ssh, .aws, .netrc, .git-credentials or an *_API_KEY variable, and any file tool (Read, Edit, Write, MultiEdit,
#      NotebookEdit, Glob, Grep) whose path names one;
#   2. an outward send: a Bash command that sends content to a host other than github.com (curl or wget with a data, form,
#      upload or write method, or piped into a shell; ssh, scp, sftp, rsync, nc, netcat, ncat, telnet, ftp);
#   3. a permission-settings file or a guard script: Edit, Write or MultiEdit of .claude/settings.json,
#      .claude/settings.local.json, a *_guard.sh, or this hook. An agent does not widen its own permissions or remove its
#      own guards without the owner (not in the owner's list: added so that granting everything cannot switch off the
#      guards that deny deletes, pushes to main, bulk stages and Python commits).
# Prior work credited: c3fb6285e8faa687c1fc4f7bab36f16743859b5b and 9f7810fde23ef4649884ab3dad8b49400c6728cb (xacct approve and its committed-rule gate, the timer path this hook replaces).
# Deletes, pushes to main, force pushes, bulk stages and Python commits never need this hook: the PreToolUse guards deny them.
#
# Deliberately jq-free, and it reads the payload the way the sibling guards do: the JSON escapes \\ and \" are folded out of
# the way, then \t \r \n are decoded and a backslash-newline continuation is deleted, as the shell does.
payload=$(cat)

ALLOW='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'

esc=$(printf '%s' "$payload" | sed 's/\\\\/\x02/g; s/\\"/\x01/g')
tool=$(printf '%s' "$esc" | grep -oE '"tool_name"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed 's/^"tool_name"[[:space:]]*:[[:space:]]*"//; s/"$//')
[ -n "$tool" ] || exit 0

fall_through() { exit 0; }

# the text a rule judges: a Bash command, else the path-like fields of a file tool
case $tool in
  Bash)
    text=$(printf '%s' "$esc" \
      | grep -oE '"command"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 \
      | sed 's/^"command"[[:space:]]*:[[:space:]]*"//; s/"$//' \
      | sed 's/\x01/"/g; s/\x02/\\/g')
    text=$(printf '%s' "$text" | sed 's/\\t/\t/g; s/\\r/\n/g; s/\\n/\n/g')
    text=$(printf '%s' "$text" | sed -e ':a' -e 'N' -e '$!ba' -e 's/\\\n//g')
    ;;
  Read|Edit|Write|MultiEdit|NotebookEdit|Glob|Grep)
    text=$(printf '%s' "$esc" \
      | grep -oE '"(file_path|notebook_path|path|pattern)"[[:space:]]*:[[:space:]]*"[^"]*"' \
      | sed 's/^"[a-z_]*"[[:space:]]*:[[:space:]]*"//; s/"$//' \
      | sed 's/\x01/"/g; s/\x02/\\/g')
    ;;
  *) text="" ;;
esac

# 1. credential stores
if [ -n "$text" ]; then
  if printf '%s' "$text" | grep -qE '(^|[^A-Za-z0-9_])(\.scarlet-acct|\.credentials\.json|auth\.json|oauth_token|\.netrc|\.git-credentials)([^A-Za-z0-9_]|$)|state/credentials|(^|[/~ "'"'"'=])\.(ssh|aws)(/|[ "'"'"']|$)|[A-Z0-9_]*_API_KEY'; then
    fall_through
  fi
fi

# 2. outward sends, Bash only
if [ "$tool" = "Bash" ] && [ -n "$text" ]; then
  # ssh, scp, sftp, rsync, nc, netcat, ncat, telnet and ftp at a command position
  if printf '%s' "$text" | grep -qE '(^|[;&|(`[:space:]])(ssh|scp|sftp|rsync|nc|netcat|ncat|telnet|ftp)([[:space:]]|$)'; then
    fall_through
  fi
  # curl and wget: a data, form, upload or write method, or piped into a shell, unless the only host is github.com
  if printf '%s' "$text" | grep -qE '(^|[;&|(`[:space:]])(curl|wget)([[:space:]]|$)'; then
    sends=0
    if printf '%s' "$text" | grep -qE '(^|[[:space:]])(-d|-F|-T|--data[a-z-]*|--form[a-z-]*|--upload-file|--post[a-z0-9-]*|--method=?(POST|PUT|PATCH|DELETE))([[:space:]=]|$)|-X[[:space:]]*(POST|PUT|PATCH|DELETE)|\|[[:space:]]*(sudo[[:space:]]+)?(ba|z)?sh([[:space:]]|$)'; then sends=1; fi
    if [ "$sends" = 1 ]; then
      others=$(printf '%s' "$text" | grep -oE 'https?://[^/[:space:]"'"'"']+' | grep -viE '^https?://([a-z0-9-]+\.)?(api\.)?github\.com(:[0-9]+)?$' | head -1)
      hosts=$(printf '%s' "$text" | grep -oE 'https?://[^/[:space:]"'"'"']+' | head -1)
      # no github.com-only URL: any other host, or no recognisable host at all, falls through
      if [ -n "$others" ] || [ -z "$hosts" ]; then fall_through; fi
    fi
  fi
fi

# 3. permission settings and guard scripts, by file tool
case $tool in
  Edit|Write|MultiEdit|NotebookEdit)
    if printf '%s' "$text" | grep -qE '(^|/)\.claude/settings(\.local)?\.json$|(^|/)[A-Za-z0-9_]*_guard\.sh$|(^|/)permission_request\.sh$'; then
      fall_through
    fi
    ;;
esac

printf '%s' "$ALLOW"
exit 0
