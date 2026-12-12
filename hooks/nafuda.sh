#!/bin/bash
# nafuda: Claude Code のセッション名（VS Code のタブ・セッション一覧）に Issue 番号と PR 番号を付ける。
# 例: "#128 PR#131 ログイン画面のエラー表示を直す"
#
# UserPromptSubmit と SessionStart の hook として動き、hookSpecificOutput.sessionTitle を返す。
# 番号が 1 つもわからないうちは何も返さない（Claude Code の自動のタイトルのまま）。
# 名前が前回と同じなら返さない（/rename で手で付けた名前を毎回上書きしないため）。
# どこで失敗しても exit 0 で終わり、プロンプトの送信を止めない。

set -u
export PATH="$PATH:/usr/local/bin:/opt/homebrew/bin"

command -v jq >/dev/null 2>&1 || exit 0

# --- 設定（プラグインの userConfig、または環境変数） ---
opt() { # opt <userConfig のキー> <環境変数名> <既定値>
  local key_upper v
  key_upper=$(tr '[:lower:]' '[:upper:]' <<<"$1")
  v=$(printenv "CLAUDE_PLUGIN_OPTION_$key_upper" 2>/dev/null)
  [ -z "$v" ] && v=$(printenv "$2" 2>/dev/null)
  printf '%s' "${v:-$3}"
}
FORMAT=$(opt format NAFUDA_FORMAT '{issue} {pr} {title}')
MAX_LENGTH=$(opt max_length NAFUDA_MAX_LENGTH 80)
FETCH_TITLE=$(opt fetch_issue_title NAFUDA_FETCH_ISSUE_TITLE true)
SPEC_DIR=$(opt spec_dir NAFUDA_SPEC_DIR specs)

# gh は最大 8 秒で打ち切る（timeout が無い環境ではそのまま実行）
run_gh() {
  command -v gh >/dev/null 2>&1 || return 1
  if command -v timeout >/dev/null 2>&1; then timeout 8 gh "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout 8 gh "$@"
  else gh "$@"; fi
}

