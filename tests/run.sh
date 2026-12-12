#!/bin/bash
# nafuda.sh のテスト。gh は偽物（tests/fake-gh）に差し替え、通信しない。
# 使い方: bash tests/run.sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
script="$root/hooks/nafuda.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 偽の gh: FAKE_PRS（"ブランチ=番号=本文" を ; 区切り）と FAKE_ISSUES（"番号=タイトル" を ; 区切り）から答える
mkdir -p "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/bin/bash
case "$1 $2" in
  "pr view")
    IFS=';' read -ra prs <<<"${FAKE_PRS:-}"
    for p in "${prs[@]}"; do
      b=${p%%=*}; rest=${p#*=}; n=${rest%%=*}; body=${rest#*=}
      [ "$b" = "$3" ] && { jq -n --argjson n "$n" --arg b "$body" '{number:$n, body:$b}'; exit 0; }
    done
    echo "no pull requests found for branch \"$3\"" >&2; exit 1 ;;
  "issue view")
    IFS=';' read -ra issues <<<"${FAKE_ISSUES:-}"
    for i in "${issues[@]}"; do
      [ "${i%%=*}" = "$3" ] && { echo "${i#*=}"; exit 0; }
    done
    exit 1 ;;
esac
exit 1
EOF
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"
export CLAUDE_PLUGIN_DATA="$work/data"

repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
mkdir -p "$repo/specs/013-csv-export" "$repo/specs/002-no-issue"
printf '# spec\n\n**Input**: User description: "issues/233"\n' >"$repo/specs/013-csv-export/spec.md"
printf '# spec\n\nno number here\n' >"$repo/specs/002-no-issue/spec.md"

pass=0 fail=0
# check <名前> <期待する名前（空なら何も出ないこと）> <イベント> <session_id> <入力文>
check() {
  local name=$1 want=$2 event=$3 sid=$4 prompt=$5 out got
  out=$(jq -n --arg s "$sid" --arg p "$prompt" --arg c "$repo" --arg e "$event" \
    '{session_id:$s, prompt:$p, cwd:$c, hook_event_name:$e}' | bash "$script")
  got=$(jq -r '.hookSpecificOutput.sessionTitle // empty' <<<"$out" 2>/dev/null)
  if [ "$got" = "$want" ]; then pass=$((pass + 1)); echo "ok   $name"
  else fail=$((fail + 1)); echo "FAIL $name"; echo "     want: [$want]"; echo "     got:  [$got] (raw: $out)"; fi
  if [ -n "$want" ] && [ "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$out")" != "$event" ]; then
    fail=$((fail + 1)); echo "FAIL $name: hookEventName"
  fi
}
sw() { git -C "$repo" switch -q -c "$1" 2>/dev/null || git -C "$repo" switch -q "$1"; }

export FAKE_ISSUES="246=Fix login error;230=Dark mode;233=Add CSV export;99=From prompt"
export FAKE_PRS="246-fix-login-error=249=Closes #246;012-dark-mode=247=Closes #230"

sw main
check "main・番号なし → 何もしない" "" UserPromptSubmit s1 "hello"
check "main・入力文に #99 → 入力文の番号" "#99 From prompt" UserPromptSubmit s1 "work on #99"
check "同じ名前は 2 回目は出さない" "" UserPromptSubmit s1 "next"

sw 246-fix-login-error
check "ブランチ名＋PR → #246 PR#249" "#246 PR#249 Fix login error" UserPromptSubmit s2 "go"

sw 012-dark-mode
check "spec でないゼロ始まりのブランチでも PR 本文の Closes を優先" "#230 PR#247 Dark mode" UserPromptSubmit s3 "go"

sw 013-csv-export
check "spec ブランチ・PR なし・SessionStart → spec の番号" "#233 Add CSV export" SessionStart s4 ""
check "続けて /speckit-implement → 変わらないので出さない" "" UserPromptSubmit s4 "/speckit-implement"
export FAKE_PRS="$FAKE_PRS;013-csv-export=260=Closes #233"
check "PR ができたら次の入力で PR 番号が付く" "#233 PR#260 Add CSV export" UserPromptSubmit s4 "next"

sw 002-no-issue
check "spec に番号がなく 002 は spec の番号 → 何もしない" "" UserPromptSubmit s5 "go"

sw fix/77-typo
check "fix/77-xxx → #77（タイトル取れず）" "#77" UserPromptSubmit s6 "go"

sw issue-246
check "issue-246 → #246" "#246 Fix login error" UserPromptSubmit s7 "go"

sw 246-fix-login-error
NAFUDA_FORMAT='[{issue_number}] {title} ({pr})' check "書式の変更" "[246] Fix login error (PR#249)" UserPromptSubmit s8 "go"
NAFUDA_FETCH_ISSUE_TITLE=false check "タイトルを取らない" "#246 PR#249" UserPromptSubmit s9 "go"
NAFUDA_MAX_LENGTH=10 check "最大の文字数" "#246 PR#24" UserPromptSubmit s10 "go"
CLAUDE_PLUGIN_OPTION_FORMAT='{pr}' NAFUDA_FORMAT='{issue}' check "userConfig が環境変数より優先" "PR#249" UserPromptSubmit s11 "go"

check "不正な session_id → 何もしない" "" UserPromptSubmit "../x" "go"
out=$(echo 'not json' | bash "$script"; echo "exit=$?")
[ "$out" = "exit=0" ] && { pass=$((pass + 1)); echo "ok   壊れた入力でも exit 0・出力なし"; } || { fail=$((fail + 1)); echo "FAIL 壊れた入力: $out"; }
out=$(jq -n '{session_id:"s12", prompt:"#1", cwd:"/"}' | bash "$script"; echo "exit=$?")
[ "$out" = "exit=0" ] && { pass=$((pass + 1)); echo "ok   git の外では何もしない"; } || { fail=$((fail + 1)); echo "FAIL git の外: $out"; }

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
