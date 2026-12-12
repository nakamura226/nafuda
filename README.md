# nafuda（名札）

Claude Code のセッションに、GitHub の Issue 番号と PR 番号の名札を付けるプラグインです。

**Before**（Claude Code の自動のタイトル）

![Before: タブの名前が「Speckit tasks.md T009」で、どの Issue の作業かわからない](docs/before.png)

**After**（nafuda）

![After: タブの名前が「#142 PR#145 CSV の書…」で、Issue 番号と PR 番号がわかる](docs/after.png)

セッションの一覧も、こう並びます。

```
#128 PR#131 ログイン画面のエラー表示を直す
#142 CSV の書き出しを追加する
#150 PR#155 ダークモードに対応する
```

自動のタイトル（「エラー表示の修正」など）だけでは、セッションを何本も並べるとどれがどの Issue かわからなくなります。nafuda は、ブランチ・PR・入力文から番号を見つけて、セッションの名前の先頭に付けます。

[English](#english)

## 入れ方

Claude Code で次の 2 行を実行します。

```
/plugin marketplace add nakamura226/nafuda
/plugin install nafuda@nafuda
```

次に開いたセッションから効きます（今のセッションで使うなら `/reload-plugins`）。

**必要なもの**: `bash`・`git`・[`jq`](https://jqlang.org/)。PR 番号と Issue のタイトルには、ログイン済みの [GitHub CLI（`gh`）](https://cli.github.com/) が要ります。`gh` がなくても、ブランチ名と入力文の番号は付きます。macOS・Linux で動きます（Windows は WSL で）。

## 番号の見つけ方

入力を送るたびと、セッションを開いた（再開した）ときに、次の順で探します。

| 順 | どこから | 例 |
| --- | --- | --- |
| 1 | 今のブランチの PR の本文 | `Closes #246`・`Fixes #246`・`Refs #246` |
| 2 | ブランチ名 | `246-fix-typo`・`fix/246-typo`・`issue-246`・`GH-246` |
| 3 | [Spec Kit](https://github.com/github/spec-kit) の spec の冒頭 20 行 | `specs/013-xxx/spec.md` の `issues/233` や `#233` |
| 4 | このセッションで最初に入力した `#番号` か Issue の URL | `#246 を直して` |

- **PR 番号**: 今のブランチの PR を `gh pr view` で調べます。PR を作ると、その次の入力で `PR#249` が付きます。
- **Spec Kit の spec のブランチ**（`specs/<ブランチ名>/` がある）では、ブランチ名の数字（`013`）は spec の番号なので Issue 番号として使いません。代わりに spec の冒頭から Issue 番号を取るので、worktree で新しいセッションを開いて `/speckit-implement` から始めても番号が付きます。
- **Issue のタイトル**: 番号ごとに 1 回だけ `gh issue view` で取ります。
- **番号が 1 つも見つからないとき**は何もしません。Claude Code の自動のタイトルのままです。

## 手で付けた名前

`/rename` やタブの鉛筆アイコンで付けた名前は、すぐには上書きしません。nafuda は、組み立てた名前が前回と違うとき（PR ができた、ブランチを切り替えたなど）にだけ名前を送ります。

## 設定

`/plugin` → nafuda → 設定から変えられます。環境変数でも変えられます（プラグインの設定が優先）。

| 設定 | 環境変数 | 既定 | 中身 |
| --- | --- | --- | --- |
| `format` | `NAFUDA_FORMAT` | `{issue} {pr} {title}` | 名前の形。`{issue}`（`#246`）・`{pr}`（`PR#249`）・`{title}`（Issue のタイトル）・`{issue_number}`（`246`）。空の項目は詰める |
| `max_length` | `NAFUDA_MAX_LENGTH` | `80` | これより長い名前は切る |
| `fetch_issue_title` | `NAFUDA_FETCH_ISSUE_TITLE` | `true` | `false` なら Issue のタイトルを取らない（番号だけ） |
| `spec_dir` | `NAFUDA_SPEC_DIR` | `specs` | Spec Kit の specs フォルダ |

例: `[128] ログイン画面のエラー表示を直す (PR#131)` にしたいときは、`format` を `[{issue_number}] {title} ({pr})` にします。

## 通信と記録

- 通信するのは `gh`（GitHub の API）だけです。PR がまだ見つからない間は入力のたびに 1 回、Issue のタイトルは番号ごとに 1 回です。どちらも 8 秒で打ち切ります。
- 入力文は、`#番号` を探すためだけに読みます。どこにも送らず、保存もしません。
- セッションごとに、見つけた番号と名前を `~/.claude/plugins/data/` の下（プラグインのデータの置き場）に小さな JSON で残します。30 日たったものは消します。
- どこで失敗しても、プロンプトの送信は止めません。

## 仕組み

Claude Code の `UserPromptSubmit` と `SessionStart` の hook が返す `hookSpecificOutput.sessionTitle`（`/rename` と同じ効果）を使っています。中身は 1 本のシェルスクリプト（[hooks/nafuda.sh](hooks/nafuda.sh)）です。

テスト: `bash tests/run.sh`（`gh` は偽物に差し替えるので通信しません）

---

## English

nafuda ("name tag") is a Claude Code plugin that puts the GitHub issue number and PR number at the start of each session's title, so the VS Code tabs and the session list read like `#128 PR#131 Fix the login error message`.

![Before: the tab reads "Speckit tasks.md T009"](docs/before.png)
![After: the tab reads "#142 PR#145 CSV の書…" with the issue and PR numbers](docs/after.png)

### Install

```
/plugin marketplace add nakamura226/nafuda
/plugin install nafuda@nafuda
```

Requires `bash`, `git` and `jq`. The PR number and the issue title need an authenticated `gh`. macOS and Linux (Windows via WSL).

### How it finds the number

On every prompt, and when a session starts or resumes, it looks in this order:

1. The body of the current branch's PR: `Closes #N`, `Fixes #N`, `Refs #N`
2. The branch name: `246-fix-typo`, `fix/246-typo`, `issue-246`, `GH-246`
3. For [Spec Kit](https://github.com/github/spec-kit) branches (`specs/<branch>/` exists): the first `#N` or `issues/N` in the first 20 lines of `spec.md`. The branch's own number (`013-…`) is the spec number and is not used.
4. The first `#N` or issue URL you typed in this session

If nothing is found, it does nothing and Claude Code's automatic title stays. A title you set with `/rename` is only replaced when the computed title changes (for example, when the PR is created).

### Settings

Set them in `/plugin` → nafuda, or with environment variables (plugin settings win).

| Setting | Env var | Default | |
| --- | --- | --- | --- |
| `format` | `NAFUDA_FORMAT` | `{issue} {pr} {title}` | Placeholders `{issue}` `{pr}` `{title}` `{issue_number}`; empty ones collapse |
| `max_length` | `NAFUDA_MAX_LENGTH` | `80` | Cut longer titles |
| `fetch_issue_title` | `NAFUDA_FETCH_ISSUE_TITLE` | `true` | `false` for numbers only |
| `spec_dir` | `NAFUDA_SPEC_DIR` | `specs` | Spec Kit specs folder |

### Network and data

Only `gh` talks to the network (GitHub API), with an 8-second timeout. Your prompt is read only to find `#N`; it is not sent or stored. A small JSON per session is kept in the plugin data folder and removed after 30 days. Failures never block your prompt.

## License

MIT