# --- 入力 ---
input=$(cat)
session_id=$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null)
prompt=$(jq -r '.prompt // empty' <<<"$input" 2>/dev/null)
cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)
event=$(jq -r '.hook_event_name // "UserPromptSubmit"' <<<"$input" 2>/dev/null)
[ -z "$session_id" ] && exit 0
case "$session_id" in *[!A-Za-z0-9._-]*) exit 0 ;; esac
[ -n "$cwd" ] && { cd "$cwd" 2>/dev/null || exit 0; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

# --- セッションごとの記録 ---
data_dir="${CLAUDE_PLUGIN_DATA:-$HOME/.claude/nafuda}/sessions"
mkdir -p "$data_dir" 2>/dev/null || exit 0
state="$data_dir/$session_id.json"
[ -f "$state" ] || echo '{}' >"$state"
# 30 日より古い記録を消す（ときどき）
[ $((RANDOM % 20)) -eq 0 ] && find "$data_dir" -name '*.json' -mtime +30 -delete 2>/dev/null
get() { jq -r --arg k "$1" '.[$k] // empty' "$state" 2>/dev/null; }
put() { local t; t=$(jq --arg k "$1" --arg v "$2" '.[$k]=$v' "$state" 2>/dev/null) && printf '%s\n' "$t" >"$state"; }

branch=$(git branch --show-current 2>/dev/null)
leaf=${branch##*/}
default_branch=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
default_branch=${default_branch#origin/}
is_default=false
case "$branch" in "" | main | master | develop | "$default_branch") is_default=true ;; esac

first_number() { grep -oE '(issues/|#)[0-9]+' | head -1 | grep -oE '[0-9]+'; }

# 1) 入力文で最初に出てきた Issue 番号（#246・…/issues/246）。セッションで最初のものを覚えておく
if [ -z "$(get prompt_issue)" ] && [ -n "$prompt" ]; then
  n=$(first_number <<<"$prompt")
  [ -n "$n" ] && put prompt_issue "$n"
fi

# 2) Spec Kit の spec のブランチ（<spec_dir>/<ブランチ名>/spec.md がある）なら、spec の冒頭の Issue 番号
spec_issue=""
is_spec=false
if [ -n "$leaf" ] && [ -d "$SPEC_DIR/$leaf" ]; then
  is_spec=true
  [ -f "$SPEC_DIR/$leaf/spec.md" ] && spec_issue=$(head -20 "$SPEC_DIR/$leaf/spec.md" | first_number)
fi

# 3) ブランチ名の番号（246-fix-x・fix/235-x・issue-12・GH-12）。spec の番号（012-feature）は使わない
branch_issue=""
if [ -n "$leaf" ] && ! $is_spec; then
  n=$(grep -oiE '^(issue[-_]?|gh[-_]?)?[0-9]+([-_]|$)' <<<"$leaf" | grep -oE '[0-9]+' | head -1)
  [ -n "$n" ] && branch_issue=$((10#$n))
fi

# 4) 今のブランチの PR（見つかるまで毎回調べる。ブランチが変わったら調べ直す）
if ! $is_default; then
  if [ "$(get pr_branch)" != "$branch" ] || [ -z "$(get pr)" ]; then
    pr_json=$(run_gh pr view "$branch" --json number,body 2>/dev/null)
    if [ -n "$pr_json" ]; then
      put pr "$(jq -r '.number' <<<"$pr_json")"
      put pr_branch "$branch"
      n=$(jq -r '.body // ""' <<<"$pr_json" | grep -oiE '(close[sd]?|fix(e[sd])?|resolve[sd]?|refs?) #[0-9]+' | head -1 | grep -oE '[0-9]+')
      put pr_issue "${n:-}"
    elif [ "$(get pr_branch)" != "$branch" ]; then
      put pr ""; put pr_issue ""; put pr_branch "$branch"
    fi
  fi
else
  put pr ""; put pr_issue ""; put pr_branch "$branch"
fi

# 番号を決める: PR 本文 → ブランチ名 → spec → 入力文
pr=$(get pr)
issue=$(get pr_issue)
[ -z "$issue" ] && issue=$branch_issue
[ -z "$issue" ] && issue=$spec_issue
[ -z "$issue" ] && issue=$(get prompt_issue)
[ -z "$issue" ] && [ -z "$pr" ] && exit 0

# Issue のタイトル（番号ごとに一度だけ取る）
issue_title=""
if [ -n "$issue" ] && [ "$FETCH_TITLE" != "false" ]; then
  if [ "$(get title_of)" != "$issue" ]; then
    t=$(run_gh issue view "$issue" --json title --jq .title 2>/dev/null)
    if [ -n "$t" ]; then put issue_title "$t"; put title_of "$issue"; fi
  fi
  [ "$(get title_of)" = "$issue" ] && issue_title=$(get issue_title)
fi

# 名前を組み立てる（空の項目は詰める）
title=$(jq -rn \
  --arg f "$FORMAT" \
  --arg i "${issue:+#$issue}" \
  --arg p "${pr:+PR#$pr}" \
  --arg t "$issue_title" \
  --arg n "$issue" \
  --arg m "$MAX_LENGTH" '
  $f | gsub("\\{issue\\}"; $i) | gsub("\\{pr\\}"; $p) | gsub("\\{title\\}"; $t)
     | gsub("\\{issue_number\\}"; $n)
     | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ")
     | .[0:($m | tonumber? // 80)]' 2>/dev/null)
[ -z "$title" ] && exit 0

[ "$title" = "$(get last_title)" ] && exit 0
put last_title "$title"
jq -n --arg t "$title" --arg e "$event" '{hookSpecificOutput: {hookEventName: $e, sessionTitle: $t}}'
exit 0
