# repo-template

新規リポジトリの GitHub 設定と、ライセンスなどの初期設定用 PR の作成を自動化するテンプレートです。

## 使い方

### 1. テンプレートからリポジトリを作成

```bash
gh repo create my-new-project --template rymetry/repo-template --public --clone
cd my-new-project
```

### 2. セットアップスクリプトを実行

clone 直後の `main` で実行します。未コミットの変更、未追跡ファイル、または `origin/main` とのずれがある場合は、設定を変更する前に停止します。

`origin` の取得先と送信先は、`gh repo view` が示すリポジトリの HTTPS または SSH の URL をそれぞれ 1 件だけ指定してください。送信先を別に設定していなければ、取得先をそのまま使います。認証情報を含む HTTPS URL は使えません。

```bash
bash .github/scripts/setup-repo.sh
```

置換する箇所があれば、スクリプトが `chore/setup-repo` ブランチに `LICENSE` と `SECURITY.md` の変更だけをコミットして push し、`main` への PR を作ります。PR の差分と CI を確認してマージし、次のコマンドで手元の `main` を更新してください。

```bash
git switch main
git pull --ff-only
```

置換が必要で、手元か `origin` に `chore/setup-repo` がすでにある場合は、設定変更前に停止します。既存のブランチと PR を確認してください。

ブランチの切り替え時に作業中の変更が見つかった場合や、コミットに置換以外の差分が含まれる場合は、push せずに停止します。手元の変更とコミットは残るので、`git status` と `git log -1 -p` で確認してください。

置換済みの場合は GitHub の設定だけを行います。コミット、push、PR の作成は行いません。

| 設定 | 内容 |
|------|------|
| **LICENSE** | プレースホルダーを実際の年・名前に置換 |
| **SECURITY.md** | リポジトリ URL を自動設定 |
| **Branch protection** | main に PR 必須 + CI(`check`)の成功必須 + 管理者バイパス |
| **Auto-merge** | 有効化 |
| **Dependabot** | alerts のみ有効化 |
| **Secret scanning** | secret scanning と push protection を有効化（任意） |
| **Actions** | Workflow permissions を Read only に設定し、Actions による PR の承認を許可 |
| **不要機能** | Projects / Discussions / Wiki を OFF |
| **ブランチ自動削除** | マージ後に自動削除 |

必須の GitHub 設定に失敗すると、未設定の項目を表示し、ファイルを置換せずに終了コード 1 で停止します。成功した設定は残ります。権限やプランを確認し、修正後に再実行してください。任意の設定だけに失敗した場合は処理を続け、最後に手動で設定する方法を表示します。

### 3. 依存パッケージをインストールする

```bash
pnpm install
```

### 4. README と AGENTS.md を書き換える

- このファイルをプロジェクト固有の内容に置き換えてください。
- `AGENTS.md` にプロジェクト概要と、必須検証・追加検証のコマンドと実行条件を記載してください。

## AI エージェント

ルール・スキル・hook の正本を 1 か所に置き、各エージェントの設定はそれを参照するだけにしています。

| | ルール | スキル | hook |
|---|---|---|---|
| **正本** | `AGENTS.md` | `.agents/skills/` | `.agents/hooks/` |
| **Claude Code** | `CLAUDE.md` が `AGENTS.md` を取り込む | `.claude/skills/` のシンボリックリンク | `.claude/settings.json` |
| **Codex** | `AGENTS.md` を直接読む | `.agents/skills/` を直接読む | `.codex/hooks.json` |
| **Antigravity** | `AGENTS.md` を直接読む | `.agents/skills/` を直接読む | `.agents/hooks.json` |

- Codex の hook は、プロジェクトを信頼し、`/hooks` で各 hook を承認すると有効になります。
- コマンド実行前の hook には `jq` が必要です。導入前も所定の項目からコマンドを読み取れれば `brew install jq` などを実行できます。`git push` を含む場合、コマンドの項目が重複する場合、コマンドに Unicode エスケープがある場合は、`jq` を導入するまで実行を止めます。
- `main` を含む一括の強制 push も止めます。ブランチ名だけを指定した場合も、`remote.<name>.push` と `push.default` から宛先を確認します。`remote.<name>.mirror` による強制更新も検査します。ブランチ切り替え後の宛先が確定できない場合は、切り替えと push を別々に実行してください。エイリアス、変数展開、`cd` や `git -C` による移動先までは追わないため、GitHub のブランチ保護も使ってください。
- Antigravity はコマンド実行前だけ検査します。実行場所には `toolCall.args.Cwd` を使い、指定がなければ `cwd` を使います。
- Claude Code と Codex は終了時に、リポジトリ全体の追跡ファイルとステージを検査します。コンフリクトマーカーが残っている場合と検査に失敗した場合を区別し、再度の終了時は警告を表示します。作業範囲外の衝突は変更せず、未解決と報告してください。
- 別のエージェントをつなぐときは、そのエージェントの設定ファイルから `.agents/hooks/` のスクリプトを呼びます。終了コード 2 でブロックできるなら `pre-tool-use-policy.sh` を、標準出力の JSON で可否を受け取るなら `pre-tool-use-json-decision.sh` を使います。後者が読める入力は Antigravity の形(`toolCall.args.CommandLine`)だけで、形が違うとすべてのコマンドを拒否するため、スクリプトにその形を足し、`self-test.sh` にケースを足してください。
- `.claude/skills/` はシンボリックリンクです。Windows では、clone する前に Git の `core.symlinks` を有効にしてください(開発者モードか管理者権限が必要です)。無効のままだとリンクがテキストファイルになり、Claude Code がスキルを読めず、`sync-skills.sh` も失敗します。

