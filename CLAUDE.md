# Dotfiles 작업 지침

- 구조: `install.sh`(설치 진입점), `packages/`(OS별 패키지), `home/`(~ 로 링크되는 설정 원본), `.github/`(CI·Renovate).
- `home/` 아래 파일은 같은 상대 경로로 `~` 에 링크된다. 새 설정 파일은 `home/`에 두기만 하면 된다.
- CLI 도구와 버전은 `home/.config/mise/config.toml`에 선언하고 버전을 고정한다. OS 패키지는 mise로 안 되는 것만 `packages/apt.txt`·`packages/Brewfile`에 함께 반영한다.
- `install.sh`는 Ubuntu(WSL2)와 macOS 양쪽에서 재실행해도 안전해야 한다. macOS 첫 실행은 bash 3.2로 돌 수 있으므로 bash 3.2 문법만 쓴다.
- 기존 사용자 파일은 지우지 않고 `~/.dotfiles-backup/`으로 옮긴다. 시크릿은 `~/.zshrc.local`, `~/.gitconfig.local`(Git 추적 제외)에 둔다.
- 변경 후 `just check`를 실행한다. 두 OS 설치 검증은 CI가 맡는다.
