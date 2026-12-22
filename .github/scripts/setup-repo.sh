#!/usr/bin/env bash
set -euo pipefail

command -v gh >/dev/null 2>&1 || { echo "❌ gh CLI が必要です: https://cli.github.com/"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "❌ gh auth login を先に実行してください"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "❌ git が必要です"; exit 1; }

# 対象を誤ると別のリポジトリの GitHub 設定を変えるため、スクリプトを置いたリポジトリ以外では停止する。
# ステージ、オブジェクト、ブランチの保存先が残っていても、別のリポジトリやこのリポジトリが壊れる。
if [[ -n "${GIT_DIR+x}${GIT_WORK_TREE+x}${GIT_COMMON_DIR+x}${GIT_INDEX_FILE+x}${GIT_OBJECT_DIRECTORY+x}${GIT_ALTERNATE_OBJECT_DIRECTORIES+x}${GIT_REFERENCE_BACKEND+x}" ]]; then
  echo "Git の環境変数が、別のリポジトリを指していることがあります。unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_REFERENCE_BACKEND を実行してから、再実行してください。" >&2
  exit 1
fi
# $(...) は末尾の改行を除くため、改行で終わる名前を x で保つ。
root=$(git rev-parse --show-toplevel && printf x)
root=${root%$'\nx'}
script_dir=$(dirname -- "$0" && printf x)
script_dir=${script_dir%$'\nx'}
# リンクで共有したディレクトリは、別のリポジトリにあっても同じ場所と判定されるため、2 階層上も照合する。
if [[ ! "$script_dir" -ef "$root/.github/scripts" || ! "$script_dir/../.." -ef "$root" ]]; then
  echo "このスクリプトは、対象のリポジトリの .github/scripts/ にありません。設定するリポジトリのルートで、bash .github/scripts/setup-repo.sh を実行してください。" >&2
  exit 1
fi
cd "$root"
repo_url=$(gh repo view --json url -q .url)
if [[ ! "$repo_url" =~ ^https://([[:alnum:].-]+(:[0-9]+)?)/([[:alnum:]_.-]+/[[:alnum:]_.-]+)$ ]]; then
  echo "gh の対象リポジトリの URL を確認できません。" >&2
  exit 1
fi
export GH_HOST=${BASH_REMATCH[1]}
REPO=${BASH_REMATCH[3]}

check_origin() {
  local fetch push url
  fetch=$(git remote get-url --all origin)
  push=$(git remote get-url --push --all origin)
  for url in "$fetch" "$push"; do
    url=${url%/}
    case "${url%.git}" in
      "$repo_url"|"git@$GH_HOST:$REPO"|"ssh://git@$GH_HOST/$REPO") ;;
      *)
        echo "origin の取得先と送信先を gh の対象と同じ GitHub リポジトリ 1 件にしてください。" >&2
        exit 1 ;;
    esac
  done
}

check_origin
base=$(git ls-remote origin refs/heads/main | cut -f1)
check_clean() {
  local changes
  changes=$(git status --porcelain --untracked-files=normal)
  if [[ -n "$changes" ]]; then
    echo "未コミットの変更や未追跡ファイルがあります。退避してから再実行してください。" >&2
    exit 1
  fi
  if [[ "$(git branch --show-current)" != "$1" || "$(git rev-parse HEAD)" != "$base" ]]; then
    echo "origin/main と同じコミットの $1 で実行してください。" >&2
    exit 1
  fi
}

check_clean main
AUTHOR=$(gh api "repos/$REPO" --jq '.owner.login')
YEAR=$(date +%Y)

# 作業中の編集が混ざらないよう、元のコミットから別の作業ツリーと index で置換する。
tmp=$(mktemp -d)
scanning_failed=0
finish() {
  rm -rf "$tmp"
  if (( scanning_failed )); then
    echo "任意の Secret scanning と Push protection を設定できませんでした。利用できる場合は Settings > Security で有効にしてください。" >&2
  fi
}
trap finish EXIT
expected=$(
  set -e
  export GIT_WORK_TREE="$tmp" GIT_INDEX_FILE="$tmp/index"
  git read-tree "$base"
  git show "$base:LICENSE" | sed "s/{{YEAR}}/$YEAR/g; s/{{AUTHOR}}/$AUTHOR/g" >"$tmp/LICENSE"
  git show "$base:SECURITY.md" | sed "s|https://github[.]com/{{REPO}}|$repo_url|g" >"$tmp/SECURITY.md"
  git add -- LICENSE SECURITY.md
  git write-tree
)

