#!/usr/bin/env bash
# PreToolUse hook for Bash. Turns away commands that would stop on a permission prompt, before
# the prompt reaches the user (see rules/permissions.md). Exit 2 blocks the command and hands the
# message on stderr back to the agent. A JSON file as the first argument stands in for stdin
# when testing; no-prompts.test.sh holds the cases.

here="$(cd "$(dirname "$0")" && pwd)"
rules="$(cd "$here/.." && pwd)/rules/permissions.md"
# Without jq the call can't be read. An empty read would let everything through.
command -v jq >/dev/null 2>&1 || { echo "Blocked: jq isn't installed, so this guard can't read the call. Install jq." >&2; exit 2; }
command=$(jq -r '.tool_input.command // empty' "${1:-/dev/stdin}")

refuse() {
  echo "Blocked before it could ask for permission: $1 Follow $rules: edit files with the Edit or Write tools. Put anything longer than one line in a script file run by its path. Send one plain command per Bash call." >&2
  exit 2
}

# Single-quoted text is literal to the shell, so backticks and <( inside it are only words.
unquoted=$(printf '%s' "$command" | sed "s/'[^']*'//g")

if printf '%s' "$command" | grep -Eq '(^|[^[:alnum:]_.-])python[0-9.]*[[:space:]]+(-[[:alpha:]]+[[:space:]]+)*-[[:alpha:]]*c([[:space:]]|$)'; then
  refuse "inline python (python -c)."
fi
if printf '%s' "$unquoted" | grep -q '`'; then
  refuse "command substitution (backticks)."
fi
if printf '%s' "$unquoted" | grep -Eq '[<>]\('; then
  refuse "process substitution (<(...) or >(...))."
fi
if printf '%s' "$command" | grep -Eq '<<-?[[:space:]]*['"'"'"]?[[:alpha:]_]'; then
  refuse "a heredoc (<<)."
fi
if printf '%s' "$command" | grep -Eq '(^|[;&|])[[:space:]]*(env[[:space:]]+)?[[:alpha:]_][[:alnum:]_]*=[^[:space:]]*[[:space:]]+[^[:space:]]'; then
  refuse "an env-var prefix (VAR=x cmd)."
fi
if printf '%s' "$command" | grep -q '/dev/null'; then
  refuse "/dev/null (write scratch output to a file in the project's scratch folder instead)."
fi
# sed can read or write any file, so the read block can't check it and it always asks. As a
# command (also after -exec or xargs, by any path), never as a word inside a message.
if printf '%s' "$unquoted" | grep -Eq '((^|[;&|(])[[:space:]]*|(-exec|xargs)[[:space:]]+)([^[:space:]]*/)?g?sed([[:space:]]|$)'; then
  refuse "sed (read with the Read tool, change files with Edit or Write)."
fi
# Inline JavaScript (node -e or -p, deno eval, bun -e) can't be checked against the read block
# either, so it always asks. A script file run by its path is fine.
if printf '%s' "$unquoted" | grep -Eq '(^|[;&|(])[[:space:]]*([^[:space:]]*/)?((node|nodejs|bun)([[:space:]]+-[^[:space:]]+)*[[:space:]]+(-(e|p|pe|ep)|--eval|--print)([[:space:]=]|$)|deno[[:space:]]+eval([[:space:]]|$))'; then
  refuse "inline JavaScript (node -e, node -p, deno eval or bun -e)."
fi
if printf '%s' "$command" | grep -q '\$('; then
  refuse "command substitution (\$(...))."
fi
# Commands joined by &&, || or ; or on separate lines are checked part by part, so one part
# without an allow rule (a cd, a read outside the project) makes the whole call ask. Quoted text
# is only words (a commit message may hold ";" or several lines) and find's \; ends an -exec.
# Newlines become \001 first so a quoted string over several lines is stripped as one. Pipes
# are left alone: a filter can't be sent as its own call.
bare=$(printf '%s' "$command" | tr '\n' '\001' | sed -E "s/'[^']*'//g; s/\"([^\"\\\\]|\\\\.)*\"//g; s/\\\\;//g")
if printf '%s' "$bare" | grep -Eq '&&|\|\||;'; then
  refuse "commands joined by &&, || or ; (send each as its own Bash call: independent calls can go in one message; for cd dir && x, use paths or git -C)."
fi
if printf '%s' "$bare" | sed -E $'s/\001+$//' | grep -q $'\001'; then
  refuse "commands on separate lines (send each as its own Bash call)."
fi
# Curly braces in a gh command's --jq filter make it ask even when an allow rule covers the
# command. gh and its --jq are looked for outside quotes, so a message that names them passes.
if printf '%s' "$bare" | grep -Eq '(^|[;&|(])[[:space:]]*([^[:space:]]*/)?gh[[:space:]](.*[[:space:]])?(--jq|-q)([[:space:]=]|$)' &&
  printf '%s' "$command" | tr '\n' '\001' | grep -Eq "[[:space:]](--jq|-q)[[:space:]=]*('[^']*[{]|\"([^\"\\\\]|\\\\.)*[{]|[^[:space:]'\"]*[{])"; then
  refuse "curly braces in a gh --jq filter (leave the filter out and read the JSON, or use one without braces)."
fi
exit 0
