#!/usr/bin/env bash
# =============================================================================
# run.sh — 集群升級/Rollback 主入口腳本
#
# 用途：
#   讀取 global/define_procedure.yaml 取得服務升級順序，
#   依序執行 pre_processing → 各服務升級 → post_processing。
#   若必要服務(is_required: true)升級失敗，自動對已完成的服務執行 rollback。
#
# 使用方式：
#   ./run.sh upgrade                        # 升級所有服務
#   ./run.sh rollback                       # Rollback 所有服務（反向順序）
#   ./run.sh dry_run                        # 模擬升級，不實際異動
#   ./run.sh upgrade --service=fixo-web     # 只升級指定服務
#   ./run.sh rollback --service=storage     # 只 rollback 指定服務
#
# 產生/維護者：CI 人員
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TIMESTAMP="$(date +"%Y%m%d_%H%M%S")"
LOG_FILE="${SCRIPT_DIR}/deploy_${TIMESTAMP}.log"

# --- Color codes ---
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

log()         { echo -e "[$(date +'%Y-%m-%d %H:%M:%S')] $*"               | tee -a "${LOG_FILE}"; }
log_success() { echo -e "[$(date +'%Y-%m-%d %H:%M:%S')] ${GREEN}[OK]${NC} $*"    | tee -a "${LOG_FILE}"; }
log_error()   { echo -e "[$(date +'%Y-%m-%d %H:%M:%S')] ${RED}[ERROR]${NC} $*"  | tee -a "${LOG_FILE}"; }
log_warn()    { echo -e "[$(date +'%Y-%m-%d %H:%M:%S')] ${YELLOW}[WARN]${NC} $*" | tee -a "${LOG_FILE}"; }
log_section() { echo -e "\n[$(date +'%Y-%m-%d %H:%M:%S')] ${CYAN}=== $* ===${NC}" | tee -a "${LOG_FILE}"; }

usage() {
  cat <<EOF
Usage: $0 <action> [options]

Actions:
  upgrade     升級所有服務（pre_processing → 各服務 upgrade → post_processing）
  rollback    Rollback 所有服務（反向順序，不執行 pre/post processing）
  dry_run     模擬升級，僅驗證不實際異動

Options:
  --service=<name>     只對指定服務執行（可用逗號分隔多個服務）
  --extra-vars=<vars>  傳入額外 Ansible 變數，格式：key=value
  --inventory=<path>   指定 inventory 檔案（預設：global/hosts.yaml）
  -h, --help           顯示此說明

Examples:
  $0 upgrade
  $0 rollback --service=fixo-web
  $0 upgrade --service=storage,fixo-web --extra-vars="force_upgrade=true"
  $0 dry_run
EOF
  exit 1
}

# --- 解析 define_procedure.yaml ---
# 輸出格式（每行一個服務）：
#   name:is_required:key1=val1,key2=val2
get_services_from_procedure() {
  python3 - <<'PYEOF'
import yaml, sys, os

procedure_file = os.path.join(os.environ.get('SCRIPT_DIR', '.'), 'global', 'define_procedure.yaml')
try:
    with open(procedure_file) as f:
        data = yaml.safe_load(f)
except FileNotFoundError:
    print(f"ERROR: {procedure_file} not found", file=sys.stderr)
    sys.exit(1)

services = data.get('upgrade', [])
if not services:
    print("ERROR: No services defined in upgrade section", file=sys.stderr)
    sys.exit(1)

for svc in services:
    name = svc.get('name', '')
    if not name:
        continue
    required = str(svc.get('is_required', False)).lower()

    # vars 支援 dict 格式 {key: value} 或 list 格式 [{key: value}, ...]
    raw_vars = svc.get('vars', {})
    if isinstance(raw_vars, list):
        # list of single-key dicts: [{k: v}, ...]
        vars_dict = {}
        for item in raw_vars:
            if isinstance(item, dict):
                vars_dict.update(item)
    elif isinstance(raw_vars, dict):
        vars_dict = raw_vars
    else:
        vars_dict = {}

    # 序列化為 "key=value key2=value2" 格式（空白以 ansible -e 傳入）
    vars_str = ' '.join(f"{k}={v}" for k, v in vars_dict.items() if v is not None)
    print(f"{name}:{required}:{vars_str}")
PYEOF
}

# --- 執行 ansible-playbook ---
run_playbook() {
  local playbook="$1"
  shift
  local extra_args=("$@")

  log "  ▶ ansible-playbook ${playbook} ${extra_args[*]:-}"
  ansible-playbook \
    -i "${INVENTORY}" \
    -e "release_dir=${SCRIPT_DIR}" \
    ${EXTRA_VARS:+-e "${EXTRA_VARS}"} \
    "${extra_args[@]:-}" \
    "${SCRIPT_DIR}/${playbook}" \
    2>&1 | tee -a "${LOG_FILE}"
  return "${PIPESTATUS[0]}"
}

# =============================================================================
# 解析參數
# =============================================================================
[[ $# -lt 1 ]] && usage

ACTION=""
SERVICE_FILTER=""
EXTRA_VARS=""
INVENTORY="${SCRIPT_DIR}/global/hosts.yaml"

for arg in "$@"; do
  case "$arg" in
    upgrade|rollback|dry_run) ACTION="$arg" ;;
    --service=*)    SERVICE_FILTER="${arg#--service=}" ;;
    --extra-vars=*) EXTRA_VARS="${arg#--extra-vars=}" ;;
    --inventory=*)  INVENTORY="${arg#--inventory=}" ;;
    -h|--help)      usage ;;
    *) log_error "未知參數：$arg"; usage ;;
  esac
done

[[ -z "$ACTION" ]] && usage

export SCRIPT_DIR
cd "${SCRIPT_DIR}"

