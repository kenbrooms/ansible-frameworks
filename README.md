# 一件升級流程腳本框架

此框架規範叢集內所有服務的升級與 Rollback 流程，確保各服務腳本風格一致，供各服務開發團隊參考實作。

## 流程概覽

```
run.sh upgrade
    │
    ├─► global/pre_processing.yaml          （跨服務前置動作）
    │
    ├─► {service_1}/upgrade.yaml            （依 define_procedure.yaml 順序）
    ├─► {service_2}/upgrade.yaml
    │       ↓ 若 is_required=true 且失敗
    │       └─► 自動 rollback 已完成服務
    │
    └─► global/post_processing.yaml         （跨服務後置動作）
```

## 目錄結構

```
/root/release/{YYYY.MM.DD}/        ← 每次 Release 的工作根目錄
│
├── run.sh                         ← 主入口（CI 執行此腳本）
├── version                        ← 本次 release 版本號（e.g., 5.3.0）
├── release_notes                  ← 本次 release 說明
│
├── global/
│   ├── hosts.yaml                 ← 叢集節點 Inventory
│   ├── variables.yaml             ← 全域變數（harbor IP、重試次數等）
│   ├── define_procedure.yaml      ← 服務升級順序與 is_required 設定
│   ├── pre_processing.yaml        ← 升級前跨服務協調（流量切換、備份等）
│   └── post_processing.yaml       ← 升級後跨服務協調（流量恢復、清理等）
│
├── _service_template/             ← ★ 新服務複製此目錄
│   ├── config/config.yaml         ← 服務設定（image、port、env 等）
│   ├── version                    ← 此服務目標版本號
│   ├── release_notes.txt          ← 此服務本次更新說明
│   ├── upgrade.yaml               ← 升級流程
│   ├── rollback.yaml              ← Rollback 流程
│   ├── configure.yaml             ← 獨立套用設定（不重啟）
│   ├── configure_tasks.yaml       ← 設定 tasks（供 upgrade.yaml include）
│   └── dry_run.yaml               ← 升級前環境驗證
│
├── storage/                       ← 範例：Storage 服務
└── fixo-web/                      ← 範例：fixo-web 服務
```

## 使用方式

```bash
# 升級所有服務
./run.sh upgrade

# 升級指定服務
./run.sh upgrade --service=fixo-web

# Rollback 所有服務（反向順序）
./run.sh rollback

# Rollback 指定服務
./run.sh rollback --service=storage

# 升級前模擬驗證（不異動）
./run.sh dry_run

# 傳入額外變數
./run.sh upgrade --extra-vars="force_upgrade=true"

# 指定 inventory
./run.sh upgrade --inventory=/path/to/hosts.yaml
```

## 新服務接入流程

1. **複製模板**
   ```bash
   cp -r _service_template/ {your_service}/
   ```

2. **修改設定**
   - `{service}/version` — 填入目標版本號
   - `{service}/config/config.yaml` — 填入服務名稱、image、port、hosts group

3. **實作 playbook**
   - `upgrade.yaml` — 替換 `{service_name}` 與特殊升級邏輯
   - `rollback.yaml` — 替換 `{service_name}`
   - `configure.yaml` / `configure_tasks.yaml` — 加入服務特有設定檔部署
   - `dry_run.yaml` — 加入服務特有的前置驗證（如依賴服務健康檢查）

4. **加入 Inventory**
   - 在 `global/hosts.yaml` 新增服務節點群組
   - 群組名稱須與 `config.yaml` 的 `service_hosts` 一致

5. **加入升級順序**
   - 在 `global/define_procedure.yaml` 的 `upgrade:` 清單中，依相依性順序加入服務

6. **測試**
   ```bash
   ./run.sh dry_run --service={your_service}
   ./run.sh upgrade --service={your_service}   # 先在 staging 測試
   ```

## 腳本實作要點

| 原則 | 說明 |
|------|------|
| **SRP（單一職責）** | 每個 playbook 只做一件事：upgrade.yaml 只升級、configure.yaml 只設定 |
| **冪等性** | 升級前檢查目前版本，已是目標版本則 skip；設定使用 copy/template 模組 |
| **自癒性** | image pull 失敗自動重試（retries/delay）；健康檢查等待服務啟動 |
| **any_errors_fatal** | 叢集任一節點失敗即停止，避免版本不一致 |
| **version.prev** | upgrade.yaml 自動備份舊版本號，供 rollback.yaml 使用 |

## 檔案說明條目

每個服務的 playbook 開頭應包含：

```yaml
# =======================================================
# {service_name}/upgrade.yaml
# 用途：
# 產生/維護者：
# 何時更新：
# 輸入：
# 輸出：
# 相依：
# =======================================================
```
