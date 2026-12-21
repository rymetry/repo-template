#!/usr/bin/env bash
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/setup-repo.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_ALLOW_PROTOCOL=file
export events="$tmp/events"

cat >"$tmp/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "auth status") exit 0 ;;
  "repo view "*) echo owner/project; exit 0 ;;
  "api repos/owner/project --jq .owner.login") echo owner; exit 0 ;;
  "repo edit owner/project "*) setting=repository ;;
  "api "*"/vulnerability-alerts"*) setting=alerts ;;
  "api "*"-X PATCH repos/owner/project "*) setting=scanning ;;
  "api "*"/actions/permissions/workflow"*) setting=actions ;;
  "api "*"/branches/main/protection"*) setting=protection ;;
  "pr create "*) setting=pr ;;
  *) echo "想定外の gh 呼び出し: $*" >&2; exit 2 ;;
esac
if [[ "$fail" == concurrent && "$setting" == protection ]]; then
  echo changed >>LICENSE
fi
echo "$*" >>"$events"
[[ "$fail" != all && "$fail" != "$setting" ]]
STUB
chmod +x "$tmp/gh"

failures=0
check() {
  if ! "$@"; then
    echo "FAIL $scenario: $*" >&2
    failures=$((failures + 1))
  fi
}

for scenario in staged staged_again unstaged untracked ahead other_branch local_branch remote_branch concurrent success unchanged repository alerts actions protection scanning all; do
  cd "$tmp"
  git init -q -b main "$scenario"
  cd "$scenario"
  git config user.name Tester
  git config user.email test@example.org
  echo '{{YEAR}} {{AUTHOR}}' >LICENSE
  echo 'https://github.com/{{REPO}}/security' >SECURITY.md
  echo original >other
  case "$scenario" in
    staged_again|unchanged)
      echo '2020 owner' >LICENSE
      echo 'https://github.com/owner/project/security' >SECURITY.md ;;
  esac
  git add LICENSE SECURITY.md other
  git commit -qm initial
  git clone -q --bare . "$tmp/$scenario.git"
  git remote add origin "$tmp/$scenario.git"
  git fetch -q origin
  git branch -q -u origin/main
  printf '%s\n' '#!/bin/sh' 'echo push >>"$events"' >.git/hooks/pre-push
  chmod +x .git/hooks/pre-push

  export fail=none
  case "$scenario" in
    staged|staged_again) echo changed >other; git add other ;;
    unstaged) echo changed >>LICENSE ;;
    untracked) echo new >new ;;
    ahead) echo changed >other; git commit -qam local ;;
    other_branch) git switch -qc feature ;;
    local_branch|unchanged) git branch chore/setup-repo ;;
    remote_branch) git --git-dir="$tmp/$scenario.git" branch chore/setup-repo ;;
    concurrent|repository|alerts|actions|protection|scanning|all) fail="$scenario" ;;
  esac
  before=$(git status --porcelain --branch)
  head=$(git rev-parse HEAD)
  : >"$events"
  status=0
  bash "$script" >"$tmp/log" 2>&1 || status=$?

  case "$scenario" in
    success|scanning)
      check test "$status" = 0
      check test "$(git ls-remote origin refs/heads/main | cut -f1)" = "$head"
      branch=$(git branch --show-current)
      check test "$branch" != main
      check test "$(git ls-remote origin "refs/heads/$branch" | cut -f1)" = "$(git rev-parse HEAD)"
      check test "$(git rev-parse HEAD^)" = "$head"
      check test "$(git diff --name-only "$head" HEAD)" = $'LICENSE\nSECURITY.md'
      check test "$(git show HEAD:LICENSE)" = "$(date +%Y) owner"
      check test "$(git show HEAD:SECURITY.md)" = 'https://github.com/owner/project/security'
      check grep -q '^pr create .*--base main' "$events"
      check grep -q "^pr create .*--head $branch" "$events"
      if [[ "$scenario" == scanning ]]; then
        check grep -q '任意.*Secret scanning.*Push protection' "$tmp/log"
      fi
      ;;
    concurrent)
      check test "$status" = 1
      check grep -q '未コミット' "$tmp/log"
      check test "$(cat LICENSE)" = $'{{YEAR}} {{AUTHOR}}\nchanged'
      check test "$(git rev-parse HEAD)" = "$head"
      check test "$(grep -Ec '^(push|pr create )' "$events")" = 0
      ;;
    *)
      check test "$(git rev-parse HEAD)" = "$head"
      check test "$(git status --porcelain --branch)" = "$before"
      check test "$(grep -Ec '^(push|pr create )' "$events")" = 0
      case "$scenario" in
        unchanged)
          check test "$status" = 0
          check grep -q '/vulnerability-alerts' "$events" ;;
        repository|alerts|actions|protection|all)
          check test "$status" = 1
          check grep -q '必須' "$tmp/log"
          check grep -q '再実行' "$tmp/log"
          check test "$(grep -c 'Setup complete!' "$tmp/log")" = 0
          if [[ "$scenario" == all ]]; then
            for item in 'Branch protection' 'リポジトリ設定' 'Dependabot alerts' 'Actions permissions'; do
              check grep -q "必須.*$item" "$tmp/log"
            done
            check grep -q '任意.*Secret scanning.*Push protection' "$tmp/log"
          fi ;;
        *)
          check test "$status" = 1
          check test ! -s "$events"
          case "$scenario" in
            local_branch|remote_branch) check grep -q 'chore/setup-repo' "$tmp/log" ;;
            ahead|other_branch) check grep -q 'main' "$tmp/log" ;;
            *) check grep -q '未コミット' "$tmp/log" ;;
          esac ;;
      esac
      ;;
  esac
done

if (( failures )); then
  echo "$failures 件の検査が失敗しました" >&2
  exit 1
fi
echo 'setup-repo.sh の自己検査に成功しました'
