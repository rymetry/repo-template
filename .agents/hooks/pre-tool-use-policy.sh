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

  # jq の導入前は Bash だけで指定の階層をたどる。キーが重複する場合や読めない形式は拒否する。
  string='"([^"\\[:cntrl:]]|\\(["\\/bfnrt]|u[[:xdigit:]]{4}))*"'
  scalar="$string|null|true|false|-?(0|[1-9][0-9]*)([.][0-9]+)?([Ee][+-]?[0-9]+)?"
  array="\\[[[:space:]]*($string([[:space:]]*,[[:space:]]*$string)*)?[[:space:]]*\\]"
  value="$string"
  if [ "$field" = command ]; then value="$string|$array"; fi

  take() {
    local pattern="^[[:space:]]*($1)[[:space:]]*"
    [[ $input =~ $pattern ]] || return 1
    input=${input:${#BASH_REMATCH[0]}}
  }

  # 引数は残りのキー。対象外のオブジェクトや配列は引数なしで読み飛ばす。
  read_container() {
    local key= seen=0 end='\}'
    if [ "$#" -eq 0 ] && take '\['; then
      end='\]'
    else
      take '\{' || deny "$missing_command"
    fi
    if take "$end"; then return; fi
    while true; do
      if [ "$end" = '\}' ]; then
        take '"([^"\\[:cntrl:]]*)"[[:space:]]*:' || deny "$missing_command"
        key=${BASH_REMATCH[2]}
      fi
      if [ "$#" -gt 0 ] && [ "$key" = "$1" ]; then
        [ "$seen" = 0 ] || deny "$missing_command"
        seen=1
        if [ "$#" -gt 1 ]; then
          read_container "${@:2}"
        else
          take "$value" || deny "$missing_command"
          command_line=${BASH_REMATCH[1]}
        fi
      elif [[ $input == '{'* || $input == '['* ]]; then
        read_container
      else
        take "$scalar" || deny "$missing_command"
      fi
      if take "$end"; then return; fi
      take ',' || deny "$missing_command"
    done
  }

  command_line=
  if [ "$field" = command ]; then
    read_container tool_input command
  else
    read_container toolCall args CommandLine
  fi
  # Unicode エスケープを含むコマンドは jq なしでは判定しない。
  [[ -z $input && $command_line != *'\u'* ]] || deny "$missing_command"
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

command_line=${command_line//'\*'/*}
branch_changed=0
split_reason='Blocked: ブランチ切り替え後の宛先を確認できません。切り替えと force push を別々に実行してください。'

# 宛先省略時は remote.<name>.push が push.default より優先される。
default_refspecs() {
  local remote="$1" force="$2" branch= key settings mode remotes
  shift 2
  local query=("$@")
  if [ -z "$remote" ]; then
    branch="$(git -C "$cwd" branch --show-current)" || return 1
    for key in "branch.$branch.pushRemote" remote.pushDefault "branch.$branch.remote"; do
      remote="$("${query[@]}" config --get --default '' "$key")" || return 1
      [ -z "$remote" ] || break
    done
    if [ -z "$remote" ]; then
      remotes="$("${query[@]}" remote)" || return 1
      case "$remotes" in ''|*$'\n'*) remote=origin ;; *) remote="$remotes" ;; esac
    fi
  fi

  # 設定自体が + を含む場合は、コマンドに -f がなくても強制更新になる。
  if settings="$("${query[@]}" config --get-all "remote.$remote.push")"; then
    printf '%s\n' "$settings"
    return
  elif [ "$?" != 1 ]; then
    return 1
  fi
  [ "$force" = 1 ] || return 0

  mode="$("${query[@]}" config --get --default simple push.default)" || return 1
  case "$mode" in
    matching) echo : ;;
    upstream|tracking)
      branch="${branch:-$(git -C "$cwd" branch --show-current)}"
      [ -n "$branch" ] || return 1
      "${query[@]}" config --get --default HEAD "branch.$branch.merge"
      ;;
    *) echo HEAD ;;
  esac
}

check_command() {
  local state=start force=0 remote= repo_option= word destination current_branch= settings
  local refspecs=() query=(git -C "$cwd")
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
        case "$word" in
          push.default=*|remote.*.push=*|remote.pushdefault=*|branch.*.remote=*|branch.*.pushremote=*|branch.*.merge=*)
            query+=(-c "$word") ;;
        esac
        shopt -u nocasematch
        state=git
        ;;
      git_option_value) state=git ;;
      repo_value) repo_option="$word"; state=push ;;
      push_option_value) state=push ;;
      push)
        case "$word" in
          '#'*) break ;;
          --force-if-includes) ;;
          --force*) force=1 ;;
          # --mirror は force なしでも上書きする。
          --all|--branches) refspecs+=('refs/heads/*') ;;
          --mirror) refspecs+=('+refs/*') ;;
          --tags) refspecs+=('refs/tags/*') ;;
          --repo) state=repo_value ;;
          --repo=*) repo_option="${word#*=}" ;;
          -o|--push-option|--recurse-submodules|--exec|--receive-pack) state=push_option_value ;;
          --*) ;;
          # -uf のようにまとめた短いオプションも見る。
          -*) case "$word" in *f*) force=1 ;; esac ;;
          *)
            # 最初の位置引数はリモートで、refspec はその後に続く。
            if [ -z "$remote" ]; then remote="$word"; else refspecs+=("$word"); fi
            ;;
        esac
        ;;
    esac
  done

  [ "$state" = push ] || return
  if [ "${#refspecs[@]}" = 0 ]; then
    if [ "$branch_changed" = 1 ] && [ "$force" = 1 ]; then deny "$split_reason"; fi
    settings="$(default_refspecs "${remote:-$repo_option}" "$force" "${query[@]}" 2>/dev/null)" ||
      deny 'Git の送信先を確認できません。リモートと宛先を明示してください。'
    [ -n "$settings" ] || return
    while IFS= read -r word; do refspecs+=("$word"); done <<<"$settings"
  fi

  # 除外は指定順に関係なく、送信先の完全な参照名に対して適用される。
  for word in "${refspecs[@]}"; do
    if [[ $word == ^* && refs/heads/main == ${word#^} ]]; then return; fi
  done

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
          deny "$split_reason"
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
