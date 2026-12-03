# Bin Utilities & Hooks Catalog

`bin/` 디렉토리는 로컬 개발 환경 구성, 사전 안전성 검증(Pre-Flight Check), AI 에이전트 훅과 회귀 검증을 지원하는 **모듈화된 쉘 스크립트 도구함**입니다.

---

## 디렉토리 구조

```text
bin/
├── hooks/        # Pre-flight 검증, AI 에이전트 PostToolUse·Stop 훅
├── linters/      # 마크다운 룰북, 시맨틱 커밋, 멱등성 등 정적 분석 린터
├── utils/        # 설치·Stow 백업, 훅 병합, 색인 생성, 편집 이력 유틸리티
└── lib/          # 스크립트 공용 탐색 및 헬퍼 라이브러리
```

---

## 카테고리별 주요 스크립트 명세

### 1. `hooks/` (이벤트 훅 & 파이프라인)

| 스크립트 | 역할 및 핵심 기능 | 실행 예시 |
|---|---|---|
| **`pre-flight-check.sh`** | 스테이징/수정된 파일 종류에 맞춰 `shellcheck`, `tflint`, `checkov`, `ansible-lint`, `hadolint`, `trivy`, `infracost` 등을 통합 실행하는 고성능 검증 훅 | `bin/hooks/pre-flight-check.sh` |
| **`run-suite.sh`** | AI 에이전트의 토큰 폭주를 막기 위해 통과한 검증 항목을 `-> [✓] <경로>` 한 줄로 접고 실패 시 원형 로그를 보존하는 검증 래퍼 | `bin/hooks/run-suite.sh` |
| **`agent-edits-hook.sh`** | Claude Code 및 Antigravity가 파일을 변경할 때마다 `.agent-state/edits.log`에 편집 시각·파일 경로·도구를 기록하는 PostToolUse 훅(내용은 기록하지 않음) | (에이전트 훅 자동 호출) |
| **`qnotch-bridge-hook.sh`** | WSL의 Claude Code 세션 상태를 Windows 노치 앱 QNotch로 전달하는 훅 래퍼. 본체는 `qnotch-bridge.py`이며 Windows Claude 설정에 QNotch가 등록한 실행 파일을 찾아 호출하고, 백그라운드 서브에이전트로 생기는 잘못된 '완료' 표시를 보정. WSL에서만 등록·동작 | (에이전트 훅 자동 호출) |
| **`pre-flight-gate-hook.sh`** | Stop 시 마지막 성공 검증 이후 내용이 달라졌을 때만 pre-flight(stop 프로필)·prompt-lint·테스트 등록·핵심 회귀를 실행하는 Stop 게이트 | (에이전트 Stop 훅 자동 호출) |
| **`agent-stop-adapter.sh`** | Codex·Antigravity Stop 페이로드를 Claude Stop 게이트 형식으로 변환해 같은 엔진을 호출 | (에이전트 Stop 훅 자동 호출) |
| **`stop-regression-check.sh`** | 변경 파일에 대응하는 핵심 회귀 테스트만 골라 실행(`--list`로 선택 결과만 출력). `just check-changed`의 본체 | `just check-changed` |
| **`plugins/`** | 워크스페이스 전용 린터(`kyverno`, `pluto` 등)를 자동 탐색하여 위임 실행하는 동적 플러그인 디렉토리 | (내부 위임 호출) |

---

### 2. `linters/` (정적 분석 & 컨벤션 검증)

