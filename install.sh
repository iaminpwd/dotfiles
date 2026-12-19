#!/usr/bin/env bash
# shellcheck disable=SC2088 # 출력 메시지의 ~ 는 표시용 문자열이다
# install.sh — Ubuntu(WSL2 포함)·macOS 공용 설치 진입점. 몇 번을 다시 실행해도 안전하다.
#   1. OS 패키지 (apt / Homebrew)   2. mise 본체 (GPG 서명 검증)   3. home/ → ~ 심볼릭 링크
#   4. mise 도구 설치                5. Oh My Zsh                    6. 구 구조 흔적 정리
#   7. 로컬 전용 파일(~/.zshrc.local, ~/.gitconfig.local)
# macOS 첫 실행은 시스템 bash 3.2로 돌 수 있으므로 bash 3.2 문법만 쓴다.
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
BACKUP_DIR="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"
CHANGES=0

# --- 버전 고정 (Renovate가 추적) ---
MISE_VERSION="2026.11.15"
MISE_GPG_FP="24853EC9F655CE80B48E6C3A8B81C9D17413A06D"   # https://mise.jdx.dev/installing-mise.html
DOCKER_GPG_FP="9DC858229FC7DD38854AE2D88D81803C0EBFCD88" # https://docs.docker.com/engine/install/ubuntu/
FLUTTER_VERSION="3.50.3"                                 # 새 설치에만 쓴다. 이후 버전은 각 프로젝트가 정한다.

