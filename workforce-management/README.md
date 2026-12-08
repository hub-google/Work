# LINE Workforce｜員工排班、打卡與請假管理

> **2026-12-07 MAIN 測試版**：工作怪獸為排班、打卡、差勤與內部報表的獨立產品。`release` 為 Cloudflare 正式版，**不因 main 修改而部署**。本 README 不表示 LINE 實際送達、全項法遵或完整災難復原已驗收。

**[開啟 GitHub Pages 人資測試站](https://hub-google.github.io/Work/)**  
[獨立「工作怪獸」MINI App 網頁](https://hub-google.github.io/Work/mini/)｜[三環境 Endpoint 與實機驗收](./MINI_APP_SETUP.md)｜[LINE OA 固定入口與圖文選單](./line-oa/README.md)  
[完整 PRD](./PRD.md)｜[127 項使用情境](./USER_SCENARIOS.md)｜[功能追蹤](./IMPLEMENTATION-STATUS.md)｜[資料庫執行順序](./supabase/MIGRATION-ORDER.md)

這是 `hub-google/Work/workforce-management/` 的**獨立人資 SaaS 產品**，和 `QueueMonster/` 預約叫號分開。**不要在公開 DEMO 輸入真實員工個資、薪資或健康資訊**；其資料為全體訪客共享的虛構公司案例。

## 2026-12-08 打卡規則

員工在網頁或 LINE 工作入口登入後直接點擊打卡，沿用門市 GPS 定位規則。取消動態 QR 打卡及其設定；保留既有歷史出勤資料。試用版在使用者裝置保存，無須實際定位。

## 2026-12-08 組織圖與分權管理

- 組織層級由企業自行命名、增刪、排序；支援多個互不隸屬的根單位、任意下級與跨據點單位。
- 組織圖直接建立／編輯／移動組織單位、邀請指定單位員工、移入現有人員、指定主管。已有人員、下級或主管授權的單位不可直接刪除。
- 主管可選明確的多單位管理範圍（包含下級）或沿用原直屬管理鏈；可獨立關閉差勤簽核權。一般員工、主管、HR、負責人的角色不等同組織層級名稱。跨體系授權必須明確指定。
- 組織班表只顯示企業設定範圍內已發布班次；班表查看不會授予審核權。正式後端的資料列可見範圍與審核權均受檢查。
- 參考 [Workday 組織管理](https://www.workday.com/en-us/products/human-capital-management/human-resource-management/org-management.html)、[SAP SuccessFactors 組織圖](https://learning.sap.com/courses/sap-successfactors-platform-project-team-orientation/working-with-organization-chart_f62459ca-5a43-4067-a5e4-740cbb5b635d)、[Odoo 部門管理](https://www.odoo.com/documentation/19.0/applications/hr/employees/departments.html) 的組織與權限分離概念。
- 主組織與兼任組織可並存；主管可獨立設定七類簽核權限、排班修改權限及期間代理。代理不取得一般人事／排班修改權，且原主管失去權限時代理同步失效。
- 組織單位及人員異動支援指定未來生效日；台灣時間每日 00:00 處理待生效計畫，失敗保留原因，管理者可取消尚未生效計畫。
- 歷史組織圖從功能啟用日開始保存；不捏造上線前的版本。組織 JSON 匯出／匯入支援驗證預覽、交易回滾及新增／修改，不批次刪除員工或建立登入帳號。
- 資料庫隔離 QA 回滾測試通過：平行組織、兼任、分類簽核、代理與撤銷、批次預覽不寫入、計畫生效、歷史查詢、排班修改權與簽核權獨立。網站建置已通過；最新版完整 Chromium 驗收以 GitHub Actions 結果為準。

## 依角色開始操作

| 角色 | 從哪裡開始 | 操作與邊界 |
|---|---|---|
| 負責人 Owner | 組織與權限 → 員工與分店；資料匯出 | 管理企業、部門、分店與員工；可匯出本企業營運 JSON。此檔不是可完整還原的備份。 |
| 人資 HR | 工時報表、月度試算、資料匯出 | 查閱授權範圍的資料。月度功能是行政試算，不做正式薪資核發。 |
| 主管 Manager | 排班管理 → 儲存草稿 → 發布；審核中心 | 管理資料以既有組織權限為準。桌機可拖曳改期，手機可點按；匯出仍以原選定日／週／月為準。不能下載企業營運 JSON。 |
| 員工 Employee | 工作總覽 → 看班、打卡、差勤申請、通知 | 查閱本人的已發布班次；未取得打卡回執先核對。請假、加班、補卡各有表單；站內通知不等於 LINE 送達。 |

換班尚非可完整交付的流程。後續需讓同事明確分享一筆班，再由當事人和主管同意；不能用員工編號查看同事班表。測試站是共享示範入口，**請勿輸入真實個資、病情、薪資或憑證**；不要用實際企業帳號照著測試腳本寫入。

## 真實環境驗收｜2026-12-07 12:07（台灣時間）

[真實驗收 Run #47746838250](https://github.com/hub-google/LINE/actions/runs/47746838250) 成功；[MAIN 2ba9e87](https://github.com/hub-google/LINE/commit/2ba9e872baee4aef4d827f3adf9f017964741218)。

- 36 個實際驗收步驟通過（包含準備與權限檢查，不等於 36 個獨立 PRD 情境）。使用已部署 GitHub Pages、真實 Supabase Auth 與隔離測試企業，不攔截或模擬 API。
- 實際驗證：企業建立、主管與員工登入、角色隔離、排休核准及截止規則、請假駁回與核准、取消、改期、加班、站內通知範圍、排班發布、停用與復職、補卡原始紀錄保護及 CSV 匯出。
- [截圖與逐步結果 Artifact](https://github.com/hub-google/LINE/actions/runs/47746838250/artifacts/16027464157)：28 張實際瀏覽器截圖、result.json；原始 Artifact 保留 7 天。結果檔確認測試企業及 3 個 Auth 帳號清理全部通過。
- 兩次先前真實驗收失敗分別為測試腳本未操作待審日期查詢與未填駁回原因，已修正腳本並重驗通過。沒有以跳過案例或模擬回應替代。
- 尚未完成：員工主動分享班次與指定同事同意的換班流程、實際四類打卡完整旅程、實機 GPS／QR、LINE 真實送達、完整跨企業及多層主管角色驗收、月結／備份還原／壓力測試等。請以逐項驗收矩陣為準，不能宣稱 127 項全部完成。
- 本次僅 MAIN 驗收與測試資料操作，未更新 release 或 Cloudflare 正式站。

## 本輪驗收｜2026-12-07

程式基準：[MAIN 4e9b494](https://github.com/hub-google/LINE/commit/4e9b494b2e6604efd7c9c00e06f90357ecc0a67a)；[測試部署 #325](https://github.com/hub-google/LINE/actions/runs/47734114456) 通過，測試網頁與 MINI 版本一致。本輪未改正式站、共用資料庫或 LINE 發送設定。

- **252 項離線自動回歸通過。** 這是測試程式的案例數，不是 PRD 的完成率。
- **四角色實際前端操作通過，後端使用記憶體假資料。** 主管建草稿 → 發布；員工前後查看本人班表並下載 CSV；打卡回執遺失後核對沒有多打；請假送出 → 核准 → 站內通知 → 已讀；員工下載本人原始出勤 CSV／Excel，主管下載有範圍的七日報表；Owner／HR 分別下載並驗證 33 類 JSON。
- 登入輔助操作另有回歸：以欄位標籤輸入帳密；開啟時焦點在電子郵件，登入／註冊鍵可用鍵盤切換，密碼欄位使用適合當前模式的自動填寫設定。
- 排班選日回歸（SCH-02／15）：在桌機與手機選月曆日期後新增，表單以該日為預設；跨夜班型帶隔日，手動修改日期不被班型改回。取消不寫入，返回整月或切週檢視恢復目前檢視日期。
- 人資／負責人出勤明細（RPT-03／OPS-06）：同條件重查失敗不會顯示或下載舊結果；保留條件供重試。隔離瀏覽器驗證核准請假、排班與出勤對照、打卡配對工時，並另加遲到回應的離線回歸（共 253 項通過）。
- 人資報表（RPT-03）：調整或查詢七日工時不會沖掉另填的出勤明細篩選；離開報表或切企業就清除未提交草稿。已以隔離 Chrome 驗證桌機、390px 手機及角色／企業邊界，離線 255 項通過；已失效的對象不會自動變成「全部」。此項驗證尚不代表正式部署已驗收。
- 排班／七日工時（SCH-15／RPT-01）：排班檢視日與週報起日各自保留；下載檔名依已查詢的週報起日。隔離測試透過企業後台驗證 HR（桌機／390px）、Owner（桌機）的報表日期，以及 LINE 介面模擬中的主管排班與報表日期；未驗證線上部署。
- 月度試算（RPT-05／07）：重算開始即撤下舊試算與其匯出／月結動作；試算失敗可重試，既有已鎖定快照不被撤下。隔離驗證含 HR（390px）、Owner（1366px）、同月 503、返回原月份的遲到回應與快照下載。未在共用資料庫執行試算、月結或調整。
- 負責人員工匯入：自帶的 CSV 範例可下載後原樣上傳預覽；若名稱可能指向兩間分店則提示確認，不會猜分店。隔離測試未按確認匯入。
- **127 項需求不等於 127 項已驗收。** 共 107 項功能／營運情境加 20 項跨角色旅程；[逐項驗收矩陣](./ACCEPTANCE-MATRIX.md) 區分隔離瀏覽器、離線回歸、待驗及外部依賴。郵件、實機 GPS／QR、真實 LINE／LIFF、共享環境的角色授權及法定月結沒有用模擬結果代替。

### 在本機重跑，預設不連接真實後端

在儲存庫根目錄，使用 Node.js 執行完整離線測試（含 GitHub Pages 流程執行的核心測試），排除會連線的 live suites：

~~~bash
mapfile -t tests < <(find workforce-management/tests -maxdepth 1 -name '*.test.mjs' ! -name '*-live.test.mjs' | sort)
node --test "${tests[@]}"
~~~

隔離瀏覽器需要 Python Playwright 與 Chromium：

~~~bash
python -m pip install playwright
python -m playwright install chromium
python -B workforce-management/tests/workforce-isolated-browser.py
python -B workforce-management/tests/workforce-owner-import-browser.py
~~~

已安裝 Chromium 時可設定 WM_CHROME 指向可執行檔，不必另下載。加上 --evidence-dir PATH 可保存完全虛構的介面截圖。所有 HTTP 請求均被測試攔截，讀寫都發生在記憶體。原有的角色種子、部分舊 E2E 與 live suites 會連到共用測試環境；不要把它們加入上述離線命令。

## 主要檔案

| 檔案 | 功能 |
|---|---|
| [PRD.md](./PRD.md) | 唯一的原始產品需求範圍，保留既定全部項目 |
| [MINI_APP_SETUP.md](./MINI_APP_SETUP.md) | 工作怪獸的 Developing／Review／Published 對照 URL、身分綁定及實機驗收 |
| [line-oa/README.md](./line-oa/README.md) / [line-oa/rich-menu.published.json](./line-oa/rich-menu.published.json) | 每日固定入口：獨立 LINE OA 六格圖文選單、Published MINI App 永久連結，不必每天掃 QR |
| [IMPLEMENTATION-STATUS.md](./IMPLEMENTATION-STATUS.md) | 功能完成狀態、測試證據與尚未交付項目 |
| [app.js](./app.js) / [index.html](./index.html) / [style.css](./style.css) | **原本 WF 網站**，保留公開 DEMO 與企業登入；資料連到 Supabase |
| [mini/index.html](./mini/index.html) / [mini/mini.css](./mini/mini.css) | **另一套 LINE MINI App 專屬入口**，獨立靜態部署到 `/workforce-mini/`，共用原本資料及業務邏輯 |
| [tests/workforce-prd.test.mjs](./tests/workforce-prd.test.mjs) | 核心合約、排班計算、CSV 解析與 SQL 安全限制測試 |
| [tests/workforce-isolated-browser.py](./tests/workforce-isolated-browser.py) | 四角色隔離瀏覽器流程；可保存使用虛構資料的操作實拍 |
| [supabase/MIGRATION-ORDER.md](./supabase/MIGRATION-ORDER.md) | 現有資料庫 SQL 重建的唯一正確順序 |
| [GitHub Actions](https://github.com/hub-google/Work/blob/main/.github/workflows/line-workforce-pages.yml) | 測試、發布 `/Work/`，不改其他 LINE 子產品 |

## 技術與安全約束

- 資料庫：既有 `unapiwajmgqqtdkixaab` Supabase 專案，僅新增 `wm_` 前綴的表、RPC 及安全規則。
- 正式企業：Supabase Auth + 每次讀寫驗證 `tenant_id`／成員角色；員工邀請使用短效、單次、資料庫只存雜湊的憑證。
- 公開 Demo：後端僅允許讀寫**固定虛構企業**，不需登入 LINE，也不可藉此存取正式公司資料；所有 Demo 變更皆會共同顯示。
- **LINE 整合**：一般 LIFF 綁定、既有 OA 通知與 LINE MINI App 前後端接入程式已具備，並已加入工作怪獸三組 MINI App 公開 Channel ID；**原本 `/workforce/` 與 MINI `/workforce-mini/` 是獨立靜態網站**，共用相同 Supabase 資料與核心業務程式；仍需在 LINE Developers 確認各環境 Endpoint、openid scope，並完成手機實機驗收；**不代表 LINE 已完成認證或免費服務訊息已啟用**。
- **尚未正式完成**：MINI App Endpoint／Scopes 與手機實機驗收、LINE OA 真實收訊證明及不同 Provider 對應、企業自有 OA、多角色跨企業完整 E2E、動態 QR/GPS 實機測試、臺灣完整法遵與薪資串接、真正可還原的自動備份及壓力測試。
- 儲存庫中的 SQL 不代表都已套用。共用環境的變更須另經核准，並遵循 MIGRATION-ORDER.md；不得按檔名整批執行，提案目錄內的 SQL 不屬部署序列。

此文件只記錄已完成工作，不新增 PRD 以外的產品功能。


### Web product entry and real-account QA

- `/workforce/`: public product homepage; `?view=trial`: shared fictional trial; `?view=login` / `?view=register`: real account authentication; `?view=workspace`: authenticated workspace.
- Normal feature acceptance must use the existing confirmed Auth users in the isolated Workforce QA 星河服務股份有限公司（虛構） and Workforce QA 海角工作室（虛構） tenants. Use the role fixtures in `tests/org-qa-accounts.mjs`; verify cross-tenant isolation. Never use the public trial as evidence of authenticated feature acceptance. Public trial smoke tests only verify the trial. Temporary accounts remain appropriate for dedicated signup/onboarding tests.
- Main is the GitHub Pages test environment. Do not change release or Cloudflare production for main-only work.

### 企業假期額度：避免把同一個數字核給別人（HR-LVE-04）

核定欄輸入的是該員工、假別與年度的**新總時數**，不是追加量。開始時不預填；換員工、假別或年度後必須重新輸入，刻意輸入 0 才代表清零。可輸入 0 至 4000 小時，最多兩位小數。

隔離 Chromium 已驗：負責人（1366px）、HR（390px）切換員工或年度不會沿用草稿；明確輸入 7.25 後，模擬後端只收到一次指定對象的 7.25。主管與員工沒有核定入口。線上驗收僅用固定 QA 企業切換年度，確認空白不可儲存並截圖，不執行實際核定。

## 2026-12-08 共用介面精簡

企業管理、員工與 LINE MINI App 共用版型取消重複頁名、頁面簡介及常駐試用橫幅。桌面以側欄選中項目定位，手機收合選單後僅保留頂部短頁名。空操作列不占空間；必要操作、資料區塊標題及錯誤提示保留。驗收逐一擷取各可見選單桌面／手機畫面，使用試用與固定 QA 角色。

## 2026-12-08 出勤異常處理

員工試用自動補入四種出勤異常範例，與企業試用共用本機資料；正式員工本人可提交或修改未結案說明，缺卡可開啟本人補卡表單。主管可查看說明及結案理由；企業後台異常規則頁可切換案件清單。補卡仍需審核，說明與結案不修改原始打卡。

### 異常介面第二輪驗收

依實拍將橫向表格改為響應式案件卡片，手機操作按鈕無需水平滑動；正式 QA 虛構企業使用隔離的 2026-12-07 班次驗證補卡表單、本人說明、主管結案及重新查詢結果。正式 QA 截圖須等查詢完成。

### 2026-12-08 透明品牌與出勤異常自動更新

全站首頁、企業、員工、MINI App 的品牌及 favicon 使用同一個透明資產；保留原始角色細節，取消 CSS 白底與圓角遮罩，更新網址快取版本。正式員工或主管開啟異常案件／查詢時自動掃描授權範圍的已結束班次，無新增 CRON。原始打卡不覆寫。


## 2026-12-08｜公開試用回歸修復

- 換班資料來源統一為目前工作區；公開試用只讀寫瀏覽器內的虛構資料，不再呼叫舊公開 Demo RPC。
- 換班須由提出人、被交換人及具雙方審核權限的主管依序操作；核准前班表不變，衝突、過期、重複申請及無授權操作均拒絕。
- 預設中階主管仍為林小華，試用身分可切換其他在職示範員工；每位有個人通知及依歷史班表建立的異常範例。
- 本機資料版本檢查拒絕已過期畫面的寫入，storage 事件觸發其他頁籤重新載入；未宣稱 localStorage 具備跨程序原子交易能力。
- 擴大部署前的離線回歸測試（含換班、審核競爭、LINE 模式及 CSV 匯入），另加入 Chromium 換班三方操作與截圖。