| 스크립트 | 역할 및 핵심 기능 | 실행 예시 |
|---|---|---|
| **`prompt-lint.sh`** | 프롬프트 참조 링크·코드펜스·dangling 경로·색인·라우팅 정합성을 검사하고 orphan reference·README 개수 불일치를 경고 | `bin/linters/prompt-lint.sh` |
| **`semantic-commit-lint.sh`** | 스테이징 파일이 여러 최상위 디렉터리에 걸치면 Atomic Commit 위반 가능성을 경고(항상 exit 0, 메시지 규약은 검사하지 않음). `commit-msg` 훅이 호출 | `bin/linters/semantic-commit-lint.sh $(git diff --cached --name-only)` |
| **`idempotency-check.sh`** | 셸 스크립트를 정적 분석해 가드 없는 append(`>>`/`tee -a`)를 경고 (재실행 시 설정이 중복 증식하는 비멱등 패턴 탐지). 파일 인자를 받으며, 인자가 없으면 아무것도 하지 않음 | `bin/linters/idempotency-check.sh <파일...>` 또는 `just check-idempotency <파일>` |
| **`container-hardening-gate.sh`** | 컨테이너 이미지 및 Dockerfile non-root/distroless 하드닝 검증 게이트 | `bin/linters/container-hardening-gate.sh <Dockerfile 경로 또는 이미지 이름>` |
| **`db-sg-checker.sh`** | IaC 코드 내 DB 보안그룹 인바운드가 인터넷 전체(0.0.0.0/0·::/0)에 열렸는지 검증 (포트 범위·`protocol = "-1"` 로 DB 포트를 포함해 여는 형태 포함) | `bin/linters/db-sg-checker.sh` |
| **`test-coverage-check.sh`** | 개별 회귀 테스트 자동 탐색 결과와 도메인 `tests/run.sh --list` 일치 여부, 빠진 실행기와 숨겨지는 SKIP 안내를 검사. 기존 이름은 호환용이며 실제 커버리지 측정은 아님 | `bin/linters/test-coverage-check.sh` |

---

### 3. `utils/` (운영 & AI 자율 관리 유틸리티)

| 스크립트 | 역할 및 핵심 기능 | 실행 예시 |
|---|---|---|
| **`record-provenance.sh`** | 파일 변경 시 근거 룰북 및 수정 목적 1줄을 `.agent-state/edits.log`에 기록 | `bin/utils/record-provenance.sh <file> <rule_source> <purpose>` |
| **`merge-agent-hooks.sh`** | Claude Code·Antigravity·Codex의 편집 이력·Stop 훅과 WSL 전용 QNotch 브리지 훅 설정을 안전하게 병합 (`DOTFILES_FORCE_WSL=0/1`로 WSL 판정 고정 가능) | `bin/utils/merge-agent-hooks.sh` |
| **`run-setup.sh`** | 시스템 sudo 정책 변경 없이 Ansible 설치·dry-run 실행 | `bash bin/utils/run-setup.sh --check` |
| **`stow-backup.sh`** | Stow 소스 유형·ignore 규칙·충돌을 사전 확인하고 기존 사용자 파일을 안전하게 백업하는 진입점 | (bootstrap/Ansible 내부 호출) |
| **`stow-filter-inventory.pl`** | GNU Stow의 ignore 규칙을 적용해 실제 배포 대상만 추출. 백업 대상과 설치 대상이 어긋나는 것을 방지 | (`stow-backup.sh` 및 안전 설치기 내부 호출) |
| **`stow-safe-backup.py`** | 심볼릭 링크 부모 경로를 추적하지 않고 충돌 항목을 백업하며 일반 파일의 독립된 백업 사본을 보존 | (`stow-backup.sh` 내부 호출) |
| **`stow-safe-install.py`** | 디렉터리 파일 디스크립터와 `O_NOFOLLOW`로 기존 사용자 항목을 덮어쓰지 않고 설정 파일 링크 설치 | (bootstrap/Ansible 내부 호출) |
| **`stow-safe-role-init.py`** | Ansible Stow 역할 실행 전 mise 설정 부모 디렉터리와 기존 관리 링크를 안전하게 준비 | (Ansible 내부 호출) |
| **`safe-link-backup.py`** | AI 에이전트 룰·훅 링크 갱신 시 기존 파일·외부 링크를 충돌 없는 이름으로 백업 (`--link-pairs` 지원) | (Ansible 내부 호출) |
| **`install-mise.sh`** | mise 설치 스크립트를 공식 GPG 키 지문으로 검증한 뒤 고정 버전으로 설치(bootstrap·CI 공용) | (bootstrap/CI 내부 호출) |
| **`generate-context-index.sh`** | `contexts/` 워크스페이스 색인을 생성. 실패 시 기존 파일을 지우지 않도록 `just docs-index`로 실행 | `just docs-index` |
| **`prune-orphan-skills.sh`** | 글로벌 스킬 레지스트리에서 `contexts/`에 더 이상 없는 고아 스킬 폴더를 정리 | (Ansible ai_agent 롤 내부 호출) |
| **`broken-symlink-detector.sh`** | 홈 디렉토리(깊이 5)의 끊긴(Broken) 심볼릭 링크 탐지 — **수동 진단 전용**. 어떤 훅·게이트에서도 자동 호출하지 않는다: 판정 대상이 저장소가 아니라 `$HOME` 전체라, 이 저장소와 무관한 링크 하나가 임의 저장소의 커밋을 막게 된다. 스킬 정리(`prune-orphan-skills.sh`) 후 잔재 확인용으로 직접 실행할 것 | `bin/utils/broken-symlink-detector.sh` |