# =============================================================================
# 載入並過濾服務清單
# =============================================================================
mapfile -t SERVICE_LINES < <(get_services_from_procedure)

declare -a SERVICES=()
declare -A SERVICE_REQUIRED=()
declare -A SERVICE_VARS=()    # 各服務從 define_procedure.yaml 繼承的 vars

IFS=',' read -ra FILTER_LIST <<< "${SERVICE_FILTER}"

for line in "${SERVICE_LINES[@]}"; do
  # 格式: name:is_required:key1=val1 key2=val2
  name="${line%%:*}"
  rest="${line#*:}"
  required="${rest%%:*}"
  svc_vars="${rest#*:}"

  # 若有 --service 過濾則只保留指定服務
  if [[ -n "$SERVICE_FILTER" ]]; then
    skip=true
    for f in "${FILTER_LIST[@]}"; do
      [[ "$f" == "$name" ]] && skip=false && break
    done
    [[ "$skip" == true ]] && continue
  fi

  SERVICES+=("$name")
  SERVICE_REQUIRED["$name"]="$required"
  SERVICE_VARS["$name"]="$svc_vars"
done

if [[ ${#SERVICES[@]} -eq 0 ]]; then
  log_error "找不到服務。請確認 define_procedure.yaml 或 --service 參數。"
  exit 1
fi

RELEASE_VERSION="$(cat "${SCRIPT_DIR}/version" 2>/dev/null || echo 'unknown')"

log_section "開始執行"
log "  Action  : ${ACTION}"
log "  Version : ${RELEASE_VERSION}"
log "  Services: ${SERVICES[*]}"
log "  Inventory: ${INVENTORY}"
log "  Log     : ${LOG_FILE}"

# =============================================================================
# ACTION: upgrade
# =============================================================================
if [[ "$ACTION" == "upgrade" ]]; then
  COMPLETED=()

  log_section "Pre-processing"
  if ! run_playbook "global/pre_processing.yaml"; then
    log_error "pre_processing.yaml 失敗，中止升級。"
    exit 1
  fi

  for SERVICE in "${SERVICES[@]}"; do
    log_section "Upgrading: ${SERVICE}"

    # 合併：全域 EXTRA_VARS + 此服務在 define_procedure.yaml 定義的 vars
    SVC_EXTRA=""
    [[ -n "${SERVICE_VARS[$SERVICE]:-}" ]] && SVC_EXTRA="${SERVICE_VARS[$SERVICE]}"

    if run_playbook "${SERVICE}/upgrade.yaml" \
        ${SVC_EXTRA:+-e "${SVC_EXTRA}"}; then
      log_success "${SERVICE} 升級成功。"
      COMPLETED+=("$SERVICE")
    else
      log_error "${SERVICE} 升級失敗。"

      if [[ "${SERVICE_REQUIRED[$SERVICE]}" == "true" ]]; then
        log_warn "必要服務失敗，開始對已完成服務執行 Rollback..."
        for s in $(printf '%s\n' "${COMPLETED[@]}" | tac); do
          log_section "Auto-rollback: ${s}"
          run_playbook "${s}/rollback.yaml" \
            || log_error "  ${s} rollback 也失敗！請手動處理。"
        done
        log_error "升級中止。詳見 log：${LOG_FILE}"
        exit 1
      else
        log_warn "${SERVICE} 非必要服務，跳過並繼續..."
      fi
    fi
  done

  log_section "Post-processing"
  if ! run_playbook "global/post_processing.yaml"; then
    log_error "post_processing.yaml 失敗。"
    exit 1
  fi

  log_section "完成"
  log_success "所有服務升級完畢。版本：${RELEASE_VERSION}"

# =============================================================================
# ACTION: rollback
# =============================================================================
elif [[ "$ACTION" == "rollback" ]]; then
  # Rollback 以反向順序執行
  mapfile -t REVERSED < <(printf '%s\n' "${SERVICES[@]}" | tac)

  FAILED=0
  for SERVICE in "${REVERSED[@]}"; do
    log_section "Rolling back: ${SERVICE}"
    SVC_EXTRA="${SERVICE_VARS[$SERVICE]:-}"
    if run_playbook "${SERVICE}/rollback.yaml" \
        ${SVC_EXTRA:+-e "${SVC_EXTRA}"}; then
      log_success "${SERVICE} rollback 成功。"
    else
      log_error "${SERVICE} rollback 失敗。"
      FAILED=1
    fi
  done

  if [[ $FAILED -eq 0 ]]; then
    log_section "完成"
    log_success "所有服務 rollback 完畢。"
  else
    log_error "部分服務 rollback 失敗，請檢查 log：${LOG_FILE}"
    exit 1
  fi

# =============================================================================
# ACTION: dry_run
# =============================================================================
elif [[ "$ACTION" == "dry_run" ]]; then
  WARN_COUNT=0
  for SERVICE in "${SERVICES[@]}"; do
    log_section "Dry run: ${SERVICE}"
    SVC_EXTRA="${SERVICE_VARS[$SERVICE]:-}"
    if run_playbook "${SERVICE}/dry_run.yaml" \
        ${SVC_EXTRA:+-e "${SVC_EXTRA}"}; then
      log_success "${SERVICE} dry run 通過。"
    else
      log_warn "${SERVICE} dry run 發現問題，請確認後再執行升級。"
      WARN_COUNT=$((WARN_COUNT + 1))
    fi
  done

  log_section "完成"
  if [[ $WARN_COUNT -eq 0 ]]; then
    log_success "Dry run 全部通過，可以執行升級。"
  else
    log_warn "Dry run 有 ${WARN_COUNT} 個服務有問題，請先處理再升級。"
    exit 1
  fi
fi