branch=chore/setup-repo
base_tree=$(git rev-parse "$base^{tree}")
if [[ "$expected" != "$base_tree" ]]; then
  local_branch=$(git branch --list "$branch")
  remote_branch=$(git ls-remote origin "refs/heads/$branch")
  if [[ -n "$local_branch" || -n "$remote_branch" ]]; then
    echo "$branch がすでにあります。既存のブランチと PR を確認してください。" >&2
    exit 1
  fi
fi

echo "$REPO の初期設定を開始します。"

if ! bash .github/scripts/install-pre-push.sh; then
  echo "この clone では pre-push の導入を確認できませんでした。README の手順を確認してください。GitHub の設定は続行します。" >&2
fi

failed=()
if ! gh repo edit "$REPO" \
  --enable-projects=false \
  --enable-discussions=false \
  --enable-wiki=false \
  --delete-branch-on-merge \
  --enable-auto-merge; then
  failed+=("リポジトリ設定 (Projects、Discussions、Wiki、ブランチ自動削除、Auto-merge)")
fi

if ! gh api --silent -X PUT "repos/$REPO/vulnerability-alerts"; then
  failed+=("Dependabot alerts")
fi

if ! gh api --silent -X PATCH "repos/$REPO" \
  --input - <<'SCANNING'; then
{
  "security_and_analysis": {
    "secret_scanning": { "status": "enabled" },
    "secret_scanning_push_protection": { "status": "enabled" }
  }
}
SCANNING
  scanning_failed=1
fi

if ! gh api --silent -X PUT "repos/$REPO/actions/permissions/workflow" \
  --input - <<'PERMS'; then
{
  "default_workflow_permissions": "read",
  "can_approve_pull_request_reviews": true
}
PERMS
  failed+=("Actions permissions")
fi

if ! gh api --silent -X PUT "repos/$REPO/branches/main/protection" \
  --input - <<'PROTECTION'; then
{
  "required_pull_request_reviews": {
    "required_approving_review_count": 0
  },
  "enforce_admins": false,
  "restrictions": null,
  "required_status_checks": {
    "strict": false,
    "contexts": ["check"]
  },
  "allow_force_pushes": false,
  "allow_deletions": false
}
PROTECTION
  failed+=("Branch protection (main)")
fi

if (( ${#failed[@]} )); then
  printf '必須項目「%s」の設定に失敗しました。\n' "${failed[@]}" >&2
  echo "エラーを確認して再実行してください。成功した設定はそのまま残ります。" >&2
  exit 1
fi

check_clean main
if [[ "$expected" != "$base_tree" ]]; then
  title="chore: ライセンスと脆弱性の報告先を設定する"
  git switch -c "$branch" "$base"
  check_clean "$branch"
  git read-tree -m -u "$base" "$expected"
  # ファイルを読み直すと、切り替え後の編集までコミットしてしまう。
  GIT_INDEX_FILE="$tmp/index" git commit -m "$title"
  commit=$(git rev-parse HEAD)
  if [[ "$(git show -s --format='%P %T' "$commit")" != "$base $expected" ]]; then
    echo "想定外の差分があるため push を中止しました。コミットを確認してください。" >&2
    exit 1
  fi
  check_origin
  git push --no-follow-tags origin "$commit:refs/heads/$branch"
  gh pr create --repo "$REPO" --base main --head "$branch" \
    --title "$title" \
    --body "テンプレートの著作権表示と脆弱性の報告先を $REPO に合わせます。"
  echo "PR を確認してマージし、main に戻って git pull --ff-only を実行してください。"
else
  echo "置換する差分がないため、コミットと push は行いません。"
fi

echo "必須の GitHub 設定が完了しました。"
echo "Settings > Security で Private vulnerability reporting を有効にしてください。"
echo "README の手順 3 で依存パッケージをインストールし、手順 4 で README.md と AGENTS.md を書き換えてください。"