---

### 4. `lib/` (공통 라이브러리)

| 스크립트 | 역할 및 핵심 기능 |
|---|---|
| **`tool-probe.sh`** | 시스템 상에 필요한 CLI 도구의 존재 여부 탐색 및 실행 가능 경로 반환 |
| **`git-relpath.sh`** | 파일 경로를 realpath로 정규화하고 소속 git 저장소 루트를 조회 (agent-edits-hook.sh/record-provenance.sh 공용) |
| **`script-init.sh`** | 저장소 루트 판정·이동과 QUIET 모드 로깅(`log_info`) 공용 헬퍼 |
| **`jq-resolve.sh`** | HOME을 격리한 테스트·훅에서도 실행 가능한 jq 바이너리를 찾아 반환 |
| **`plugin-targets.sh`** | `hooks/plugins/` 위임 검증기의 검사 대상 수집(수집 실패를 전파) |
| **`pfc-iac-checks.sh`**, **`pfc-quality-checks.sh`** | `pre-flight-check.sh`가 source하는 IaC·코드 품질/보안 검증 모듈 |

---

## 설계 및 작동 원칙
1. **SSOT 검증 호출**: 개별 저장소에 훅 스크립트 복사본을 두지 않고 `~/dotfiles/bin/`의 정본 스크립트를 직접 실행합니다.
2. **AI 토큰 최적화**: 모든 실행 결과는 성공 시 출력을 최소화하고 실패 시 원형 블랙박스를 남기도록 구성됩니다.
3. **독립 실행 및 멱등성**: 검사·유틸리티 스크립트는 `set -euo pipefail`로 보호됩니다. 에이전트 훅은 실패가 에이전트 세션을 깨지 않도록 의도적으로 `-e` 없이(`set -uo pipefail`) 실패를 직접 판정합니다.

## 유지·축소 판단

설치·백업 유틸리티는 bootstrap/Ansible에서, 라이브러리는 훅과 검증기에서 사용합니다.
`hooks/plugins/`는 파일명을 직접 인용하지 않아도 자동 탐색으로 실행되므로 참조 검색만으로 삭제하지 않습니다.
`broken-symlink-detector.sh`는 수동 진단 도구이므로 자동 호출이 없다는 이유로 제거하지 않습니다.
Stow 안전 설치용 Python·Perl 도구는 `bootstrap.sh`와 Ansible의 파일 보존 절차에 연결되어 있으므로 임의로 합치거나 제거하지 않습니다.
`bin/`과 `contexts/*/scripts/`는 `~/.local/bin`에 평탄화하지 않습니다. 훅·린터·유틸리티는 `~/dotfiles` 정본 경로로 호출하고, context script는 각 에이전트의 Skill asset 경로를 사용합니다. CI의 bootstrap 검증이 `~/.local/bin`에 dotfiles 소유 링크가 없는지 확인합니다.

폐기한 프롬프트 예외 마커 검사는 제거했습니다. 테스트 파일의 주석이나 호출 문자열만으로
커버리지를 추정하는 검사도 제거하고, 테스트 등록·SKIP 안내 검사와 실제 회귀 테스트를 유지합니다.

## 자동 실행 시점

