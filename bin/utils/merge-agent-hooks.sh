#!/usr/bin/env bash
# merge-agent-hooks.sh
# 복잡한 JSON 조작 로직을 Ansible 쉘 모듈에서 분리한 단일 목적 스크립트

set -euo pipefail

# GNU readlink -f는 macOS 기본 BSD readlink에 없다. fresh install 시 Homebrew
# coreutils가 설치돼 있어도 현재 Ansible 프로세스는 새 .zshenv/gnubin PATH를 다시
# 로드하지 않으므로, plain readlink + cd -P만으로 경로를 정규화한다.
canonical_path() {
  local path=$1 dir target
  while [ -L "$path" ]; do
    dir=$(cd -P "$(dirname "$path")" && pwd) || return 1
    target=$(readlink "$path") || return 1
    case "$target" in
    /*) path="$target" ;;
    *) path="$dir/$target" ;;
    esac
  done
  dir=$(cd -P "$(dirname "$path")" && pwd) || return 1
  printf '%s/%s\n' "$dir" "$(basename "$path")"
}

# lib/ 경로를 리터럴로 분리하여 shellcheck SC1091 오류 회피 (심볼릭 링크 호출 호환성 보장)
MAH_SCRIPT_PATH=$(canonical_path "${BASH_SOURCE[0]}")
MAH_SCRIPT_DIR=$(dirname "$MAH_SCRIPT_PATH")
# shellcheck source-path=SCRIPTDIR
source "$MAH_SCRIPT_DIR/../lib/jq-resolve.sh"

PLAYBOOK_DIR="${1:-$HOME/dotfiles/ansible}"
HOOK_SCRIPT="$(canonical_path "$PLAYBOOK_DIR/../bin/hooks/agent-edits-hook.sh")"
QNOTCH_BRIDGE_SCRIPT="$(canonical_path "$PLAYBOOK_DIR/../bin/hooks/qnotch-bridge-hook.sh")"

# QNotch 브리지는 WSL 에서만 의미가 있으므로 WSL 에서만 등록하고, 그 외 환경에서는
# 이전에 등록된 항목을 지운다. 테스트는 DOTFILES_FORCE_WSL=0/1 로 판정을 고정한다
# (qnotch-bridge-hook.sh 와 같은 규칙).
case "${DOTFILES_FORCE_WSL:-}" in
1) MAH_IS_WSL=1 ;;
0) MAH_IS_WSL=0 ;;
*) if grep -qi microsoft /proc/version 2>/dev/null; then MAH_IS_WSL=1; else MAH_IS_WSL=0; fi ;;
esac
# QNotch가 받는 이벤트(matcher) + 서브에이전트 상태 보정용 이벤트
QNOTCH_BRIDGE_EVENTS='{"SessionStart":null,"UserPromptSubmit":null,"PreToolUse":"*","PostToolUse":"*","Notification":null,"Stop":null,"SessionEnd":null,"SubagentStart":null,"SubagentStop":null}'

GEMINI_HOOKS="$HOME/.gemini/config/hooks.json"
CLAUDE_SETTINGS="$HOME/.claude/settings.json"
CODEX_HOOKS="$HOME/.codex/hooks.json"
mkdir -p "$(dirname "$GEMINI_HOOKS")" "$(dirname "$CLAUDE_SETTINGS")" "$(dirname "$CODEX_HOOKS")"
[ -f "$GEMINI_HOOKS" ] || echo '{}' >"$GEMINI_HOOKS"
[ -f "$CLAUDE_SETTINGS" ] || echo '{}' >"$CLAUDE_SETTINGS"
[ -f "$CODEX_HOOKS" ] || echo '{}' >"$CODEX_HOOKS"

# 아래 네 병합은 예전에 각각 `if [ -n "$JQ" ] && "$JQ" empty "$FILE"; then ... fi` 였고
# else 가 없었다. 그래서 jq 를 해석하지 못하거나 설정 파일이 유효한 JSON 이 아니면
# PostToolUse 실시간 검증 훅과 Stop Pre-Flight 게이트가 통째로 등록되지 않은 채
# 아무 출력 없이 exit 0 으로 끝났다 — ansible 태스크는 성공으로 보고하고, 사용자는
# 이 저장소의 강제 장치 전체가 없는 상태로 "셋업 완료"를 받는다(실측: 깨진
# settings.json 으로 실행 시 rc=0, Stop 게이트 등록 0건).
#
# 훅 등록은 검증이 아니라 "설치"이므로 조용한 생략에 안전한 축이 없다. 실패는 반드시
# 드러내되, 두 설정 파일을 "건드리기 전에" 한꺼번에 검증해 절반만 병합된 어중간한
# 상태로 끝나지 않게 한다.
JQ=$(resolve_jq)
if [ -z "$JQ" ] || ! "$JQ" --version >/dev/null 2>&1; then
  echo "❌ [Hard Block] jq 를 찾을 수 없어 에이전트 훅을 등록하지 못했습니다." >&2
  echo "   미등록 대상: agent-edits-hook(PostToolUse), pre-flight-gate-hook(Stop), qnotch-bridge-hook(WSL 전용)" >&2
  echo "   'mise install -y' 로 jq 를 설치한 뒤 다시 실행하십시오." >&2
  exit 1
fi

for _settings in "$GEMINI_HOOKS" "$CLAUDE_SETTINGS" "$CODEX_HOOKS"; do
  if ! "$JQ" empty "$_settings" 2>/dev/null; then
    echo "❌ [Hard Block] $_settings 가 유효한 JSON 이 아니어서 에이전트 훅을 등록하지 못했습니다." >&2
    echo "   미등록 대상: agent-edits-hook(PostToolUse), pre-flight-gate-hook(Stop), qnotch-bridge-hook(WSL 전용)" >&2
    echo "   해당 파일의 JSON 문법을 고친 뒤 다시 실행하십시오(손상이 심하면 백업 후 '{}' 로 초기화)." >&2
    exit 1
  fi
done
# 두 파일의 최종 결과를 먼저 만든다. 변환 실패 시 원본은 건드리지 않는다.
GEMINI_TMP=$(mktemp "${GEMINI_HOOKS}.tmp.XXXXXX")
CLAUDE_TMP=""
CODEX_TMP=""
trap 'rm -f "$GEMINI_TMP" "${CLAUDE_TMP:-}" "${CODEX_TMP:-}"' EXIT
CLAUDE_TMP=$(mktemp "${CLAUDE_SETTINGS}.tmp.XXXXXX")
CODEX_TMP=$(mktemp "${CODEX_HOOKS}.tmp.XXXXXX")
# 원본 권한을 유지한 임시 파일을 원자적으로 교체한다.
cp -p "$GEMINI_HOOKS" "$GEMINI_TMP"
cp -p "$CLAUDE_SETTINGS" "$CLAUDE_TMP"
cp -p "$CODEX_HOOKS" "$CODEX_TMP"

GATE_HOOK_SCRIPT="$(canonical_path "$PLAYBOOK_DIR/../bin/hooks/pre-flight-gate-hook.sh")"
ADAPTER_SCRIPT="$(canonical_path "$PLAYBOOK_DIR/../bin/hooks/agent-stop-adapter.sh")"
# Serialized commands are executed by a shell, so quote even paths containing
# spaces, single quotes or shell metacharacters (jq @sh produces POSIX quoting).
# shellcheck disable=SC2016
QUOTED_ADAPTER=$("$JQ" -nr --arg path "$ADAPTER_SCRIPT" '$path | @sh')
ANTIGRAVITY_GATE="$QUOTED_ADAPTER antigravity"
CODEX_GATE="$QUOTED_ADAPTER codex"

# Stop 게이트는 검사 여러 개(pfc·prompt·tests·regression)를 순차 실행하고 TF 변경 시
# terraform init·checkov로 네트워크도 탄다. 시간 초과는 검증 없는 통과로 이어지므로
# 무거운 회귀 매핑까지 끝날 수 있게 여유를 둔다.
STOP_GATE_TIMEOUT=300

# shellcheck disable=SC2016
"$JQ" --arg cmd "$HOOK_SCRIPT" --arg gate "$ANTIGRAVITY_GATE" --argjson gate_timeout "$STOP_GATE_TIMEOUT" '
  ."agent-edits-log".PostToolUse = (
    ((."agent-edits-log".PostToolUse // []) | map(
      .hooks = ((.hooks // []) | map(select(.command != $cmd)))
      | select(.hooks | length > 0)
    )) + [{
      matcher: "replace_file_content|write_to_file|create_file|write_file|edit_file",
      hooks: [{type: "command", command: $cmd, timeout: 10}]
    }]
  )
  | ."pre-flight-stop-gate".Stop = (
      ((."pre-flight-stop-gate".Stop // []) | map(select(.command != $gate)))
      + [{type:"command", command:$gate, timeout:$gate_timeout}]
    )
' "$GEMINI_HOOKS" >"$GEMINI_TMP"

# Claude의 편집 이력·Stop 등록과 (WSL 한정) QNotch 브리지 등록을 한 번에 병합한다.
# QNotch 브리지는 먼저 모든 이벤트에서 관리 명령만 지운 뒤 WSL 일 때 다시 붙인다.
# 같은 그룹의 사용자 명령은 남기고, 브리지만 있던 그룹과 그 때문에 빈 이벤트는 지운다.
# shellcheck disable=SC2016
"$JQ" --arg cmd "$HOOK_SCRIPT" --arg gate "$GATE_HOOK_SCRIPT" --argjson gate_timeout "$STOP_GATE_TIMEOUT" \
  --arg bridge "$QNOTCH_BRIDGE_SCRIPT" --arg wsl "$MAH_IS_WSL" \
  --argjson bridge_events "$QNOTCH_BRIDGE_EVENTS" '
  def strip_bridge:
    map(
      if (type == "object") and ((.hooks // []) | any(.command == $bridge)) then
        (.hooks |= map(select(.command != $bridge))) | select(.hooks | length > 0)
      else . end
    );
  .hooks.PostToolUse = (
      ((.hooks.PostToolUse // []) | map(
        .hooks = ((.hooks // []) | map(select(.command != $cmd)))
        | select(.hooks | length > 0)
      ))
      + [{matcher: "Edit|Write|MultiEdit|NotebookEdit", hooks: [{type: "command", command: $cmd}]}]
    )
  | .hooks.Stop = (
      ((.hooks.Stop // []) | map(
        .hooks = ((.hooks // []) | map(select(.command != $gate)))
        | select(.hooks | length > 0)
      ))
      + [{hooks: [{type: "command", command: $gate, timeout: $gate_timeout}]}]
    )
  | .hooks |= with_entries(
      if (.value | type) == "array" and (.value | any((type == "object") and ((.hooks // []) | any(.command == $bridge)))) then
        (.value |= strip_bridge) | select(.value | length > 0)
      else . end
    )
  | if $wsl == "1" then
      reduce ($bridge_events | to_entries[]) as $e (.;
        .hooks[$e.key] = ((.hooks[$e.key] // []) + [
          (if $e.value then {matcher: $e.value} else {} end)
          + {hooks: [{type: "command", command: $bridge, timeout: 5}]}
        ])
      )
    else . end
' "$CLAUDE_SETTINGS" >"$CLAUDE_TMP"

# Codex uses a top-level hooks object (not Antigravity's named hook groups).
# Non-managed hooks require an explicit /hooks trust review inside Codex.
# Preserve other Stop commands, hook groups, and config metadata.
# shellcheck disable=SC2016
"$JQ" --arg gate "$CODEX_GATE" --argjson gate_timeout "$STOP_GATE_TIMEOUT" '
  .hooks.Stop = (
    ((.hooks.Stop // []) | map(
      .hooks = ((.hooks // []) | map(select(.command != $gate)))
      | select(.hooks | length > 0)
    )) + [{hooks:[{type:"command", command:$gate, timeout:$gate_timeout}]}]
  )
' "$CODEX_HOOKS" >"$CODEX_TMP"

MAH_CHANGED=0
replace_if_changed() {
  local original=$1 candidate=$2 backup resolved resolved_tmp
  # 들여쓰기·키 순서만 다른 경우에도 원본과 수정 시각을 유지한다.
  if "$JQ" -e -s '.[0] == .[1]' "$original" "$candidate" >/dev/null; then
    return 0
  fi
  backup=$(mktemp "${original}.bak.XXXXXX")
  cp -p "$original" "$backup"

  if [ -L "$original" ]; then
    # 사용자 dotfiles/설정 저장소를 가리키는 symlink를 일반 파일로 치환하지 않는다.
    # 최종 referent와 같은 디렉터리에 임시 파일을 만든 뒤 원자적으로 교체하면
    # 링크 자체는 보존되고 실제 설정 파일만 갱신된다.
    resolved=$(canonical_path "$original")
    resolved_tmp=$(mktemp "${resolved}.tmp.XXXXXX")
    cp -p "$candidate" "$resolved_tmp"
    mv "$resolved_tmp" "$resolved"
    rm -f "$candidate"
  else
    mv "$candidate" "$original"
  fi
  MAH_CHANGED=1
}

replace_if_changed "$GEMINI_HOOKS" "$GEMINI_TMP"
replace_if_changed "$CLAUDE_SETTINGS" "$CLAUDE_TMP"
replace_if_changed "$CODEX_HOOKS" "$CODEX_TMP"

if [ "$MAH_CHANGED" -eq 1 ]; then
  echo '[CHANGED] agent hook settings updated'
fi
