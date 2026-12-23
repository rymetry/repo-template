#!/usr/bin/env bash
set -euo pipefail

# 利用者の CDPATH や除外設定で、検査の結果を変えない。
unset CDPATH
root="$(cd "$(dirname "$0")/../.." && pwd)"
script=.github/scripts/setup-repo.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export XDG_CONFIG_HOME="$tmp/config"
# 呼び出し元の Git の環境変数を引き継ぐと、外部のリポジトリを変更することがある。
unset ${!GIT_@}
export PATH="$tmp:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_ALLOW_PROTOCOL=file
export events="$tmp/events"

# URL の検査には実際の origin を使い、通信時だけローカルの bare に転送する。
mkdir "$tmp/bin"
cat >"$tmp/bin/git" <<'STUB'
#!/usr/bin/env bash
export PATH=${PATH#*:}
if [[ "$1" == commit && "$fail" == before_commit ]]; then
  echo changed >>LICENSE
fi
if [[ "$1" == push ]]; then echo push >>"$events"; fi
case "$1" in
  ls-remote|push)
    exec git -c "url.$remote/.insteadOf=https://github.com/owner/" \
      -c "url.$remote/.insteadOf=git@github.local:owner/" \
      -c "url.$remote/.insteadOf=ssh://git@github.local/owner/" "$@" ;;
  *) exec git "$@" ;;
esac
STUB
cat >"$tmp/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "auth status") exit 0 ;;
  "repo view "*)
    case "$*" in
      *"--json url"*) echo "$fixture_url" ;;
      *"--json nameWithOwner"*) echo "${fixture_url#https://*/}" ;;
      *) exit 2 ;;
    esac
    exit 0 ;;
  "api repos/owner/project --jq .owner.login") echo owner; exit 0 ;;
  "repo edit owner/project "*)
    setting=repository
    echo "target https://$GH_HOST/$3" >>"$events" ;;
  "api "*"/vulnerability-alerts"*) setting=alerts ;;
  "api "*"-X PATCH repos/owner/project "*) setting=scanning ;;
  "api "*"/actions/permissions/workflow"*) setting=actions ;;
  "api "*"/branches/main/protection"*) setting=protection ;;
  "pr create "*)
    echo "$*" >>"$events"
    while (( $# )); do
      case "$1" in
        --base|--head) printf '%s %q\n' "$1" "$2" >>"$events" ;;
      esac
      shift
    done
    exit 0 ;;
  *) echo "想定外の gh 呼び出し: $*" >&2; exit 2 ;;
esac
if [[ "$fail" == concurrent && "$setting" == protection ]]; then
  echo changed >>LICENSE
fi
echo "$*" >>"$events"
[[ "$fail" != all && "$fail" != "$setting" ]]
STUB
chmod +x "$tmp/gh" "$tmp/bin/git"

# 作業ツリーと .git の中身。対象にしてはいけない別のリポジトリがあれば、それも含める。
# index は確認するだけで、対象の objects は停止するまでの計算で書き換わるので、status で比べる。
state() {
  local repository
  for repository in . "$tmp/$scenario-other"; do
    [[ -d "$repository" ]] || continue
    git -C "$repository" status --porcelain --branch || return
    # 通常のファイル以外も比べる。リンクはリンク先、ファイルは実行権限の有無を含める。
    find "$repository" ! -path './.git/objects/*' \
      \( -type l -exec readlink {} + -o -type d -o -perm -u=x \) -print | sort || return
    find "$repository" -type f ! -path '*/.git/index' ! -path './.git/objects/*' -exec cksum {} + |
      sort || return
  done
}

failures=0
check() {
  if ! "$@"; then
    echo "FAIL $scenario: $*" >&2
    failures=$((failures + 1))
  fi
}