`pre-flight-gate-hook.sh`는 Claude Stop의 기존 검증 엔진입니다. Antigravity Stop과 Codex Stop도 `agent-stop-adapter.sh`를 통해 동일한 엔진을 호출하며, 변경 내용 기반 성공 캐시와 문서·테스트 등록 캐시를 공유합니다.
Antigravity의 공식 글로벌 설정은 `~/.gemini/config/hooks.json`이며 Gemini CLI의 `AfterAgent`와는 별개입니다. 종료 이벤트는 `Stop`이고 검사 실패 시 `decision: "continue"`를 반환합니다. Codex는 `~/.codex/hooks.json`의 `Stop`을 사용하며 실패 시 `decision: "block"`을 반환해 새 후속 턴을 요청합니다.
Antigravity는 `fullyIdle=true`에서 검사하고 `terminationReason=model_stop`에서 실패하면 계속 실행하도록 요청합니다. 실행 단계가 한도에 도달하거나 오류로 종료된 경우에는 런타임이 계속할 수 없어 stderr에 경고가 남으며, 모델이 실패를 스스로 고칠 때까지 계속될 수 있으므로 필요시 사용자가 중단해야 합니다. `executionNum`은 Stop 재시도 횟수가 아니므로 안전장치로 사용하지 않습니다. Codex는 설정을 설치해도 자동 신뢰되지 않으므로 CLI의 `/hooks`에서 새 훅을 검토·신뢰해야 동작합니다. 플랫폼 CLI가 설치되지 않은 환경의 JSON 계약 회귀 테스트는 실제 이벤트 발생을 증명하지 않습니다.
Antigravity IDE에서 **WSL 연결로 작업하고 훅도 WSL에서 실행되는 환경**이라면 Windows PowerShell 브리지 없이 WSL의 `~/.gemini/config/hooks.json`에 등록된 명령이 `agent-stop-adapter.sh antigravity`를 직접 호출합니다. `bootstrap.sh` / `just setup`은 Linux 사용자 홈의 훅만 설치하며 Windows `%USERPROFILE%\.gemini\config\hooks.json`은 수정하지 않습니다. Antigravity IDE의 *Customizations > Hooks*에서 해당 Stop 훅이 실제 로드되는지 확인하십시오. **WSL 작업공간 연결 자체만으로 훅 실행 환경이 WSL임을 보장하지는 않습니다.** 만약 훅이 Windows 호스트에서 실행된다면 WSL의 글로벌 설정을 읽지 않을 수 있으며, 해당 경우 이 구성만으로 자동 Stop 검증을 보장하지 않습니다.
이전 버전의 Windows 브리지를 직접 설치했던 환경은 Windows 글로벌 훅 설정의 `pre-flight-stop-gate` 그룹에서 **dotfiles가 등록한 PowerShell 브리지 명령만** 제거하십시오. 다른 사용자 훅과 설정은 그대로 두어야 합니다.
검증 엔진은 기존과 동일하게 지원 범위(기본 dotfiles 및 `~/workspace`, 개별 옵트인 저장소) 바깥의 저장소와 변경 사항 없는 저장소를 검사하지 않습니다. 성공 캐시 적중도 무검증 재실행을 뜻하며 실제 앱의 자동 발생을 보증하는 근거가 아닙니다.
커밋은 `PFC_PROFILE=quick`, Stop은 `PFC_PROFILE=stop`, CI는 `PFC_PROFILE=full`을 사용합니다.
Stop은 변경 파일·Ansible 검사, Terraform 구성(.tf/.tf.json/.tfvars/.tfvars.json) 변경 시 해당 root의 fmt/validate/TFLint/Checkov, `stop-regression-check.sh`가 선택한 핵심 회귀 테스트를 실행하고 실패 로그·재현 명령을 AI에 반환합니다. Terraform Stop 검사에서는 도구 미설치를 실패로 처리하며, 다른 도메인의 전체 검사는 여전히 별도 정책입니다.
전체 보안 스캔은 full에서, 인프라·도메인 정책 검사는 `PFC_DOMAIN_CHECKS=1`을 명시할 때 실행합니다.

- `just check-changed`: 변경 영역의 핵심 회귀 테스트
- `just check-domain`: 인프라·도메인 정책을 포함한 검사
- `just verify`: 기본 검사와 전체 회귀 테스트
- `just verify-ci`: CI와 같은 검증(full 프로필 + 도메인 정책)

문서 린트의 게이트는 참조·색인·구문 정합성입니다.
도메인 도구의 전용 회귀 테스트는 해당 스위트를 명시적으로 실행하거나 CI의 전체 회귀에서 검증합니다.
pre-push 회귀 테스트는 `DOTFILES_PRE_PUSH=1 git push`로 선택할 수 있습니다. 훅 설정 갱신은 `merge-agent-hooks.sh`가 최종 JSON이 달라진 파일만 백업한 뒤 적용합니다.

### 변경 파일 → 회귀 테스트 확인

테스트의 이름이나 코드에 언급된 경로만으로 실제 검증 범위를 추측하지 않습니다. 자동 검증 진입점마다 적용 범위가 다릅니다.

