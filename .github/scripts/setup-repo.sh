#!/usr/bin/env bash
set -euo pipefail

command -v gh >/dev/null 2>&1 || { echo "❌ gh CLI が必要です: https://cli.github.com/"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "❌ gh auth login を先に実行してください"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "❌ git が必要です"; exit 1; }

cd "$(git rev-parse --show-toplevel)"
base=$(git ls-remote origin refs/heads/main | cut -f1)
check_clean_main() {
  local changes
  changes=$(git status --porcelain --untracked-files=normal)
  if [[ -n "$changes" ]]; then
    echo "未コミットの変更や未追跡ファイルがあります。退避してから再実行してください。" >&2
    exit 1
  fi
  if [[ "$(git branch --show-current)" != main || "$(git rev-parse HEAD)" != "$base" ]]; then
    echo "origin/main と同じコミットの main で実行してください。" >&2
    exit 1
  fi
}

check_clean_main
branch=chore/setup-repo
if grep -Eq '\{\{(YEAR|AUTHOR|REPO)\}\}' LICENSE SECURITY.md; then
  local_branch=$(git branch --list "$branch")
  remote_branch=$(git ls-remote origin "refs/heads/$branch")
  if [[ -n "$local_branch" || -n "$remote_branch" ]]; then
    echo "$branch がすでにあります。既存のブランチと PR を確認してください。" >&2
    exit 1
  fi
elif [[ $? != 1 ]]; then
  exit 1
fi

REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner)
AUTHOR=$(gh api "repos/$REPO" --jq '.owner.login')
YEAR=$(date +%Y)
echo "$REPO の初期設定を開始します。"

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
  trap 'echo "任意の Secret scanning と Push protection を設定できませんでした。利用できる場合は Settings > Security で有効にしてください。" >&2' EXIT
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

replace_in_file() {
  if [[ "$OSTYPE" == "darwin"* ]]; then
    sed -i '' "$1" "$2"
  else
    sed -i "$1" "$2"
  fi
}

# GitHub の応答待ちに加わった変更もコミットしない。
check_clean_main
replace_in_file "s/{{YEAR}}/$YEAR/g" LICENSE
replace_in_file "s/{{AUTHOR}}/$AUTHOR/g" LICENSE
replace_in_file "s|{{REPO}}|$REPO|g" SECURITY.md

changes=$(git diff --name-only -- LICENSE SECURITY.md)
if [[ -n "$changes" ]]; then
  title="chore: ライセンスと脆弱性の報告先を設定する"
  git switch -c "$branch" "$base"
  git commit --only -m "$title" -- LICENSE SECURITY.md
  git push --no-follow-tags origin "HEAD:refs/heads/$branch"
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
