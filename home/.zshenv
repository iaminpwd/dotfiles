# 모든 zsh(비대화형 포함)가 읽는 PATH 설정. 무거운 초기화는 .zshrc에 둔다.
typeset -U path PATH # 중복 제거

# rustup으로 설치한 Rust가 있을 때만 cargo 경로를 등록한다.
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

# macOS: Homebrew(/opt/homebrew 또는 Intel의 /usr/local)를 시스템 경로보다 앞에 둔다.
if [[ "$OSTYPE" == darwin* ]]; then
  for _brew in /opt/homebrew /usr/local; do
    if [ -x "$_brew/bin/brew" ]; then
      PATH="$_brew/bin:$_brew/sbin:$PATH"
      break
    fi
  done
  unset _brew
fi

# mise shims와 ~/.local/bin(mise 본체)이 가장 앞에 온다.
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"