log() { printf '\n==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() {
  printf '❌ %s\n' "$*" >&2
  exit 1
}
changed() {
  CHANGES=$((CHANGES + 1))
  note "$*"
}
# 출력용: 홈 경로를 ~ 로 줄인다(bash 버전마다 다른 ${v/#$HOME/~} 치환 대신).
tilde() {
  case "$1" in
  "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;;
  *) printf '%s' "$1" ;;
  esac
}
as_root() {
  if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

# 내려받은 GPG 키 묶음에 주 키가 정확히 하나이고 그 지문이 기대값인지 확인한다.
# (첫 지문만 보면 기대 키와 함께 섞여 들어온 다른 키도 통과한다.)
primary_fingerprint() {
  awk -F: '/^pub:/ { want = 1; next } /^fpr:/ { if (want) { print $10; want = 0 } }'
}

# --- 0. OS 판별 ---
detect_os() {
  case "$(uname -s)" in
  Darwin) OS=macos ;;
  Linux)
    # shellcheck disable=SC1091
    (. /etc/os-release && [ "${ID:-}" = ubuntu ]) || die "Linux는 Ubuntu만 지원합니다."
    case "$DOTFILES" in
    /mnt/[a-zA-Z]/*) die "WSL의 Windows 드라이브($DOTFILES)에서는 권한·링크가 깨집니다. ~/ 아래에 클론하십시오." ;;
    esac
    OS=ubuntu
    ;;
  *) die "지원하지 않는 OS입니다: $(uname -s)" ;;
  esac
}

# --- 1. OS 패키지 ---
install_packages_macos() {
  [ "$(id -u)" -ne 0 ] || die "macOS에서는 일반 사용자로 실행하십시오(Homebrew가 root를 거부합니다)."
  xcode-select -p >/dev/null 2>&1 || die "Xcode Command Line Tools가 없습니다: xcode-select --install"
  local brew
  find_brew() {
    for brew in /opt/homebrew/bin/brew /usr/local/bin/brew; do
      if [ -x "$brew" ]; then return 0; fi
    done
    return 1
  }
  if ! find_brew; then
    # 공식 설치 스크립트(서명 검증 수단이 없어 HTTPS 전송만 믿는다). 관리자 암호를 묻는다.
    [ -t 0 ] || die "Homebrew가 없습니다. 터미널에서 install.sh를 실행하면 설치합니다."
    log "Homebrew 설치 (관리자 암호 필요)"
    local tmp
    tmp=$(mktemp)
    curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$tmp"
    /bin/bash "$tmp"
    rm -f "$tmp"
    find_brew || die "Homebrew 설치 후에도 brew를 찾지 못했습니다."
    changed "Homebrew 설치"
  fi
  eval "$("$brew" shellenv)"
  log "Homebrew 패키지 (packages/Brewfile)"
  brew bundle --file="$DOTFILES/packages/Brewfile" --no-upgrade
}

install_packages_ubuntu() {
  log "apt 패키지 (packages/apt.txt)"
  local pkgs
  pkgs=$(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$DOTFILES/packages/apt.txt" | tr '\n' ' ')
  as_root apt-get update -qq
  # shellcheck disable=SC2086 # 패키지 목록은 단어 분리가 의도다
  as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $pkgs

  # Docker Engine: 이미 docker가 있으면(Docker Desktop WSL 연동 포함) 건너뛴다.
  if ! command -v docker >/dev/null 2>&1 && [ -z "${DOTFILES_SKIP_DOCKER:-}" ]; then
    log "Docker Engine (공식 apt 저장소)"
    local key=/etc/apt/keyrings/docker.asc codename arch
    as_root install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | as_root tee "$key" >/dev/null
    [ "$(gpg --show-keys --with-colons "$key" | primary_fingerprint)" = "$DOCKER_GPG_FP" ] ||
      die "Docker GPG 키 지문이 예상과 다릅니다(공급망 검증 실패)."
    # shellcheck disable=SC1091
    codename=$(. /etc/os-release && echo "$VERSION_CODENAME")
    arch=$(dpkg --print-architecture)
    echo "deb [arch=$arch signed-by=$key] https://download.docker.com/linux/ubuntu $codename stable" |
      as_root tee /etc/apt/sources.list.d/docker.list >/dev/null
    as_root apt-get update -qq
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
      docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    as_root usermod -aG docker "$(id -un)"
    changed "Docker 설치 완료 — 재로그인 후 sudo 없이 docker를 쓸 수 있습니다."
  fi
}

# --- 2. mise 본체 ---
install_mise() {
  local bin="$HOME/.local/bin/mise" tmp fp
  if [ -x "$bin" ] && [ "$("$bin" --version 2>/dev/null | awk '{print $1}')" = "$MISE_VERSION" ]; then
    return
  fi
  log "mise $MISE_VERSION (설치 스크립트 GPG 서명 검증)"
  tmp=$(mktemp -d)
  curl -fsSL https://mise.jdx.dev/gpg-key.pub | gpg --homedir "$tmp" --import -q 2>/dev/null
  fp=$(gpg --homedir "$tmp" --with-colons --fingerprint | primary_fingerprint)
  [ "$fp" = "$MISE_GPG_FP" ] || die "mise GPG 키 지문이 예상과 다릅니다(공급망 검증 실패)."
  # 판정은 번역되지 않는 기계용 상태 줄(GOODSIG)로 한다.
  curl -fsSL https://mise.jdx.dev/install.sh.sig |
    gpg --homedir "$tmp" --status-fd 3 --decrypt 3>"$tmp/status" 2>/dev/null >"$tmp/install.sh" || true
  grep -q '^\[GNUPG:\] GOODSIG ' "$tmp/status" || die "mise 설치 스크립트 서명 검증에 실패했습니다."
  if ! MISE_VERSION="$MISE_VERSION" sh "$tmp/install.sh" >"$tmp/install.log" 2>&1; then
    cat "$tmp/install.log" >&2
    die "mise 설치 스크립트가 실패했습니다."
  fi
  rm -rf "$tmp"
  [ "$("$bin" --version | awk '{print $1}')" = "$MISE_VERSION" ] || die "mise 설치 결과 버전이 다릅니다."
  changed "mise $MISE_VERSION 설치"
}

# --- 3. home/ → ~ 링크 ---
# 이미 맞는 링크는 그대로 두고, 끊긴 링크(구 구조의 흔적)는 교체하고,
# 실제 파일이나 다른 곳을 가리키는 링크는 ~/.dotfiles-backup/<시각>/ 으로 옮긴 뒤 링크한다.
link_file() {
  local rel=$1 src="$DOTFILES/home/$1" dst="$HOME/$1"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    return
  fi
  mkdir -p "$(dirname "$dst")"
  if [ -L "$dst" ] && [ ! -e "$dst" ]; then
    rm "$dst"
  elif [ -e "$dst" ] || [ -L "$dst" ]; then
    mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
    mv "$dst" "$BACKUP_DIR/$rel"
    note "백업: ~/$rel → $(tilde "$BACKUP_DIR")/$rel"
  fi
  ln -s "$src" "$dst"
  changed "링크: ~/$rel"
}

link_dotfiles() {
  log "설정 파일 링크 (home/ → ~)"
  local rel
  while IFS= read -r rel; do
    link_file "$rel"
  done < <(cd "$DOTFILES/home" && find . \( -type f -o -type l \) | sed 's|^\./||' | sort)
}

# --- 4. mise 도구 ---
install_tools() {
  log "mise 도구 (home/.config/mise/config.toml)"
  export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"
  mise install -y
}

# --- 5. Oh My Zsh와 플러그인 (커밋 고정) ---
# 앱 개발 도구: Flutter(tidia-mobile), Rust(tidia-desktop). Java는 mise가 설치한다.
# 둘 다 스스로 업데이트하는 도구라 이미 있으면 건드리지 않는다.
install_app_sdks() {
  log "앱 개발 도구 (Flutter, Rust)"
  local flutter_dir="$HOME/flutter" tool
  if [ ! -x "$flutter_dir/bin/flutter" ]; then
    git clone -q --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$flutter_dir"
    changed "Flutter $FLUTTER_VERSION 설치: $(tilde "$flutter_dir")"
  fi
  mkdir -p "$HOME/.local/bin"
  for tool in flutter dart; do
    if [ "$(readlink "$HOME/.local/bin/$tool" 2>/dev/null)" != "$flutter_dir/bin/$tool" ]; then
      ln -sfn "$flutter_dir/bin/$tool" "$HOME/.local/bin/$tool"
      changed "링크: ~/.local/bin/$tool"
    fi
  done
  # 첫 실행 때 Dart SDK를 받는다. 실패해도 나머지 설치는 계속한다.
  if ! "$flutter_dir/bin/flutter" --version >/dev/null 2>&1; then
    note "⚠️ Flutter 초기화 실패 — 'flutter doctor' 로 확인하십시오."
  fi

  if [ ! -x "$HOME/.cargo/bin/rustup" ]; then
    # 공식 설치 스크립트. --no-modify-path: PATH는 home/.zshenv가 ~/.cargo/env로 잡는다.
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs |
      sh -s -- -y -q --no-modify-path --default-toolchain stable
    changed "Rust(rustup) 설치: ~/.cargo"
  fi
}

clone_pinned() {
  local dest=$1 url=$2 sha=$3
  if [ -d "$dest/.git" ] && [ "$(git -C "$dest" rev-parse HEAD 2>/dev/null)" = "$sha" ]; then
    return
  fi
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote remove origin 2>/dev/null || true
  git -C "$dest" remote add origin "$url"
  git -C "$dest" fetch -q --depth 1 origin "$sha"
  git -C "$dest" checkout -q --force FETCH_HEAD
  changed "고정 커밋 적용: $(tilde "$dest")"
}

install_zsh() {
  log "Oh My Zsh"
  local omz="$HOME/.oh-my-zsh"
  clone_pinned "$omz" https://github.com/ohmyzsh/ohmyzsh.git 7ea697fd8138550ddf7262456d412f0dcd1cbf84
  clone_pinned "$omz/custom/plugins/zsh-autosuggestions" https://github.com/zsh-users/zsh-autosuggestions.git e52ee8ca55bcc56a17c828767a3f98f22a68d4eb         # v0.7.1
  clone_pinned "$omz/custom/plugins/zsh-syntax-highlighting" https://github.com/zsh-users/zsh-syntax-highlighting.git db085e4661f6aafd24e5acb5b2e17e4dd5dddf3e # 0.8.0

  # macOS는 기본 셸이 이미 zsh다. Ubuntu만 로그인 셸을 바꾼다.
  if [ "$OS" = ubuntu ]; then
    local zsh_path user
    zsh_path=$(command -v zsh)
    user=$(id -un)
    if [ "$(getent passwd "$user" | cut -d: -f7)" != "$zsh_path" ]; then
      as_root chsh -s "$zsh_path" "$user"
      changed "로그인 셸을 zsh로 변경"
    fi
  fi
}

# --- 6. 구 구조(bootstrap.sh·Ansible·stow/) 흔적 정리 ---
# 지우는 것은 ① 이 저장소를 가리키다 끊긴 링크와 그 때문에 빈 폴더,
# ② 에이전트 설정 파일 안에서 이 저장소의 bin/ 스크립트를 부르는 훅 항목뿐이다.
cleanup_legacy() {
  local link target dir file
  while IFS= read -r link; do
    target=$(readlink "$link")
    case "$target" in
    "$DOTFILES"/* | "$(basename "$DOTFILES")"/* | */"$(basename "$DOTFILES")"/*)
      rm "$link"
      changed "끊긴 구 링크 삭제: $(tilde "$link")"
      ;;
    esac
  done < <(
    find "$HOME" -maxdepth 1 -type l ! -exec test -e {} \; -print
    for dir in .githooks .claude/skills .agents/skills .gemini/config/skills; do
      if [ -d "$HOME/$dir" ]; then find "$HOME/$dir" -maxdepth 2 -type l ! -exec test -e {} \; -print; fi
    done
  )
  for dir in .githooks .claude/skills/drawio-gen .agents/skills/drawio-gen .gemini/config/skills/drawio-gen; do
    if [ -d "$HOME/$dir" ] && rmdir "$HOME/$dir" 2>/dev/null; then
      changed "빈 폴더 삭제: ~/$dir"
    fi
  done

  for file in "$HOME/.claude/settings.json" "$HOME/.codex/hooks.json" "$HOME/.gemini/config/hooks.json"; do
    if [ ! -f "$file" ] || ! grep -qF "$DOTFILES/bin/" "$file"; then continue; fi
    mkdir -p "$(dirname "$BACKUP_DIR/${file#"$HOME"/}")"
    cp -p "$file" "$BACKUP_DIR/${file#"$HOME"/}"
    python3 - "$file" "$DOTFILES/bin/" <<'PY'
import json, os, sys, tempfile

path, needle = sys.argv[1], sys.argv[2]

def prune(node):
    """needle을 부르는 훅 항목을 지우고, 그 때문에 비게 된 그룹·이벤트만 함께 지운다."""
    if isinstance(node, list):
        out, changed = [], False
        for item in node:
            if isinstance(item, dict) and needle in str(item.get("command", "")):
                changed = True
                continue
            new, sub = prune(item)
            if sub and (new is None or new == [] or new == {}):
                changed = True
                continue
            out.append(new)
            changed |= sub
        return out, changed
    if isinstance(node, dict):
        out, changed = {}, False
        for key, value in node.items():
            new, sub = prune(value)
            changed |= sub
            if sub and (new == [] or new == {}):
                continue
            out[key] = new
        # 훅 묶음({"matcher": ..., "hooks": [...]})의 hooks가 모두 지워졌으면 묶음째 버린다.
        if changed and "hooks" in node and isinstance(node["hooks"], list) and "hooks" not in out:
            return None, True
        return out, changed
    return node, False

with open(path) as f:
    data = json.load(f)
new, changed = prune(data)
if changed:
    mode = os.stat(path).st_mode & 0o777
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w") as f:
        json.dump(new, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)
PY
    changed "구 dotfiles 훅 제거: $(tilde "$file") (백업: $(tilde "$BACKUP_DIR"))"
  done
}

# --- 7. 로컬 전용 파일 (Git 추적 제외) ---
setup_local_files() {
  if [ ! -f "$HOME/.zshrc.local" ]; then
    (
      umask 077
      printf '# 머신별 설정과 시크릿 환경 변수 (Git에 커밋하지 않음)\n# export GITHUB_TOKEN=...\n' >"$HOME/.zshrc.local"
    )
    changed "~/.zshrc.local 생성 (권한 600)"
  fi
  chmod 600 "$HOME/.zshrc.local"

  if [ ! -f "$HOME/.gitconfig.local" ] && [ -t 0 ]; then
    local name email
    read -r -p "    Git 사용자 이름 (건너뛰려면 Enter): " name || true
    read -r -p "    Git 이메일: " email || true
    if [ -n "$name" ] && [ -n "$email" ]; then
      git config --file "$HOME/.gitconfig.local" user.name "$name"
      git config --file "$HOME/.gitconfig.local" user.email "$email"
      changed "~/.gitconfig.local 생성"
    fi
  fi
}

# macOS 앱 개발 IDE: Xcode(iOS)와 Android Studio(Android SDK·에뮬레이터).
# 합쳐 15GB가 넘어, 다른 설치가 끝난 뒤 터미널에서 한 번 묻고 승인할 때만 설치한다.
# 둘 다 있으면 묻지 않는다. 터미널이 아니면(CI 등) 건너뛴다.
# macOS 데스크톱 앱(packages/Brewfile.apps). 다른 설치가 끝난 뒤 한 번 묻고 승인할 때만 설치한다.
# 모두 설치돼 있으면 묻지 않는다. 터미널이 아니면(CI 등) 건너뛴다.
install_apps_macos() {
  local file="$DOTFILES/packages/Brewfile.apps" answer="" missing
  # --no-upgrade: 설치돼 있으면 업데이트가 있어도 "있음"으로 본다(매번 다시 묻지 않게).
  # 부족한 항목("→ Cask x needs to be installed.")은 stderr로 나온다.
  missing=$(brew bundle check --file="$file" --no-upgrade --verbose 2>&1 >/dev/null |
    sed -n 's/^→ [A-Za-z]* \(.*\) needs to be installed.*/\1/p' | paste -sd, - | sed 's/,/, /g') || true
  [ -n "$missing" ] || return 0
  if [ ! -t 0 ]; then
    note "데스크톱 앱 설치 건너뜀(터미널 아님): $missing"
    return 0
  fi
  log "데스크톱 앱 (packages/Brewfile.apps)"
  read -r -p "    설치할까요? $missing [y/N] " answer || true
  case "$answer" in
  [yY]*) ;;
  *)
    note "건너뜀 — 다음에 install.sh를 실행하면 다시 묻습니다."
    return 0
    ;;
  esac
  # 앱 하나가 실패해도 나머지는 설치되도록 실패를 경고로만 남긴다.
  if brew bundle --file="$file" --no-upgrade; then
    changed "데스크톱 앱 설치"
  else
    note "⚠️ 일부 앱 설치 실패 — 위 로그를 확인하십시오. App Store 앱은 App Store 로그인이 필요합니다."
  fi
}

