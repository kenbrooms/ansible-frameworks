# 一件升級流程腳本規範

# 目的

- <簡單的wireframe說明目的>

# 部署腳本規範

### 1) 上傳流程

- **目的地：**各站點ToolsNode
- **執行者：**各專案發佈人員
- **何時更新：**每次升級前
- **其它：**

### 2) 腳本執行流程

- 流程圖
    
    (預計畫流程圖)
    
    pre_processing.yaml > {project#1} … {project#n} > post_processing.ymal
    
- 支援動作
    - upgrade
    - rollback

### 3) 檔案結構檔案結構

- 📄 **檔案說明條目模板**
    - 📄 **檔名**：`<file>`
    - **用途**：
    - **產生/維護者**：
    - **何時更新**：
    - **輸入**：
    - **輸出**：
    - **相依**：
    - **常見問題**：
- 📁 **目錄**：`/root/release/{YYYY.MM.DD}`
    - **用途:** 工作區根目錄
    - **產生/維護者:** CI人員
- 📄**檔案：**`version`
    - **用途**：記錄本次 release 的版本號（人類可讀，供檢查與回溯）
    - **產生/維護者**：CI人員或各專案發佈人員
    - **內容範例：** `5.3.0`
- 📄 **檔案**：`release_notes`
    - **用途**：記錄本次 release 的更新說明（人類可讀，供檢查與回溯）
    - **產生/維護者**：CI 人員或各專案發佈人員
    - **內容範例：**
        - 📝 Release notes 範例（點我展開）
            
            ```markdown
            # Release Notes
            
            - **Release date**: 2026-03-27
            - **Version**: 5.3.0
            - **Owner**: CI
            - **Scope**: global
            
            ## Highlights
            - Upgrade workflow support pre/post processing hooks.
            - Added md5 validation for local images.
            
            ## Changes
            ### Added
            - `pre_processing.yml` to run pre-processing function.
            - `post_processing.yml` to run post-processing function.
            
            ### Changed
            - `processing_orders.yml` to define upgrade order by service dependencies.
            
            ### Fixed
            - Diagnostic step now validates image md5 before upgrade.
            
            ## Impact / Risk
            - Changes affect upgrade order. Validate in staging before production.
            
            ## Rollback
            - Use `rollback.yml` to rollback to old version.
            
            ## References
            - Commit: <hash>
            - Ticket: <id>
            ```
            
- 📁 **目錄**： `global/`
    - **用途:** 共用工作區，定義全域變數、共用流程，以供各專案參照
    - **產生/維護者**：CI 人員或各專案發佈人員
    - 📁 **目錄子項目：**
        - 📄 **檔案**：`variables.yaml`
            - **用途**：全域變數定義檔
            - **內容範例：**
                - 📝 variables.ymal範例（點我展開）
                    
                    ```markdown
                    harbor_hub_ip: {ip address}:{port}
                    ....
                    ```
                    
        - 📄 **檔案**：`define_procedure.yaml`
            - **用途**：定義更新流程，包含Project更新順序, 以及相關參數如下
            - **內容範例：**
                - 📝 define_procedure.yaml範例（點我展開）
                    
                    ```markdown
                    # 定義套件升級順序
                    upgrade:
                      - name: storage      # 第一個升級的套件
                    	  is_required: {true | false}    # 是否為必要項
                        vars:
                    		  - var1: 
                    		  - var2:
                    		  - var3:
                    
                      - name: fixo-web     # 第二個升級的套件
                    	  is_required: {true | false}    # 是否為必要項
                        vars:
                    	    - var1:
                    	    - var2:
                    	    ....
                       
                      - name: fixo_web     # 第三個升級的套件
                    	  is_required: {true | false}    # 是否為必要項
                        ...
                    ```
                    
        - 📄 **檔案**：`pre_processing.yaml`
            - **用途**：部署前置流程，各專案如有前置處理動作可定義在此處
            - **詳細說明**：
                - 引入(import)playbook必須為頂層腳本
                - **以Single Responsibility Principle**
            - **內容範例：**
                - 📝 pre_processing.yaml範例（點我展開）
                    
                    ```markdown
                    # 需討論是否為必要項目
                    # 以playbook為範本，請以SRP製作yaml
                     - name: Web service stop
                       import_playbook: "{{ playbook_dir }}/../fixo-web/stop.yaml"
                       vars:
                    	   # 自訂參數名稱
                    	   var1: ...
                    	   var2: ...
                     - name Storage service sotp
                       import_playbook: "{{ playbook_dir }}/../storage/stop.yaml"
                       vars:
                    	   var1: ...
                    	   # 自訂參數名稱
                    	   var2: ...
                    ```
                    
        - 📄 **檔案**：`post_processing.yaml`
            - **用途**：部署後置流程，各專案如有後置處理動作可定義在此處
            - **詳細說明**：引入(import)playbook必須為頂層腳本
            - **內容範例：**
                - 📝 post_processing.yaml範例（點我展開）
                    
                    ```markdown
                    # 需討論是否為必要項目
                    # 以playbook為範本
                     - name: Web clean temp files
                       import_playbook: "{{ playbook_dir }}/../fixo-web/clean.yaml"
                    ```
                    
- 📁 **目錄**：`{project workspace dir}/`
    - **用途:** 各專案工作區目錄
    - **產生/維護者**：各專案發佈人員
    - **何時更新**：每次發佈
    - **腳本實作要點**：
        - SRP原則 (Single Responsibility Principle)
        每個 Playbook 或 Role 應只專注於完成**一個**特定的邏輯任務（如：啟動/關閉服務、更新設定檔、升級）。
        - 冪等原則 (Idempotency)
            
            無論執行一次或多次，系統最終狀態應保持一致，且不會產生負面副作用。
            
        - 自癒性設計 (Self-healing)
            
            腳本應具備對「瞬時故障」（Transient Faults）的抵抗能力。對於因網路波動、API 延遲或資源競爭可能導致失敗的關鍵步驟，必須在腳本內部定義重試邏輯，而非依賴外部框架反覆調起整個腳本。
            
        - 日誌標準化與輸出的可讀性 (Structured Logging) (option)
        - 前置檢查與環境清理 (Pre-check s & Post-cleanup) (option)
    - 📁 **目錄子項目：**
        - 📁 **目錄：**`config/`
            - 📄 **檔案**：`config.yaml`
                - **用途**：專案設定檔
        - 📄 **檔案**：`release_notes.txt`
            - **用途**：發布說明檔
        - 📄  **檔案**：`version`
            - **用途**：當前版本號
        - 📄 **檔案**：`upgrade.yaml`
            - **用途**：升級專案
        - 📄 **檔案**：`rollback.yaml`
            - **用途**：復歸專案
        - 📄 **檔案**：`configure.yaml`
            - **用途:** 操作各專案的config file檔，包含取得(get)、更新(update)、驗證(verify)
        - 📄 **檔案**：`dry_run.yaml`
            - **用途**：驗證各專案在升級前的條件是否具備
            - **詳細說明**：驗證項目包含但不限於Image MD5、config檔、儲存空間、DHCP IP Pool
