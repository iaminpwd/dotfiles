#!/usr/bin/env bash
# pfc-iac-checks.sh - pre-flight-check.sh 의 IaC 검증 모듈 (Terraform/SAM/Ansible/Helm/K8s Manifest)
# 970줄이던 pre-flight-check.sh 를 도메인별로 분리한 것 중 하나(다른 하나는
# pfc-quality-checks.sh). 오케스트레이션(main, 인자 파싱, 캐싱)과 GLOBAL_* 전역 상태는
# pre-flight-check.sh 에 그대로 남아있고, 이 파일은 source 되어 그 전역 상태
# (PFC_SCRIPT_DIR, GLOBAL_TARGET_TF_FILES, tf_cache_status 등)를 그대로 공유한다.
# bin/linters/*.sh 처럼 별도 프로세스로 분리하지 않은 이유는, 이 함수들이 캐싱/대상
# 목록 같은 pre-flight-check.sh 의 전역 상태를 공유해야 해서 서브프로세스로 떼어내면
# 그 상태를 매 호출마다 env/인자로 재직렬화해야 하기 때문이다.
#
# [주의] source 전용 라이브러리이므로 호출자의 셸 옵션을 보존하기 위해 set -euo pipefail을 선언하지 않습니다.

# 2. Terraform Validation
validate_terraform() {
  # 검증 대상 중 .tf 파일만 검사 (fmt/validate는 디렉토리 단위 동작이므로 실행 여부만 결정)
  local tf_files=("${GLOBAL_TARGET_TF_FILES[@]}")

  if [ "${PFC_PROFILE:-full}" = "stop" ]; then
    # .tf 외에 변수·JSON 구성 변경 시에도 해당 Terraform root를 재검증한다.
    # 별도 .tflint.hcl 도구 설정만 바뀐 경우에는 구성 root가 아닐 수 있으므로 제외한다.
    # 커밋/CI용 full의 기존 대상 범위는 그대로 유지한다.
    tf_files=("${GLOBAL_TARGET_TF_STOP_FILES[@]}")
  fi

  if [ "${#tf_files[@]}" -gt 0 ] && [ -n "${tf_files[0]}" ]; then
    log_info "--- Step: Terraform Validation ---"

    # 스테이징 영역 캐시 확인 (staged 모드 전용. 워킹트리 모드에서는 GLOBAL_CACHE_ENABLED=0)
    case "$(tf_cache_status)" in
    empty)
      log_info "[INFO] No staged Terraform changes detected. Skipping Terraform validation (Cache hit - empty)."
      return 0
      ;;
    cached)
      log_info "[INFO] Staged Terraform configuration is unchanged. Skipping Terraform validation (Cache hit)."
      return 0
      ;;
    esac
    if ! has_tool terraform; then
      echo "[ERROR] terraform CLI is required but not installed." >&2
      return 1
    fi

    log_info "Running terraform fmt check..."
    # shfmt와 동일하게 루프 밖에서 일괄 포맷 체크 (프로세스 오버헤드 절감).
    # terraform fmt -check는 포맷이 안 맞는 파일명을 자체적으로 stdout에 출력하므로
    # 파일별 개별 echo 없이도 어떤 파일이 문제인지 그대로 드러난다.
    local tf_fmt_targets=()
    for tf in "${tf_files[@]}"; do
      [ -z "$tf" ] && continue
      case "$tf" in
      *.tf | *.tf.json | *.tfvars | *.tfvars.json) tf_fmt_targets+=("$tf") ;;
      esac
    done
    if [ "${#tf_fmt_targets[@]}" -gt 0 ] && ! terraform fmt -check "${tf_fmt_targets[@]}"; then
      echo "❌ [ERROR] terraform fmt 포맷이 맞지 않아 커밋이 중단되었습니다. 'terraform fmt -recursive'로 정리한 뒤 다시 시도하세요." >&2
      return 1
    fi

    log_info "Running terraform validate (offline initialization)..."
    # pre-flight-check.sh 는 실행 초기에 저장소 루트로 cd 한다. 따라서 여기서 CWD만
    # init/validate 하면 infra/dev/main.tf 같은 하위 Terraform root는 fmt만 받고
    # 의미 검증을 전혀 받지 않는다. 대상 .tf가 속한 디렉터리를 중복 없이 모아 각각
    # 독립적인 Terraform root로 검증한다. explicit 모드의 절대경로도 -chdir가 그대로
    # 처리하므로 staged/changed/all/explicit의 경로 표현 차이도 흡수된다.
    local tf_validate_dirs=() tf_dir existing found
    for tf in "${tf_files[@]}"; do
      [ -z "$tf" ] && continue
      tf_dir=$(dirname "$tf")
      found=0
      for existing in "${tf_validate_dirs[@]:-}"; do
        [ "$existing" = "$tf_dir" ] && found=1 && break
      done
      [ "$found" -eq 1 ] || tf_validate_dirs+=("$tf_dir")
    done

    for tf_dir in "${tf_validate_dirs[@]}"; do
      log_info "Validating Terraform root: $tf_dir"
      if [ "${PFC_PROFILE:-full}" = "stop" ]; then
        # 변수 파일·TFLint 설정만 바뀐 경우에도 해당 root에 실제 구성이 있어야 한다.
        # 설정 없는 디렉터리를 검사 성공으로 기록하지 않는다.
        local root_tf_files=("$tf_dir"/*.tf "$tf_dir"/*.tf.json)
        local root_configured=0 root_file
        for root_file in "${root_tf_files[@]}"; do
          [ -f "$root_file" ] && root_configured=1 && break
        done
        if [ "$root_configured" -ne 1 ]; then
          echo "[ERROR] Terraform 설정 파일이 없는 디렉터리입니다: $tf_dir" >&2
          return 1
        fi
      fi
      if [ ! -d "$tf_dir/.terraform" ]; then
        if ! terraform -chdir="$tf_dir" init -backend=false -input=false >/dev/null; then
          echo "❌ [ERROR] terraform init 초기화에 실패하여 커밋이 중단되었습니다: $tf_dir" >&2
          return 1
        fi
      fi
      if ! terraform -chdir="$tf_dir" validate; then
        echo "❌ [ERROR] terraform validate 검증에 실패하여 커밋이 중단되었습니다: $tf_dir" >&2
        return 1
      fi
    done

    if has_tool tflint; then
      log_info "Running tflint..."
      if [ -f ".tflint.hcl" ] || [ -f "$HOME/.tflint.hcl" ]; then
        tflint --init || true
      fi
      # Terraform root는 파일의 dirname 단위인데, repo root에서 bare tflint
      # 한 번만 실행하면 infra/dev 같은 하위 root가 누락된다. validate와 같은
      # 디렉터리 집합을 사용하며, 로컬 설정이 없으면 repo 공통 설정을 적용한다.
      local tflint_args=()
      for tf_dir in "${tf_validate_dirs[@]}"; do
        tflint_args=(--chdir="$tf_dir")
        if [ -f "$tf_dir/.tflint.hcl" ] && [ "$tf_dir" != "." ]; then
          tflint --chdir="$tf_dir" --init || true
        elif [ -f "$REPO_ROOT/.tflint.hcl" ]; then
          tflint_args+=(--config="$REPO_ROOT/.tflint.hcl")
        fi
        log_info "Linting Terraform root: $tf_dir"
        if ! tflint "${tflint_args[@]}"; then
          echo "❌ [ERROR] tflint 정적 분석에서 지적 사항이 발견되어 커밋이 중단되었습니다: $tf_dir" >&2
          return 1
        fi
      done
    else
      if [ "${PFC_PROFILE:-full}" = "stop" ]; then
        echo "[ERROR] AI Stop Terraform 검증에 필요한 tflint를 사용할 수 없습니다." >&2
        return 1
      fi
      log_info "[WARNING] tflint is not installed. Skipping static analysis."
    fi

    if has_tool checkov; then
      # tflint가 잡지 못하는 보안 오구성(Security Misconfiguration) 검사
      # OSS checkov는 심각도 필터가 미지원되어, 하나라도 지적 시 커밋이 중단됨
      log_info "Running checkov (Terraform security misconfiguration scan)..."
      # --skip-path: 의도적 위반을 담은 회귀 테스트 픽스처 제외. 예전엔 dotfiles 전용
      # 경로 4개(contexts/<스킬>/tests/fixtures)를 하나씩 나열했는데, 이 검증기는 전역
      # 훅으로 임의 저장소에서 도는 범용 코드라 남의 저장소엔 맞지 않는 데다,
      # fixtures-conftest / fixtures-sam 처럼 접미사가 붙은 실제 픽스처 디렉토리
      # (전체 21개 중 12개)는 어디에도 안 걸려 그대로 스캔되고 있었다. checkov의
      # --skip-path는 부분 일치라 이 한 패턴이 중첩 경로와 접미사형을 모두 덮는다
      # (실측: contexts/aws/tests/fixtures, contexts/k8s/tests/fixtures-conftest 둘 다 제외).
      if [ "${PFC_PROFILE:-full}" = "stop" ]; then
        local checkov_dir
        for checkov_dir in "${tf_validate_dirs[@]}"; do
          log_info "Scanning Terraform root with Checkov: $checkov_dir"
          if ! checkov --directory "$checkov_dir" --framework terraform --compact --quiet --soft-fail-on LOW,MEDIUM --skip-path 'tests/fixtures'; then
            echo "[ERROR] Checkov Terraform 검사 실패: $checkov_dir" >&2
            return 1
          fi
        done
      else
        if ! checkov --directory . --framework terraform --compact --quiet --soft-fail-on LOW,MEDIUM --skip-path 'tests/fixtures'; then
          echo "❌ [ERROR] checkov에서 보안 오구성이 발견되어 커밋이 중단되었습니다." >&2
          return 1
        fi
      fi
    else
      if [ "${PFC_PROFILE:-full}" = "stop" ]; then
        echo "[ERROR] AI Stop Terraform 검증에 필요한 checkov를 사용할 수 없습니다." >&2
        return 1
      fi
      log_info "[WARNING] checkov is not installed. Skipping IaC security misconfiguration scan."
    fi

    if [ -f "$PFC_SCRIPT_DIR/../linters/db-sg-checker.sh" ]; then
      log_info "Running DB SG architecture check..."
      if ! bash "$PFC_SCRIPT_DIR/../linters/db-sg-checker.sh" .; then
        echo "❌ [ERROR] DB 보안 그룹 아키텍처 위반(Web/WAS SG 미지정)으로 커밋이 중단되었습니다." >&2
        return 1
      fi
    fi

    log_info "[SUCCESS] Terraform validation passed."
  fi
}

# 3. AWS SAM Validation
validate_sam() {
  # 서브디렉토리 템플릿 탐지를 위해 git pathspec을 활용해 스테이징된 파일 스캔
  local sam_templates=()
  mapfile -d '' -t sam_templates < <(filter_target_files '*template.yaml' '*template.yml')

  if [ "${#sam_templates[@]}" -eq 0 ] || [ -z "${sam_templates[0]}" ]; then
    return 0
  fi

  if ! has_tool sam; then
    log_info "--- Step: AWS SAM Validation ---"
    log_info "[WARNING] SAM templates found but sam CLI is not installed."
    return 0
  fi

  log_info "--- Step: AWS SAM Validation ---"
  for tpl in "${sam_templates[@]}"; do
    [ -z "$tpl" ] && continue
    log_info "Validating SAM template: $tpl"
    if ! sam validate --template-file "$tpl"; then
      echo "❌ [ERROR] SAM 템플릿 검증에 실패하여 커밋이 중단되었습니다: $tpl" >&2
      return 1
    fi
  done
  log_info "[SUCCESS] SAM template validation passed."
}

# 4. Ansible Validation
validate_ansible() {
  # 서브디렉토리 구성 지원을 위해 글롭(*)을 사용하여 Ansible 파일 스캔
  local ansible_files=() staged_roles=()
  mapfile -d '' -t ansible_files < <(filter_target_files '*playbook*.yml' '*playbook*.yaml' '*site.yml' '*site.yaml')
  mapfile -d '' -t staged_roles < <(filter_target_files '*roles/*')

  if { [ "${#ansible_files[@]}" -gt 0 ] && [ -n "${ansible_files[0]}" ]; } || { [ "${#staged_roles[@]}" -gt 0 ] && [ -n "${staged_roles[0]}" ]; }; then
    log_info "--- Step: Ansible Validation ---"
    if has_tool ansible-playbook && [ "${#ansible_files[@]}" -gt 0 ] && [ -n "${ansible_files[0]}" ]; then
      for pf in "${ansible_files[@]}"; do
        [ -z "$pf" ] && continue
        log_info "Checking ansible syntax: $pf"
        if ! ansible-playbook --syntax-check "$pf"; then
          echo "❌ [ERROR] Ansible 플레이북 문법 검사에 실패하여 커밋이 중단되었습니다: $pf" >&2
          return 1
        fi
      done
    fi
    if has_tool ansible-lint; then
      log_info "Running ansible-lint..."
      # ansible-lint.yml이 ansible/ 하위(비표준 위치)에 있어 -c 없이 실행하면
      # auto-discovery가 안 돼 exclude_paths/offline 설정이 무시된다 -> -c로 명시 지정.
      # (참고: 과거 .config/ansible-lint.yml 위치는 auto-discovery 대상이라 -c가 불필요했음)
      # 단, 그 배치는 이 저장소 고유라 파일이 실재할 때만 -c를 붙인다. 이 검증기는 전역
      # core.hooksPath 훅이라 dotfiles 밖 임의 저장소에서도 도는데, 무조건 넘기면 그쪽에서는
      # ansible-lint가 "Config file not found"로 죽고 그 종료 코드가 아래에서 "지적 사항
      # 발견"으로 보고돼 무관한 커밋이 영구 차단된다 — 원인과 메시지가 어긋나 사용자는
      # --no-verify 말고는 손쓸 방법이 없다(실측: playbook.yml 하나뿐인 저장소에서 재현).
      # 없으면 ansible-lint 자신의 auto-discovery(.ansible-lint 등)에 맡긴다.
      # ansible-lint는 실행 중 CWD에 .ansible/ 캐시를 만들어 두고 스스로 치우지 않는다.
      # 그렇다고 무조건 rm -rf 하면 안 된다: 이 검증기는 전역 core.hooksPath 훅을 통해
      # ~/workspace 하위의 임의 저장소에서도 도는데, .ansible/ 은 우리 전용 경로가 아니라
      # `ansible-galaxy collection install -p .ansible` 로 프로젝트 로컬 컬렉션을 두는
      # 실제 관례가 있는 경로다. 소유권 검증 없이 지우면 사용자 데이터를 확인 없이
      # 날린다 — prune-orphan-skills.sh(전부 심볼릭 링크일 때만 삭제)와
      # stow-backup.sh(실제 디렉토리는 절대 미접촉)가 방어하는 "공유 경로를 우리 것으로
      # 오판"과 정확히 같은 클래스의 버그다. 실행 전부터 있었다면 우리가 만든 게 아니므로
      # 그대로 보존하고, 우리가 만들었을 때만 치운다.
      local ansible_cache_owned=0
      [ -e ".ansible" ] || ansible_cache_owned=1

      local lint_cmd=(ansible-lint)
      if [ -f "ansible/ansible-lint.yml" ]; then
        lint_cmd=(ansible-lint -c ansible/ansible-lint.yml)
      fi
      local lint_rc=0
      # Stop에서는 변경된 플레이북·롤 파일만 린트한다. 전체 탐색은 full에 남긴다.
      # 롤 안의 비-YAML 파일(.j2, files/*.sh 등)은 ansible-lint가 개별 대상으로 다루지
      # 못하므로 해당 롤 디렉터리로 바꿔 넘긴다.
      if [ "${PFC_PROFILE:-full}" = "stop" ]; then
        local role_targets=() role_file role_dir seen_dirs=" "
        for role_file in "${staged_roles[@]}"; do
          [ -z "$role_file" ] && continue
          case "$role_file" in
          *.yml | *.yaml) role_targets+=("$role_file") ;;
          *)
            role_dir=$(printf '%s\n' "$role_file" | sed -E 's#^(.*roles/[^/]+)/.*$#\1#')
            case "$seen_dirs" in *" $role_dir "*) continue ;; esac
            seen_dirs+="$role_dir "
            [ -d "$role_dir" ] && role_targets+=("$role_dir")
            ;;
          esac
        done
        lint_cmd+=("${ansible_files[@]}" "${role_targets[@]}")
      fi
      "${lint_cmd[@]}" || lint_rc=$?

      if [ "$ansible_cache_owned" -eq 1 ]; then
        rm -rf .ansible
      fi

      if [ "$lint_rc" -ne 0 ]; then
        echo "❌ [ERROR] ansible-lint 지적 사항이 발견되어 커밋이 중단되었습니다." >&2
        return 1
      fi
      log_info "✅ ansible-lint passed."
    else
      log_info "[WARNING] ansible-lint is not installed. Skipping lint validation."
    fi
  fi
}

# 5. K8s Helm Validation
validate_helm() {
  # 서브디렉토리 차트 탐지를 위해 글롭(*) pathspec으로 스테이징된 Helm 관련 파일 스캔
  local helm_changed=()
  # 'templates/*' 를 '*/templates/*' 와 함께 둔다. 후자는 앞에 슬래시를 요구해서 저장소
  # 루트에 놓인 templates/ 를 한 건도 잡지 못한다(차트 저장소에서 가장 흔한 배치다).
  mapfile -d '' -t helm_changed < <(filter_target_files '*Chart.yaml' '*values.yaml' '*/templates/*' 'templates/*')
  if [ "${#helm_changed[@]}" -eq 0 ] || [ -z "${helm_changed[0]}" ]; then
    return 0
  fi

  if ! has_tool helm; then
    log_info "--- Step: Helm Chart Validation ---"
    log_info "[WARNING] Chart.yaml found but helm CLI is not installed."
    return 0
  fi

  # 비교 기준을 저장소 상대경로 한쪽으로 맞춘다. filter_target_files 는 explicit 모드에서
  # 절대경로를 돌려주는데(pre-flight-check.sh 의 parse_target_args — 호출 시점 CWD 기준으로
  # 해석해야 해서 그렇다), 아래 차트 디렉토리 판정은 git ls-files 가 주는 상대경로와
  # 접두사를 맞춰 보는 구조라 절대경로가 섞이면 어떤 차트도 매치되지 않는다. 그러면
  # chart_dirs 가 0건이 되어 helm lint 를 한 번도 돌리지 않은 채 조용히 통과한다
  # (실측: 같은 깨진 차트가 staged/--changed 에서는 exit 1 인데 explicit 에서는 "Step: Helm
  # Chart Validation" 줄조차 없이 exit 0 — explicit 는 예전 편집 훅이 AI 편집
  # 1회마다 쓰는 경로다). 이 저장소가 반복해서 제거해 온 무검증 초록불과 같은 클래스다.
  local hf_idx
  for hf_idx in "${!helm_changed[@]}"; do
    helm_changed[hf_idx]="${helm_changed[hf_idx]#"$REPO_ROOT/"}"
  done

  # 변경된 파일들이 속한 차트 디렉토리(Chart.yaml이 있는 저장소 내 위치)를 중복 없이 수집
  local chart_files=() chart_dirs=() cf d found existing
  mapfile -d '' -t chart_files < <(git ls-files -z -- '*Chart.yaml' 2>/dev/null)
  # Explicit/--changed/--all에서는 새 Chart.yaml이 아직 git add 전일 수 있다.
  # 변경 파일의 부모를 따라 올라가 실제 존재하는 가장 가까운 차트를 수집한다.
  # 이는 Chart.yaml 자체뿐 아니라 새 차트의 templates/ 파일을 지목한 경우도
  # 포함하며, 루트(.)에서 탐색을 멈춰 저장소 밖의 차트를 건드리지 않는다.
  local candidate
  for cf in "${helm_changed[@]}"; do
    # explicit 파일이 저장소 밖에 있을 수 있다. 이 검증기는 repo의 차트
    # 탐색만 담당하며, 외부 절대 경로의 부모 디렉터리로는 올라가지 않는다.
    [[ "$cf" == /* ]] && continue
    candidate=$(dirname "$cf")
    while :; do
      if [ -f "$candidate/Chart.yaml" ]; then
        chart_files+=("$candidate/Chart.yaml")
        break
      fi
      [ "$candidate" = "." ] && break
      candidate=$(dirname "$candidate")
    done
  done
  for cf in "${chart_files[@]}"; do
    [ -z "$cf" ] && continue
    d=$(dirname "$cf")
    # 저장소 루트에 놓인 차트는 dirname 이 "." 라, 그대로 이어붙이면 비교 대상이
    # "./Chart.yaml" 과 "./*" 가 된다. git 이 돌려주는 경로에는 그 "./" 접두사가 없어
    # 두 비교가 모두 빗나가고, 루트 차트만 helm lint 를 한 번도 받지 못한 채 조용히
    # 통과했다(실측: 같은 차트를 sub/ 로 옮기면 found=1, 루트에 두면 found=0).
    # 접두사를 먼저 정규화해 루트("")와 하위("<dir>/")를 같은 식으로 다룬다.
    local prefix
    if [ "$d" = "." ]; then prefix=""; else prefix="$d/"; fi
    found=0
    for hf in "${helm_changed[@]}"; do
      [ "$hf" = "${prefix}Chart.yaml" ] && found=1 && break
      [[ "$hf" == "$prefix"* ]] && found=1 && break
    done
    [ "$found" -eq 0 ] && continue
    for existing in "${chart_dirs[@]:-}"; do
      [ "$existing" = "$d" ] && found=2 && break
    done
    [ "$found" -eq 2 ] && continue
    chart_dirs+=("$d")
  done

  if [ "${#chart_dirs[@]}" -eq 0 ]; then
    return 0
  fi

  log_info "--- Step: Helm Chart Validation ---"
  for d in "${chart_dirs[@]}"; do
    log_info "Linting chart: $d"
    if ! helm lint "$d"; then
      echo "❌ [ERROR] Helm lint 지적 사항이 발견되어 커밋이 중단되었습니다: $d" >&2
      return 1
    fi
  done
  log_info "[SUCCESS] Helm lint passed."
}

# 6. Raw K8s Manifest Validation
validate_k8s_manifests() {
  # main()에서 1회만 조회한 스테이징 YAML 목록을 재사용 (validate_yaml과 중복 git diff 호출 최소화)
  local staged_yaml=("${GLOBAL_TARGET_YAML_FILES[@]}")

  # Helm 차트의 templates/ 하위는 Go 템플릿이 혼재되어 YAML 검증에서 제외 (helm lint 위임)
  local k8s_manifests=()
  for f in "${staged_yaml[@]}"; do
    [ -z "$f" ] && continue
    [[ "$f" == templates/* || "$f" == */templates/* ]] && continue
    [ -f "$f" ] || continue
    grep -qE "^kind:" "$f" 2>/dev/null && k8s_manifests+=("$f")
  done

  if [ "${#k8s_manifests[@]}" -gt 0 ] && [ -n "${k8s_manifests[0]}" ]; then
    log_info "--- Step: K8s Manifest Validation ---"
    if has_tool kube-linter; then
      log_info "Running kube-linter for all manifests..."
      if ! kube-linter lint "${k8s_manifests[@]}"; then
        echo "❌ [ERROR] kube-linter 지적 사항이 발견되어 커밋이 중단되었습니다." >&2
        return 1
      fi
      log_info "[SUCCESS] kube-linter passed."
    elif has_tool kubectl; then
      log_info "Running kubectl --dry-run (client-side) for manifest validation..."
      for mf in "${k8s_manifests[@]}"; do
        [ -z "$mf" ] && continue
        echo "Validating: $mf"
        if ! kubectl apply --dry-run=client -f "$mf" 2>&1; then
          echo "❌ [ERROR] kubectl dry-run 검증에 실패하여 커밋이 중단되었습니다: $mf" >&2
          return 1
        fi
      done
      log_info "[SUCCESS] kubectl dry-run validation passed."
    else
      log_info "[WARNING] K8s manifests found but neither kube-linter nor kubectl is installed."
    fi
  fi
}
