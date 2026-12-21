#!/usr/bin/env bash
# エージェントが普通に書く main への force push を、実行前に止める。
# 意図して回避する書き方(エイリアス、eval、変数やコマンド置換の中身など)は追わない。最後の守りは GitHub のブランチ保護に任せる。
set -uo pipefail

field=command
if [ "${1:-}" = --json-decision ]; then field=CommandLine; fi

allow() {
  if [ "$field" = CommandLine ]; then echo '{"decision":"allow"}'; fi
  exit 0
}

# JSON に埋め込む理由は固定文に限り、入力やコマンド出力を含めない。
deny() {
  if [ "$field" = CommandLine ]; then
    printf '{"decision":"deny","reason":"%s"}\n' "$1"
    exit 0
  fi
  echo "Blocked: ${1#Blocked: }" >&2
  exit 2
}

missing_command='hook が実行するコマンドを入力から取り出せませんでした。'
IFS= read -r -d '' input || true

# Antigravity では個別の指定があれば既定の cwd より優先する。
# 改行を含むコマンドと作業場所を一度に取り出すため、NUL で区切る。
if ! { IFS= read -r -d '' cwd && IFS= read -r -d '' command_line; } < <(
  jq -js --arg field "$field" '
    select(length == 1) | .[0] |
    (if $field == "CommandLine" then
       (.toolCall.args.Cwd | select(. != "")) // .cwd
     else .cwd end // ".") as $cwd |
    (if $field == "CommandLine" then .toolCall.args.CommandLine
     else .tool_input.command |
       if type == "array" and all(.[]; type == "string") then join(" ") else . end
     end) |
    $cwd, "\u0000", (if type == "string" then gsub("\\\\\n"; " ") else "" end), "\u0000"
  ' <<<"$input" 2>/dev/null
); then
  if jq -n 1 >/dev/null 2>&1; then
    deny 'hook の入力を JSON として読めません。'
  fi

  # jq が使えなくても導入作業は通す。パスや直前の発言は含めず、コマンドの文字列か配列だけを見る。
  string='"([^"\\]|\\.)*"'
  value="$string"
  if [ "$field" = command ]; then value="$string|\\[($string|[[:space:],])*\\]"; fi
  pattern="\"$field\"[[:space:]]*:[[:space:]]*($value)"
  [[ $input =~ $pattern ]] || deny "$missing_command"
  command_line=${BASH_REMATCH[1]}
  empty='^([][",[:space:]]|\\[ntr])*$'
  if [[ $command_line =~ $empty ]]; then deny "$missing_command"; fi
  if [[ $command_line == *git*push* ]]; then
    deny 'hook の実行に jq が必要です。jq を入れてから実行してください。'
  fi
  allow
fi

[[ $command_line =~ [^[:space:]] ]] || deny "$missing_command"
command_line=${command_line//\"/}
command_line=${command_line//\'/}
[[ $command_line == *git*push* ]] || allow

branch_changed=0

check_command() {
  local state=start force=0 has_remote=0 push_default= word destination current_branch=
  local refspecs=()
  for word in "$@"; do
    case "$state" in
      start)
        case "$word" in git|*/git) state=git ;; esac
        ;;
      git)
        case "$word" in
          -C) state=git_option_value ;;
          -c) state=git_config ;;
          -*) ;;
          push) state=push ;;
          switch|checkout) branch_changed=1; return ;;
          # コミットメッセージなど、push 以外のサブコマンドの引数は判定しない。
          *) return ;;
        esac
        ;;
      git_config)
        # Git の設定名は大文字小文字を区別しない。
        shopt -s nocasematch
        case "$word" in push.default=*) push_default=${word#*=} ;; esac
        shopt -u nocasematch
        state=git
        ;;
      git_option_value) state=git ;;
      push_option_value) state=push ;;
      push)
        case "$word" in
          --force*) force=1 ;;
          # --mirror は force なしでも上書きする。
          --all|--branches) refspecs+=('refs/heads/*') ;;
          --mirror) refspecs+=('+refs/*') ;;
          --tags) refspecs+=('refs/tags/*') ;;
          -o|--push-option|--repo) state=push_option_value ;;
          --*) ;;
          # -uf のようにまとめた短いオプションも見る。
          -*) case "$word" in *f*) force=1 ;; esac ;;
          *)
            # 最初の位置引数はリモートで、refspec はその後に続く。
            if [ "$has_remote" = 0 ]; then has_remote=1; else refspecs+=("$word"); fi
            ;;
        esac
        ;;
    esac
  done

  if [ "${#refspecs[@]}" = 0 ]; then
    [ "$force" = 1 ] || return
    push_default="${push_default:-$(git -C "$cwd" config --get push.default 2>/dev/null)}"
    if [ "$push_default" = matching ]; then refspecs=(:); else refspecs=(HEAD); fi
  fi

  # --force はすべての refspec に、先頭の + はその refspec だけに効く。
  for word in "${refspecs[@]}"; do
    [[ $force == 1 || $word == +* ]] || continue
    word="${word#+}"
    destination="${word##*:}"
    # : はリモートにも同名のブランチがあるものを一括で送る。
    if [ "$word" = : ]; then destination='*'; fi
    case "$destination" in
      HEAD|@|*\$*)
        if [ "$branch_changed" = 1 ]; then
          deny 'Blocked: ブランチ切り替え後の宛先を確認できません。切り替えと force push を別々に実行してください。'
        fi
        # 同名のタグがあると symbolic-ref --short は heads/main になる。ブランチが不明なら main とみなす。
        current_branch="${current_branch:-$(git -C "$cwd" branch --show-current 2>/dev/null)}"
        destination="${current_branch:-main}"
        ;;
    esac
    if [[ refs/heads/main == $destination || heads/main == $destination || main == $destination ]]; then
      deny 'Blocked: force push to main is not allowed.'
    fi
  done
}

# 単語に分けるときに * などがファイル名へ展開されないようにする。
set -f

# 引用符を外し、区切り記号と空白で分けるだけで、変数の値・エイリアス・コマンド置換の中身・cd や -C の移動先は追わない。
# git より前の単語は読み飛ばすので、echo や rg の引数、引用した文字列の中に force push の文言があっても止める。
while IFS= read -r simple_command; do
  # shellcheck disable=SC2086 # 単語に分けるために引用符を付けない。
  check_command $simple_command
done < <(
  # リダイレクトは引数の間にも書けるので、refspec に数えないよう区切る前に取り除く。
  printf '%s\n' "$command_line" |
    sed -E 's/[0-9]*&?[<>]+&?[[:space:]]*[^[:space:];&|()]*//g' |
    tr ';&|()`' '\n'
)

allow
