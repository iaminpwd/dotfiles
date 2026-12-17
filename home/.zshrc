# =============================================================================
# ZSH Configuration (Infrastructure Engineer) — PATH는 .zshenv에서 설정한다.
# =============================================================================

# --- [Oh My Zsh] ---
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="robbyrussell"
plugins=(git kubectl terraform zsh-autosuggestions zsh-syntax-highlighting)
HIST_STAMPS="yyyy-mm-dd" # oh-my-zsh.sh 로드 전에 선언해야 적용된다
source "$ZSH/oh-my-zsh.sh"

# --- [History] ---
setopt HIST_IGNORE_ALL_DUPS # 중복 명령은 한 번만 기록
setopt HIST_IGNORE_SPACE    # 공백으로 시작하는 명령은 기록하지 않음(시크릿 보호)
setopt HIST_REDUCE_BLANKS
setopt SHARE_HISTORY

# Ansible 캐시가 작업 디렉터리를 오염시키지 않게 격리
export ANSIBLE_HOME="$HOME/.cache/ansible"

# --- [파일/에디터] ---
# 현재 폴더를 파일 탐색기로 연다 (macOS Finder / WSL Windows 탐색기 / Linux 데스크톱)
if [[ "$OSTYPE" == darwin* ]]; then
  alias e='open .'
elif grep -qi microsoft /proc/version 2>/dev/null; then
  alias e='explorer.exe .'
elif command -v xdg-open &>/dev/null; then
  alias e='xdg-open .'
fi
alias c='code .'
alias ll='ls -alF'

# --- [Kubernetes] ---
alias k='kubectl'
alias kx='kubectx'
alias kgp='kubectl get pods'
alias kgs='kubectl get svc'
alias kga='kubectl get all'
alias kdp='kubectl describe pod'
alias klogs='kubectl logs -f'
alias kex='kubectl exec -i -t'
alias knet='kubectl run netshoot --image=nicolaka/netshoot --rm -it --restart=Never -- zsh'
alias kgd='kubectl get deployments'
alias kgn='kubectl get nodes'
alias krm='kubectl delete'
alias kw='watch kubectl'

# --- [Docker / Helm] ---
alias d='docker'
alias dc='docker compose'
alias h='helm'

# --- [Terraform] ---
alias tf='terraform'
alias tfi='terraform init'
alias tff='terraform fmt -recursive'
alias tfv='terraform validate'
alias tfp='terraform plan'
alias tfa='terraform apply'
alias tfw='terraform workspace'

# --- [mise] ---
# 가드는 환경 변수가 아니라 훅 함수 존재로 본다. 환경 변수는 중첩 셸(exec zsh, tmux)에
# 상속되지만 훅 함수는 상속되지 않아, 변수 가드는 중첩 셸에서 활성화를 건너뛰게 된다.
if [ -x "$HOME/.local/bin/mise" ] && ! typeset -f _mise_hook >/dev/null 2>&1; then
  eval "$(~/.local/bin/mise activate zsh)"
fi

# --- [fzf] --- `fzf --zsh`는 0.48.0 이상에서만 지원한다(major*1000+minor로 비교).
if command -v fzf &>/dev/null && ! typeset -f fzf-history-widget >/dev/null 2>&1; then
  _fzf_ver=$(fzf --version 2>/dev/null | awk '{split($1, v, "."); print v[1] * 1000 + v[2]}')
  if [ -n "$_fzf_ver" ] && [ "$_fzf_ver" -ge 48 ] 2>/dev/null; then
    eval "$(fzf --zsh)"
  fi
  unset _fzf_ver
fi

# --- [기타] ---
alias ap='ansible-playbook'
alias myip='curl -s ifconfig.me'
alias src='source ~/.zshrc'

# 머신별 설정과 시크릿(Git 추적 제외)
[ -f ~/.zshrc.local ] && source ~/.zshrc.local