| 실행 경로 | 트리거 | 자동 검증 범위 |
|---|---|---|
| Git `pre-commit` | 스테이징된 변경 | Git 인덱스 기준 TruffleHog(사용 가능할 때) + `PFC_PROFILE=quick`, 필요 시 프롬프트 린트. 일부 `bin/` 변경은 **회귀 테스트 실행 대신 안내**만 출력 |
| Claude/Codex/Antigravity `Stop` | 지원 저장소의 변경, 성공 캐시 미적중 | `PFC_PROFILE=stop`, 문서·등록 검사와 `stop-regression-check.sh`의 변경 파일 기반 테스트 선택 |
| 기본 `git push` | 별도 설정 없음 | 로컬 회귀 테스트는 실행하지 않음 |
| `DOTFILES_PRE_PUSH=1 git push` | push 범위의 변경 파일 | 관련 `contexts/*/tests/run.sh` 스위트. 저장소 핵심 공용 라이브러리 변경은 도메인 전체로 확대 |
| `just test` | 수동 실행 | `contexts/*/tests/run.sh` 전체 (pre-flight 정책 스캔과 별개) |
| `just verify` | 수동 실행 | Pre-flight `--all`, 프롬프트·테스트 등록 린트, 모든 도메인 회귀 테스트 |
| GitHub Actions CI | PR/push 등 | `just verify-ci`(full 프로필 + 도메인 정책) + 필요한 OS별 설치 스모크 |

`just verify`는 `just check-domain`의 완전한 대체 명령이 아닙니다. 로컬에서 CI와 같은 도메인 정책 검사를 원하면 `just verify-ci`를 사용합니다. `test-coverage-check.sh`는 **발견된 테스트와 실행기 등록**을 검사할 뿐, 각 소스 변경에 정확한 테스트가 연결됐다는 증명이나 분기 커버리지 측정은 하지 않습니다.

수정 후 선택되는 개별 테스트는 `bash bin/hooks/stop-regression-check.sh --list`로 미리 확인합니다. 실제로 사용되는 핵심 연결 관계는 다음과 같습니다.

| 소스 영역 | 보호해야 할 회귀 테스트 |
|---|---|
| `bin/utils/stow-safe-*.py`, `stow-filter-inventory.pl`, `ansible/roles/stow/` | Stow 백업·드리프트·포터빌리티·TOCTOU·실패 복구 |
| `ansible/roles/zsh/`, `stow/zsh/` | Zsh PATH 권한 경계·`--check`·초기화·활성화 |
| `ansible/roles/ai_agent/`, `merge-agent-hooks.sh` | 사용자 자산 백업, 훅 최초 설치·병합, 고아 스킬 안전 정리 |
| `.github/scripts/secret-history-scan.sh` | `test-ci-secret-history.sh` |
| `.github/scripts/assert-idempotent-ansible-recap.sh` | `test-bootstrap-idempotency-gate.sh` |
| `bin/hooks/plugins/`, 도메인 `scripts/` | `just test`·`just verify`·CI에서 각 도메인 `tests/run.sh` 검증. 선택적 pre-push는 관련 도메인을 선택하지만, **Stop 선택기는 도메인 플러그인을 의도적으로 제외** |
| `tests/lib/`, `bin/lib/` | 공용 실행기·테스트 라이브러리의 모든 소비자 (선택적 push에서는 전체 도메인 재검증) |

**매핑을 변경할 때:** 선택기 동작 테스트(`contexts/dotfiles/tests/test-stop-regression-check.sh` 및 `test-pre-push-hook.sh`)에 해당 변경 파일만 단독으로 바꾸는 픽스처를 추가하고, `--list`/실제 실행의 선택 범위를 확인하십시오. 신규 테스트 파일은 도메인의 `tests/run.sh --list`에도 나타나야 합니다.

**경로 해석 공용화 주의:** Git/AI 훅과 설치 도구는 저장소 루트 또는 `bin/lib/`를 알기 전에 자기 실행 파일의 심볼릭 링크를 해석해야 합니다. 이 초기 부트스트랩 함수까지 공용 라이브러리로 옮기면 라이브러리 위치를 찾기 위한 순환 의존성이 생길 수 있습니다. bootstrap 경로 해석은 작게 독립 유지하고, 위치가 결정된 뒤의 도구 탐색·대상 정규화·테스트 병렬화만 `bin/lib/` 및 `tests/lib/`를 재사용합니다.