XCODE_APP_ID=497799835 # Mac App Store의 Xcode
install_ides_macos() {
  local xcode=/Applications/Xcode.app studio="/Applications/Android Studio.app"
  local missing="" answer=""
  [ -d "$xcode" ] || missing="Xcode"
  [ -d "$studio" ] || missing="${missing:+$missing, }Android Studio"
  [ -n "$missing" ] || return 0
  if [ ! -t 0 ]; then
    note "IDE 설치 건너뜀(터미널 아님): $missing"
    return 0
  fi
  log "앱 개발 IDE"
  read -r -p "    설치할까요? $missing (15GB 이상, 오래 걸림) [y/N] " answer || true
  case "$answer" in
  [yY]*) ;;
  *)
    note "건너뜀 — 다음에 install.sh를 실행하면 다시 묻습니다."
    return 0
    ;;
  esac

  if [ ! -d "$studio" ]; then
    brew install --cask android-studio
    changed "Android Studio 설치"
  fi

  if [ ! -d "$xcode" ]; then
    # mas는 App Store에 로그인돼 있어야 한다. 실패하면 App Store의 Xcode 화면을 연다.
    brew list mas >/dev/null 2>&1 || brew install mas
    if mas install "$XCODE_APP_ID"; then
      changed "Xcode 설치"
    else
      note "⚠️ App Store 자동 설치 실패 — 열린 App Store 화면에서 [받기]를 누르고, 끝나면 install.sh를 다시 실행하십시오."
      open "macappstores://apps.apple.com/app/id$XCODE_APP_ID" || true
    fi
  fi
  if [ -d "$xcode" ] && [ "$(xcode-select -p 2>/dev/null)" != "$xcode/Contents/Developer" ]; then
    note "Xcode 설정(관리자 암호 필요): 개발 도구 경로 지정, 라이선스 동의, 첫 실행 구성"
    sudo xcode-select -s "$xcode/Contents/Developer"
    sudo xcodebuild -license accept
    sudo xcodebuild -runFirstLaunch
    changed "Xcode 개발 도구 경로 지정"
  fi
  if [ -d "$studio" ]; then
    note "Android Studio를 한 번 실행해 SDK 설치 마법사를 마친 뒤 'flutter doctor --android-licenses' 를 실행하십시오."
  fi
}

main() {
  detect_os
  if [ "$OS" = macos ]; then install_packages_macos; else install_packages_ubuntu; fi
  install_mise
  link_dotfiles
  install_tools
  install_app_sdks
  install_zsh
  log "구 구조 흔적 정리"
  cleanup_legacy
  setup_local_files
  if [ "$OS" = macos ]; then
    install_apps_macos
    install_ides_macos
  fi

  log "완료 — 변경 ${CHANGES}건"
  if [ -d "$BACKUP_DIR" ]; then note "옮긴 기존 파일: $(tilde "$BACKUP_DIR")"; fi
  note "새 셸 적용: exec zsh"
  note "앱 빌드 환경 확인: flutter doctor"
  note "필요하면: gh auth login / gcloud auth login --no-launch-browser"
}

# source로 불러 개별 함수를 시험할 수 있게, 직접 실행할 때만 main을 돈다.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
