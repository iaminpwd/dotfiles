# macOS의 /etc/zprofile은 로그인 셸에서 path_helper로 /usr/bin 등을 PATH 맨 앞으로 옮겨
# mise shims와 Homebrew를 가린다. 그 뒤에 .zshenv를 한 번 더 적용해 순서를 되돌린다.
[[ "$OSTYPE" == darwin* ]] && . "${ZDOTDIR:-$HOME}/.zshenv"