### スキル

| スキル | 内容 | 出どころ |
|---|---|---|
| `unit-integration-tests` | 単体テスト・結合テストの書き方と、生き残りやすい変異の型 | このリポジトリ |
| `mutator` | 変異テストの導入・実行・結果の読み方 | [`@mizchi/mutator`](https://github.com/mizchi/mutator) の写し |
| `mutation-test-loop` | 生き残った変異をテストで埋める手順 | 同上 |

スキルを足すときは `.agents/skills/<名前>/SKILL.md` を作り、`.claude/skills/<名前>` に `../../.agents/skills/<名前>` へのシンボリックリンクを張ります。

### スキルの更新

`mutator` と `mutation-test-loop` は、パッケージに同梱されたスキルの写しです。

1. Dependabot が月次で `@mizchi/mutator` の更新 PR を出します。
2. `dependabot-auto-merge.yml` が、PR ブランチ上で写しとライセンスを直してコミットします。
3. スキル(エージェントへの指示)の差分を確認し、手動でマージします。この更新は、patch / minor でも自動マージの対象外です。
4. マージ後の `main` の CI が、写しとインストール済みパッケージのずれを検査します。

- 写しを直したコミットには、PR の CI の結果が付きません(ワークフローのトークンによる push は CI を起動しないため)。Dependabot の元のコミットでは写しの検査が失敗しますが、写しを直したコミットが続いていれば問題ありません。写しを直したコミットがなく `auto-merge` のジョブが失敗している場合は、ログのメッセージに従って直してください。
- ブランチ保護で CI を必須にしているため、チェックが付かないこの PR は通常の手順ではマージできません。管理者としてマージするか、手元で空のコミットを push して CI を起動してください。空のコミットのメッセージに `[dependabot skip]` を付けると、Dependabot はその PR のリベースを続けられます(付けないと、以後リベースしなくなります)。
- 写すスキルは `sync-skills.sh` の一覧で決めています。パッケージに一覧にないスキルが同梱されたとき、写しているスキルがパッケージから消えたとき、`.claude/skills/` のリンクが正しくないときは、同期も検査も失敗します。新しいスキルは中身を確認し、写すなら `skills_to_sync`、写さないなら `skills_to_skip` に足してください。
- 手元で直すときは `bash .github/scripts/sync-skills.sh` を実行します。

### JS / TS 以外のプロジェクトで外すもの

mutator は Node.js 24 以上と、Vitest・Jest・Bun のいずれかのテストが必要です。使わない場合は次を削除してください。

- `package.json`、`pnpm-lock.yaml`
- `.agents/skills/mutator/`、`.agents/skills/mutation-test-loop/` と、`.claude/skills/` の同名のリンク
- `.github/scripts/sync-skills.sh`
- `.github/dependabot.yml` の npm の設定
- `.github/workflows/ci.yml` の pnpm 以降の手順(`check` というジョブ名は、ブランチ保護の必須チェックなので変えない)
- `.github/workflows/dependabot-auto-merge.yml` の写しを直す 5 つの手順と、承認・マージの条件のうち `@mizchi/mutator` の部分
- `AGENTS.md` のコマンド例にある `Mutation` の行（ほかに追加検証がなければ「追加検証」の見出しと表も削除）

## 含まれるファイル

```
AGENTS.md                              # AI エージェント共通のルール(正本)
CLAUDE.md                              # Claude Code 用に AGENTS.md を取り込む
.agents/
  skills/                              # スキルの正本
    unit-integration-tests/
    mutator/                           # @mizchi/mutator の写し
    mutation-test-loop/                # 同上
  hooks/
    pre-tool-use-policy.sh             # main への force push をブロック
    stop-verify.sh                     # コンフリクトマーカー検出
    pre-tool-use-json-decision.sh      # 判定結果を JSON で返す(Antigravity が使う)
    self-test.sh                       # hook の動作・設定と自前スキルの参照を検査
  hooks.json                           # Antigravity の hook 設定
.claude/
  settings.json                        # Claude Code の hook 設定
  skills/                              # .agents/skills/ へのシンボリックリンク
.codex/
  hooks.json                           # Codex の hook 設定
.github/
  workflows/
    ci.yml                             # セットアップと hook の自己検査、スキルの写しの検査
    dependabot-auto-merge.yml          # Dependabot patch/minor 自動マージ、スキルの写し直し
  dependabot.yml                       # Actions と npm の更新
  ISSUE_TEMPLATE/
    bug_report.yml                     # バグ報告テンプレート
    feature_request.yml                # 機能リクエストテンプレート
    config.yml                         # blank issue 許可
  PULL_REQUEST_TEMPLATE.md             # PR テンプレート
  scripts/
    setup-repo.sh                      # GitHub 設定と初期設定用 PR の作成
    test-setup-repo.sh                 # 一時リポジトリを使ったセットアップの自己検査
    sync-skills.sh                     # パッケージ同梱のスキルを写す
package.json                           # mutator(変異テスト)
pnpm-lock.yaml
LICENSE                                # MIT License(英語 + 日本語)
CODE_OF_CONDUCT.md                     # Contributor Covenant(日本語)
SECURITY.md                            # 脆弱性報告ポリシー
CONTRIBUTING.md                        # コントリビューションガイド
.gitignore                             # 基本的な除外ルール
```

## ライセンス

[MIT License](./LICENSE)
