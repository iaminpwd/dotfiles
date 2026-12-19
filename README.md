# Dotfiles

Ubuntu(WSL2 포함)와 macOS에서 같은 셸·Git·도구 환경을 만드는 설정 저장소입니다.

## 설치

### macOS 사전 준비

Xcode Command Line Tools만 먼저 설치합니다(git이 들어 있어 저장소를 클론할 수 있게 됨).

```bash
xcode-select --install
```

Homebrew가 없으면 `install.sh`가 공식 설치 스크립트로 설치합니다(관리자 암호를 묻습니다).

Xcode와 Android Studio는 합쳐 15GB가 넘어서, `install.sh`가 다른 설치를 모두 끝낸 뒤 설치할지 한 번 묻습니다. Xcode 자동 설치는 App Store에 로그인돼 있어야 하고, 실패하면 App Store의 Xcode 화면을 엽니다. 설치 후 Android Studio를 한 번 실행해 SDK 마법사를 마치고 `flutter doctor`로 확인합니다.

### 공통

```bash
git clone https://github.com/iaminpwd/dotfiles.git ~/dotfiles
cd ~/dotfiles
./install.sh
exec zsh
```

WSL에서는 반드시 Linux 홈(`~/`) 아래에 클론합니다. `/mnt/c/` 아래에서는 실행을 거부합니다.

`install.sh`는 다시 실행해도 안전합니다. 하는 일은 다음과 같습니다.

1. OS 패키지 설치: Ubuntu는 `packages/apt.txt`(+ Docker Engine), macOS는 `packages/Brewfile`(+ OrbStack)
2. mise 설치: 설치 스크립트의 GPG 서명을 확인한 뒤 고정 버전을 설치
3. `home/` 아래 파일을 같은 경로로 `~` 에 심볼릭 링크. 기존 파일은 `~/.dotfiles-backup/<시각>/`으로 옮김
4. `mise install`로 `home/.config/mise/config.toml`의 도구 설치
5. 앱 개발 도구: Flutter(`~/flutter`)와 Rust(rustup)를 없을 때만 설치. 이후 버전은 각 프로젝트가 관리
6. Oh My Zsh와 플러그인을 고정 커밋으로 설치, Ubuntu는 로그인 셸을 zsh로 변경
7. 예전 구조(`bootstrap.sh`·Ansible)가 남긴 끊긴 링크와 에이전트 훅 등록 정리
8. `~/.zshrc.local`(시크릿용, 권한 600)과 `~/.gitconfig.local`(Git 이름·이메일) 준비
9. macOS: 데스크톱 앱(`packages/Brewfile.apps`), Xcode·Android Studio가 없으면 각각 설치할지 묻고, 승인하면 설치

## 구조

```text
install.sh           설치 진입점
packages/            OS별 시스템 패키지 (apt.txt, Brewfile)
home/                ~ 에 링크되는 설정 원본
  .zshrc .zshenv .zprofile .gitconfig .gitignore_global .vimrc
  .config/mise/config.toml      CLI 도구·버전 목록
  .claude/CLAUDE.md             AI 에이전트 공통 지침 (.codex, .gemini는 이 파일을 가리킴)
CLAUDE.md            이 저장소 작업 지침 (AGENTS.md는 이 파일을 가리킴)
Justfile             install / update / check
```

## 자주 하는 일

| 하고 싶은 일 | 방법 |
|---|---|
| CLI 도구 추가·버전 변경 | `home/.config/mise/config.toml` 수정 후 `mise install` |
| 맥 데스크톱 앱 추가·제거 | `packages/Brewfile.apps` 수정 후 `just install` |
| OS 패키지 추가 | `packages/apt.txt`·`packages/Brewfile`에 추가 후 `just install` |
| 설정 파일 추가 | `home/` 아래 같은 경로에 두고 `just install` |
| 다른 머신 변경 받기 | `just update` |
| macOS Docker 앱 변경 | `packages/Brewfile`의 `orbstack`을 `docker-desktop`으로 |
| 머신별 설정·시크릿 | `~/.zshrc.local`, `~/.gitconfig.local` (Git 추적 제외) |

## 검증

- 로컬: `just check`(shellcheck, shfmt, zsh 문법)를 몇 초 안에 실행합니다.
- CI: PR마다 Ubuntu·macOS 러너에서 `install.sh`를 두 번 실행해, 두 번째 실행에서 바뀌는 것이 없는지 확인합니다.
- 도구 버전은 Renovate가 매주 갱신 PR을 올립니다.
- 시크릿 유출은 GitHub 저장소 설정의 secret scanning push protection으로 막습니다.

## 보관한 것

2026-12 재구성 전 구조는 `archive/v1` 태그에 그대로 남아 있습니다. 필요하면 다음과 같이 꺼냅니다.

```bash
git checkout archive/v1 -- contexts/drawio-gen   # 예: drawio-gen 스킬 복원
```

| 항목 | 내용 | 위치(`archive/v1`) |
|---|---|---|
| drawio-gen 스킬 | AWS·Azure·OpenStack 토폴로지를 draw.io XML로 생성·검증하는 스킬 | `contexts/drawio-gen/` |
| 사전 검증 도구 | shellcheck·tflint·checkov·trivy 등을 묶은 pre-flight 검사와 프로필 | `bin/hooks/pre-flight-check.sh`, `bin/lib/` |
| 에이전트 훅 | AI 턴 종료 시 자동 검증(Stop)과 편집 기록(PostToolUse) | `bin/hooks/` |
| Git 훅 | 커밋 시 시크릿 스캔·검사, 커밋 메시지 규칙 | `stow/git/.githooks/` |
| 도메인 검사 | DB 보안그룹 개방, 컨테이너 하드닝, K8s 정책 검사와 테스트 | `bin/linters/`, `bin/hooks/plugins/`, `contexts/*/tests/` |
| 인프라 도구 | Terraform·Kubernetes·AWS·보안 스캐너 등 mise 도구와 별칭, `.tflint.hcl` | `stow/mise/`, `stow/zsh/.zshrc`, `stow/tflint/` |
| Ansible 설치 | 패키지·Docker·zsh·stow·AI 에이전트 롤 | `ansible/` |
| 안전 링크 설치기 | 디렉터리 FD·`O_NOFOLLOW` 기반 stow 설치·백업 | `bin/utils/stow-safe-*.py` |