for scenario in staged staged_again unstaged untracked ahead other_branch local_branch remote_branch \
  push_other push_multiple gh_other gh_host invalid_url concurrent checkout before_commit commit \
  GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_REFERENCE_BACKEND \
  other_directory shared_directory copy copy_scripts \
  success newline ssh unchanged repository alerts actions protection scanning all; do
  cd "$tmp"
  directory=$scenario
  # success の clone と末尾の改行だけが異なる名前にする。
  if [[ "$scenario" == newline ]]; then directory=$'success\n'; fi
  git init -q -b main "$directory"
  cd "$directory"
  git config user.name Tester
  git config user.email test@example.org
  echo '{{YEAR}} {{AUTHOR}}' >LICENSE
  echo '[報告先](https://github.com/{{REPO}}/security/advisories/new) [参考](https://github.com/other/guide)' >SECURITY.md
  echo original >other
  case "$scenario" in
    staged_again|unchanged)
      echo '2020 owner' >LICENSE
      echo 'https://github.com/owner/project/security' >SECURITY.md ;;
  esac
  mkdir -p .agents/hooks .github/scripts
  cp "$root/.agents/hooks/pre-push" .agents/hooks/
  cp "$root/.github/scripts/install-pre-push.sh" "$root/$script" .github/scripts/
  git add LICENSE SECURITY.md other .agents .github
  git commit -qm initial
  export remote="$tmp/$scenario-remotes" fixture_url=https://github.com/owner/project
  git clone -q --bare . "$remote/project.git"
  git remote add origin "$remote/project.git"
  git fetch -q origin
  git branch -q -u origin/main
  git remote set-url origin https://github.com/owner/project.git
  run=(bash "$script")
  start=.
  other="$tmp/$scenario-other"
  case "$scenario" in
    ssh) ;;
    GIT_*|other_directory|shared_directory|copy|copy_scripts)
      # 誤って対象にすると、設定を最後まで進められる状態にする。
      cp -R . "$other" ;;
    *)
      printf '%s\n' '#!/bin/sh' 'echo existing >>"$events"' >.git/hooks/pre-push
      chmod +x .git/hooks/pre-push ;;
  esac

  export fail=none
  case "$scenario" in
    staged|staged_again) echo changed >other; git add other ;;
    unstaged) echo changed >>LICENSE ;;
    untracked) echo new >new ;;
    ahead) echo changed >other; git commit -qam local ;;
    other_branch) git switch -qc feature ;;
    local_branch|unchanged) git branch chore/setup-repo ;;
    remote_branch) git --git-dir="$remote/project.git" branch chore/setup-repo ;;
    push_other|push_multiple)
      git clone -q --bare . "$remote/other.git"
      if [[ "$scenario" == push_multiple ]]; then
        git remote set-url --push origin https://github.com/owner/project.git
      fi
      git remote set-url --add --push origin https://github.com/owner/other.git ;;
    gh_other) fixture_url=https://github.com/owner/other ;;
    gh_host) fixture_url=https://github.local/owner/project ;;
    invalid_url) git remote set-url --push origin https://private-marker@github.com/owner/project.git ;;
    ssh)
      fixture_url=https://github.local/owner/project
      git remote set-url origin git@github.local:owner/project.git
      git remote set-url --push origin ssh://git@github.local/owner/project.git ;;
    checkout)
      printf '%s\n' '#!/bin/sh' 'echo changed >>LICENSE' >.git/hooks/post-checkout
      chmod +x .git/hooks/post-checkout ;;
    commit)
      printf '%s\n' '#!/bin/sh' 'echo changed >>LICENSE' 'git add LICENSE' >.git/hooks/pre-commit
      chmod +x .git/hooks/pre-commit ;;
    GIT_DIR|GIT_COMMON_DIR) run=(env "$scenario=$other/.git" "${run[@]}") ;;
    GIT_WORK_TREE) run=(env "$scenario=$other" "${run[@]}") ;;
    GIT_INDEX_FILE) run=(env "$scenario=$other/.git/index" "${run[@]}") ;;
    GIT_REFERENCE_BACKEND) run=(env "$scenario=files://$other/.git" "${run[@]}") ;;
    GIT_*) run=(env "$scenario=$other/.git/objects" "${run[@]}") ;;
    other_directory) run=(bash "$PWD/$script") start="$other" ;;
    shared_directory)
      # 起動場所のリポジトリが、スクリプトのディレクトリをリンクで共有している。
      run=(bash "$PWD/$script") start="$other"
      rm -r "$other/.github/scripts"
      ln -s "$PWD/.github/scripts" "$other/.github/scripts"
      git -C "$other" add .github
      git -C "$other" commit -qm shared
      git -C "$other" push -q "$remote/project.git" main
      git -C "$other" update-ref refs/remotes/origin/main HEAD ;;
    copy)
      # Git 管理外の写しから実行すると、写しを含む外側のリポジトリが見つかる。
      mkdir copy
      cp -R .agents .github copy/
      echo copy/ >>.git/info/exclude
      start=copy ;;
    copy_scripts)
      # 正規の場所と同じ深さなので、2 階層上は対象のリポジトリになる。
      mkdir copy
      cp -R .github/scripts copy/
      echo copy/ >>.git/info/exclude
      run=(bash copy/scripts/setup-repo.sh) ;;
    before_commit|concurrent|repository|alerts|actions|protection|scanning|all) fail="$scenario" ;;
  esac
  before=$(state)
  head=$(git rev-parse HEAD)
  : >"$events"
  status=0
  (cd "$start" && PATH="$tmp/bin:$PATH" "${run[@]}") >"$tmp/log" 2>&1 || status=$?

  case "$scenario" in
    success|newline|scanning|ssh|before_commit)
      check test "$status" = 0
      check grep -Fxq '必須の GitHub 設定が完了しました。' "$tmp/log"
      check grep -Fxq "target $fixture_url" "$events"
      if [[ "$scenario" == ssh ]]; then
        check bash .github/scripts/install-pre-push.sh --check
      else
        check grep -q 'pre-push: 未導入' "$tmp/log"
        check test "$(grep -cx existing "$events")" = 1
      fi
      check test "$(grep -cx push "$events")" = 1
      check test "$(git --git-dir="$remote/project.git" rev-parse main)" = "$head"
      branch=$(git branch --show-current)
      check test "$branch" = chore/setup-repo
      check test "$(git --git-dir="$remote/project.git" rev-parse "refs/heads/$branch")" = "$(git rev-parse HEAD)"
      check test "$(git rev-parse HEAD^)" = "$head"
      check test "$(git diff --name-only "$head" HEAD)" = $'LICENSE\nSECURITY.md'
      check test "$(git show HEAD:LICENSE)" = "$(date +%Y) owner"
      check test "$(git show HEAD:SECURITY.md)" = \
        "[報告先]($fixture_url/security/advisories/new) [参考](https://github.com/other/guide)"
      check test "$(grep '^--base ' "$events")" = '--base main'
      check test "$(grep '^--head ' "$events")" = "--head $branch"
      if [[ "$scenario" == before_commit ]]; then
        check grep -qx changed LICENSE
      fi
      if [[ "$scenario" == scanning ]]; then
        check grep -q '任意.*Secret scanning.*Push protection' "$tmp/log"
      fi
      ;;
    commit)
      check test "$status" = 1
      check grep -q '差分' "$tmp/log"
      check grep -qx changed LICENSE
      check test "$(grep -Ec '^(push|pr create )' "$events")" = 0 ;;
    concurrent|checkout)
      check test "$status" = 1
      check grep -q '未コミット' "$tmp/log"
      check test "$(cat LICENSE)" = $'{{YEAR}} {{AUTHOR}}\nchanged'
      check test "$(git rev-parse HEAD)" = "$head"
      check test "$(grep -Ec '^(push|pr create )' "$events")" = 0
      ;;
    *)
      check test "$(git rev-parse HEAD)" = "$head"
      after=$(state)
      check test "$after" = "$before"
      check test "$(grep -Ec '^(push|pr create )' "$events")" = 0
      case "$scenario" in
        unchanged)
          check test "$status" = 0
          check grep -q '/vulnerability-alerts' "$events" ;;
        repository|alerts|actions|protection|all)
          check test "$status" = 1
          check grep -q '必須' "$tmp/log"
          check grep -q '再実行' "$tmp/log"
          check test "$(grep -Fc 'Setup complete!' "$tmp/log")" = 0
          check test "$(grep -Fc '必須の GitHub 設定が完了しました。' "$tmp/log")" = 0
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
            push_other|push_multiple|gh_other|gh_host|invalid_url)
              check grep -q 'origin' "$tmp/log"
              check test "$(grep -c private-marker "$tmp/log")" = 0 ;;
            GIT_*) check grep -Eq "unset .*$scenario " "$tmp/log" ;;
            other_directory|shared_directory|copy|copy_scripts) check grep -Fq '.github/scripts/ にありません' "$tmp/log" ;;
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
