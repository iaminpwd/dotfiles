# 인자 없는 `just`는 목록만 보여 준다.
default:
    @just --list

# 설치 또는 재적용 (다시 실행해도 안전)
install:
    ./install.sh

# 최신 커밋을 받아 다시 적용
update:
    git pull --ff-only
    ./install.sh

# 셸 스크립트 린트와 zsh 문법 검사 (몇 초)
check:
    shellcheck install.sh
    shfmt -d -i 2 install.sh
    zsh -n home/.zshrc home/.zshenv home/.zprofile
