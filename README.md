# repo-template

新規リポジトリの GitHub 設定と、ライセンスなどの初期設定用 PR の作成を自動化するテンプレートです。

## 使い方

### 1. テンプレートからリポジトリを作成

```bash
gh repo create my-new-project --template rymetry/repo-template --public --clone
cd my-new-project
```

無料プランで非公開にする場合も、公開で作成してください。ブランチ保護を使えないと、手順 2 が途中で止まります。手順 2 で作られる PR をマージしてから非公開に変え、プロジェクトのコードや情報はそのあとに追加します。非公開にすると[ブランチ保護は使えない](https://docs.github.com/ja/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches)ので、`main` への直接 push を防ぐのは clone ごとの hook だけになります。CI の成功もマージの条件ではなくなり、Dependabot の PR は CI の結果を待たずに自動でマージされることがあります。避ける場合は `.github/workflows/dependabot-auto-merge.yml` を削除してください。

### 2. セットアップスクリプトを実行

clone 直後の `main` で実行します。未コミットの変更、未追跡ファイル、または `origin/main` とのずれがある場合は、設定を変更する前に停止します。

`origin` の取得先と送信先は、`gh repo view` が示すリポジトリの HTTPS または SSH の URL をそれぞれ 1 件だけ指定してください。送信先を別に設定していなければ、取得先をそのまま使います。認証情報を含む HTTPS URL は使えません。

```bash
bash .github/scripts/setup-repo.sh
```

この clone に [main への直接 push を防ぐ hook](#main-への直接-push-を防ぐ) を導入します。既存の hook や設定と競合した場合は、未導入の理由を表示して GitHub の設定を続けます。

設定するのは、スクリプトを置いたリポジトリだけです。`GIT_DIR` や `GIT_INDEX_FILE` のように、Git の参照先を変える環境変数が設定されたシェルや、別のリポジトリのフォルダーから実行すると、何も変更せずに停止します。

置換する箇所があれば、スクリプトが `chore/setup-repo` ブランチに `LICENSE` と `SECURITY.md` の変更だけをコミットして push し、`main` への PR を作ります。PR の差分と CI を確認してマージし、次のコマンドで手元の `main` を更新してください。

```bash
git switch main
git pull --ff-only
```

置換が必要で、手元か `origin` に `chore/setup-repo` がすでにある場合は、設定変更前に停止します。既存のブランチと PR を確認してください。

ブランチの切り替え時に作業中の変更が見つかった場合や、コミットに置換以外の差分が含まれる場合は、push せずに停止します。手元の変更とコミットは残るので、`git status` と `git log -1 -p` で確認してください。

置換済みの場合も hook の導入と GitHub の設定を行います。コミット、push、PR の作成は行いません。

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

スタンドアロン版（単体の実行ファイル）の pnpm 10.22.0 以前と Corepack 0.34.4 以前は、`package.json` で指定した pnpm 12 に切り替えられず失敗します。その場合は、[公式の手順](https://pnpm.io/installation)で pnpm か Corepack を更新してから実行してください。

`@mizchi/mutator` のスキルの承認を待っているという案内が出ても、`pnpm approve` で承認しないでください。このリポジトリはスキルを[写しで管理](#スキルの更新)しているため、承認すると同じスキルが二重になります。

### 4. README と AGENTS.md を書き換える

- このファイルをプロジェクト固有の内容に置き換えてください。「[main への直接 push を防ぐ](#main-への直接-push-を防ぐ)」の節は、導入スクリプトの案内が参照するので残してください。
- `AGENTS.md` にプロジェクト概要と、必須検証・追加検証のコマンドと実行条件を記載してください。

## main への直接 push を防ぐ

### clone ごとに導入する

初回の `setup-repo.sh` で導入済みなら、確認だけで済みます。別の環境で clone したときや既存のリポジトリに取り込んだときは、ルートで次の両方を実行してください。GitHub の設定は変わりません。

```bash
bash .github/scripts/install-pre-push.sh
bash .github/scripts/install-pre-push.sh --check
```

`pre-push: 有効` と表示されれば、Git が参照する場所に正本と同じ内容の実行可能なファイルがあります。`--check` は確認だけを行います。未導入や競合の場合は理由を表示し、終了コード 1 を返します。

確認の対象は、スクリプトを置いたリポジトリだけです。`有効` の表示に、そのパスも出ます。`GIT_DIR`、`GIT_WORK_TREE`、`GIT_COMMON_DIR` が残るシェルでは、Git が別のリポジトリの hook を使うことがあります。`unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR` を実行してから、`git rev-parse --git-path hooks/pre-push` で参照先を確認してください。

正本は [`.agents/hooks/pre-push`](.agents/hooks/pre-push) です。Git の hooks ディレクトリにコピーするので、正本がない古いブランチや、同じディレクトリを共有する別の worktree でも動きます。ブランチや worktree ごとに `core.hooksPath` を変えている場合は、この限りではありません。それぞれの環境で `git rev-parse --git-path hooks` の出力を確認してください。再実行しても同じコピーがあれば何も変更しません。正本を更新したときはコピーとの差分を確認し、以前のコピーを退避してから再実行してください。

### 改行が CRLF のまま残ったとき

`core.autocrlf=true` で作った以前の clone を更新しても、内容が変わらないスクリプトは CRLF のまま残り、実行できません。新しく clone してください。コミットしていない変更や push していないブランチを移し終えるまで、元の clone は残してください。

1. 元の clone に独自の `pre-push` やローカルの `core.hooksPath` がないか確認します。どちらも自動では引き継がれません。
2. 必要な設定を移し、新しい clone にある LF の正本を導入します。独自の処理があれば、[既存の hook と競合したとき](#既存の-hook-と競合したとき) の手順で正本と統合します。
3. テスト用のリモートで `main` への更新が拒否されることを確認します。独自の拒否条件があれば、該当する push も別に試してください。

### 既存の hook と競合したとき

既存の `pre-push` や `core.hooksPath` は上書きしません。自動で連結すると、先に動く hook が標準入力を読み切り、後続の hook が更新先を確認できないためです。

1. `git config --show-origin --get core.hooksPath` で設定元を確認します。未設定なら `git rev-parse --git-path hooks/pre-push` で配置先を確認します。
2. 配置先をこのリポジトリだけが使い、`pre-push` もなければ、正本を `pre-push` としてコピーし、実行権限を付けます。
3. 既存の `pre-push` がある場合や、配置先を複数のリポジトリで共有する場合は、次の「統合の例」のように、両方の処理に同じ引数と標準入力の全行を渡します。グローバルやシステムの設定で指定した場所は、ほかのリポジトリも使います。正本を直接置くと、それらの push にも制限が及びます。
4. 独自の設定や手動で統合した hook は、`--check` では未導入と表示されます。テスト用のリモートで、既存の処理が動き、対象のリポジトリで `main` への更新が拒否されることを確認してください。共有する場所なら、ほかのリポジトリの push が変わらないことも確認します。

#### 統合の例

husky や lefthook のような hook の管理ツールを使う場合は、下の手順を使わず、ツールの設定から正本を呼び出してください。ツールが hook を作り直すと、保護が外れるためです。導入したあとにツールを足した場合も同じです。

- **husky**：`.husky/pre-push` の先頭に `.agents/hooks/pre-push "$@"` と書きます。標準入力を読む処理がほかにあれば、代わりに、手順 2 の例の 2 行目以降を先頭に書き、`_guard_hook=` の行を `_guard_hook=.agents/hooks/pre-push` に替えます。
- **lefthook**：`scripts` に、正本を呼び出すスクリプトを `use_stdin: true` で登録します。`commands` は、変わるファイルがない push では実行されません。

どちらも、ツールの設定がない古いブランチや、husky を実行していない worktree では動きません。

ツールを使わない場合は、手順 1 を対象の clone ごとに、手順 2 を配置先ごとに 1 回行います。既存の hook の名前と場所は変えません。名前や場所によって動作が変わる hook があるためです。

1. 対象のリポジトリのルートで、正本を `.git` の直下にコピーします。`.git/hooks` は、リンクでほかのリポジトリと共有していることや、存在しないことがあるため使いません。正本は、このコピーがあるリポジトリとその worktree でだけ動きます。正本を更新したときも、clone ごとにコピーし直してください。

   ```bash
   install -m 755 .agents/hooks/pre-push "$(git rev-parse --git-common-dir)/pre-push.project"
   ```

2. 配置先の `pre-push` に、次の処理を足します。

   - **実行権限のある `pre-push` がある場合**：1 行目（`#!`）の直後に、2 行目以降を足します。`sh`、`bash`、`zsh` のスクリプトでなければ、既存の処理の前に同じことを行うよう、その言語で書きます。正本が拒否した push では、既存の処理は動きません。
   - **ない場合**：次の内容で作り、実行権限を付けます。実行権限のない `pre-push` は、Git が使っていないファイルです。権限を付けると中の処理も動き出すため、別の名前で残してから作ります。

   ```sh
   #!/bin/sh
   # 正本が標準入力を読み切るため、保存して、この下の既存の処理にも渡す。
   # 変数はこの下の処理にも見えるため、重ならない名前にする。
   case "${0##*/}" in pre-push*)
     _guard_hook=$(git rev-parse --git-common-dir)/pre-push.project || exit 1
     if [ -e "$_guard_hook" ]; then
       _guard_updates=$(mktemp) && cat >|"$_guard_updates" || exit 1
       "$_guard_hook" "$@" <"$_guard_updates" || { rm -f "$_guard_updates"; exit 1; }
       exec <"$_guard_updates"
       rm -f "$_guard_updates"
     fi ;;
   esac
   ```

### 保護の範囲と緊急対応

人とエージェントのどちらが実行しても、[Git の pre-push](https://git-scm.com/docs/githooks#_pre_push) は送信先ごとに次の判定を行います。

- 送信先の `remote.<name>.mirror` が有効なら、更新行がなくても拒否します。
- 更新先に `refs/heads/main` があれば、通常更新、強制更新、削除を含めてその送信先への push 全体を拒否します。作業ブランチに push して PR を作成してください。ミラー設定が無効または未設定なら、作業ブランチやタグだけの送信は `refs/tags/main` も含めて許可します。

複数のリモートに送信するときは、別のリモートで完了した更新を取り消せません。

従来のコマンド実行前の検査より、次の点で保護範囲が狭くなります。エージェントによる明示的なミラー送信と `git push --no-verify` の使用は原則禁止です。

- 明示的な `git push --mirror` では、リモートにしかない `main` の暗黙の削除を Git が hook に通知しないことがあります。ミラー設定も無効または未設定なら、この削除は検出できません。
- `git push --no-verify` では Git が hook を呼び出さないため、`main` への強制更新も止まりません。`git -c core.hooksPath=<別の場所> push` のように、実行時に参照先を変えた場合も同じです。
- 導入していない clone では、この hook は動きません。clone ごとに導入してください。

ローカルの hook は導入した環境で Git が呼び出した場合にだけ動きます。GitHub のブランチ保護も併用してください。緊急対応時は管理者が GitHub 側の例外を利用できます。管理者が手元で push するときもこの hook は動くため、緊急対応に限り `--no-verify` を付けてください。

## AI エージェント

ルール・スキル・hook の正本を 1 か所に置き、各エージェントの設定はそれを参照するだけにしています。

| | ルール | スキル | hook |
|---|---|---|---|
| **正本** | `AGENTS.md` | `.agents/skills/` | `.agents/hooks/` |
| **Claude Code** | `CLAUDE.md` が `AGENTS.md` を取り込む | `.claude/skills/` のシンボリックリンク | `.claude/settings.json` |
| **Codex** | `AGENTS.md` を直接読む | `.agents/skills/` を直接読む | `.codex/hooks.json` |
| **Antigravity** | `AGENTS.md` を直接読む | `.agents/skills/` を直接読む | 専用の設定なし |

- Codex の hook は、プロジェクトを信頼し、`/hooks` で各 hook を承認すると有効になります。hook の設定が変わったときは、[承認し直すまで動きません](https://developers.openai.com/codex/hooks#review-and-trust-hooks)。
- Claude Code と Codex は終了時に、セッションの作業フォルダーがあるリポジトリ全体の追跡ファイルとステージを検査します。ワークツリーなら、そのワークツリーが対象です。コンフリクトマーカーが残っている場合と検査に失敗した場合を区別し、再度の終了時は警告を表示します。作業範囲外の衝突は変更せず、未解決と報告してください。
- 作業フォルダーと、再度の終了かどうかの判定には `jq` を使います。`jq` がない環境では、hook の起動場所を検査し、コンフリクトマーカーがなくても終了のたびに警告を表示します。終了は止めません。Git の `pre-push` には不要です。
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

1. Dependabot が週次で `@mizchi/mutator` を調べ、新しい版の更新 PR を出します。公開から 3 日未満の版は、[Dependabot の既定の待機期間](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference#cooldown-)により対象になりません。
2. スキルかライセンスに変更があれば、`dependabot-auto-merge.yml` が PR ブランチ上で写しを直してコミットします。
3. スキル(エージェントへの指示)の差分を確認します。
4. 写しを直したコミットがあれば、PR の **Approve workflows to run** を押して CI を動かします。CI の `check` が、写しとインストール済みパッケージのずれを検査します。
5. 最新のコミットで `check` が成功したら、手動でマージします。この更新は、patch / minor でも自動マージの対象外です。

- 写しを直したコミットの CI は、[承認するまで動きません](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow#triggering-a-workflow-from-a-workflow)。ワークフローのトークンで push するためです。
- Dependabot の元のコミットでは写しの検査が失敗しますが、写しを直したコミットが続いていれば問題ありません。写しを直したコミットがなく `auto-merge` のジョブが失敗している場合は、ログのメッセージに従って直してください。
- 写すスキルは `sync-skills.sh` の一覧で決めています。パッケージに一覧にないスキルが同梱されたとき、写しているスキルがパッケージから消えたとき、`.claude/skills/` のリンクが正しくないときは、同期も検査も失敗します。新しいスキルは中身を確認し、写すなら `skills_to_sync`、写さないなら `skills_to_skip` に足してください。
- 手元で直すときは `bash .github/scripts/sync-skills.sh` を実行します。Dependabot の PR ブランチに push する場合は、コミットメッセージに `[dependabot skip]` を付けてください。付けないと、Dependabot はその PR をリベースしなくなります。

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
    pre-push                           # main への直接 push と設定によるミラー送信を拒否
    stop-verify.sh                     # コンフリクトマーカー検出
    self-test.sh                       # hook の動作・設定と自前スキルの参照を検査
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
    install-pre-push.sh                # Git の pre-push の導入と確認
    test-pre-push.sh                   # 一時リポジトリで導入と push の可否を検査
    setup-repo.sh                      # hook の導入、GitHub 設定と初期設定用 PR の作成
    test-setup-repo.sh                 # 一時リポジトリを使ったセットアップの自己検査
    sync-skills.sh                     # パッケージ同梱のスキルを写す
package.json                           # mutator(変異テスト)
pnpm-lock.yaml
LICENSE                                # MIT License(英語 + 日本語)
CODE_OF_CONDUCT.md                     # Contributor Covenant(日本語)
SECURITY.md                            # 脆弱性報告ポリシー
CONTRIBUTING.md                        # コントリビューションガイド
.gitattributes                         # スクリプトの改行を LF に固定
.gitignore                             # 基本的な除外ルール
```

## ライセンス

[MIT License](./LICENSE)
