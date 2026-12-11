# 工作怪獸 Work Monster

- GitHub Pages：https://lab-google.github.io/Work/
- 試用版：https://lab-google.github.io/Work/?view=trial
- MINI App 網頁：https://lab-google.github.io/Work/mini/
- main：開發與 GitHub Pages。MonsterPort 暫不發布。
- 既有 Supabase 資料庫、Auth、LINE OA 後端保留，不重新建置。
- [專案說明](workforce-management/README.md)

## 搬移驗收（2026-12-07）

- LINE 原始 main 的 121 個專案檔案及 10 個專用腳本／部署定義已匯入。原始專案 tree SHA：77d3b12d675bd296dcfc671c2b3ec34c3f564778。
- 新站 [部署與固定帳號真實 Chromium 驗收](https://github.com/lab-google/Work/actions/runs/47759777981) 全部成功；[截圖及結果](https://github.com/lab-google/Work/actions/runs/47759777981/artifacts/16033054216)。
- 原 LINE release 的 108 個專案檔案已完整保存在 archive/line-release-20261207 分支（不部署）。
- LINE 的 main、release 與 gh-pages 已刪除工作怪獸專屬程式及舊網站，其他產品檔案未改動。[舊 Pages 移除發布](https://github.com/lab-google/LINE/actions/runs/47761210088) 成功。
- 使用舊 repo 的既有 Supabase 管理授權，已追加新網站 Auth 回跳網址並讀回驗證；保留其他應用的網址及 Site URL。
- [LINE MINI App 外部設定](workforce-management/MINI_APP_SETUP.md)：新網站 MINI 網頁已通過瀏覽器驗收；LINE Developers Console 三環境實際 Endpoint 尚未讀回驗證，不能宣稱 LINE App 內的入口已完成。
- 原始部署定義保留於 migration-reference/。新 repo 的私密管理 Secrets 不會寫入 Git 或日誌；現有 Supabase 後端憑證未變更，只有日後手動管理部署可能需新 repo 專用 Secrets。

- [最後一次線上驗收](https://github.com/lab-google/Work/actions/runs/47761678089)：新網站與 MINI 網頁均 HTTP 200，舊兩個網址均 HTTP 404，真實 Supabase / LINE gateway API 7/7 通過；一次性檢查 workflow 已移除。
- 新 repo 的四個管理 Secrets 實際未配置（SUPABASE_ACCESS_TOKEN 與三個 WORK_LINE_MESSAGING_*）。網站發布、既有 DB 存取及既有 LINE gateway 不需要它們；未聲稱管理 Secrets 已搬移。不得把私密憑證寫進 Git。

## 2026-12-08：LINE Edge 退場

- 前端改用 `wm_line_config`／`wm_line_action` SQL RPC；保留企業登入、帳號綁定、三個 MINI 環境、LINE OA 選單與通知。
- LINE OA 金鑰已由既有後端一次性轉移至 Supabase Vault，並以 LINE 官方 bot/info 驗證專案身分。未寫入 Repo。原五分鐘 Edge 排程已停止。通知入列才啟動暫時性 pg_cron worker，使用 pg_net 非同步發送、HTTP 回執、相同 retry key、最多三次，空佇列自動停止。
- SQL 實測：成員狀態查詢、員工不能 flush、跨企業拒絕、偽造 LINE ID Token 拒絕；匿名不能執行 action，authenticated 不能讀取 Vault token 或直接執行 worker。
- 真實瀏覽器驗收：獨立 [LINE SQL RPC 截圖 workflow](.github/workflows/workforce-line-rpc-acceptance.yml)，使用固定隔離 QA 企業的真實登入帳號，企業桌機與員工手機截圖、RPC 請求驗證、禁止 Edge 呼叫。正式 Pages workflow 也會執行同一驗收。不能用試用資料或截圖代替手機 LINE 實機綁定與通知接收測試。
- 舊 Edge 部署 workflow 已取消部署功能，僅保留一次性刪除入口，需正式頁面截圖驗收成功及 Work 專用 Supabase 管理憑證；沒有憑證時不能宣稱已從 Supabase 刪除。

### 正式驗收與舊端點停用

- [正式 Pages 全站驗收](https://github.com/lab-google/Work/actions/runs/48010842676) 全部成功；[正式網址的真實登入截圖及結果](https://github.com/lab-google/Work/actions/runs/48010842676/artifacts/16144224759)：企業負責人 2 次 SQL RPC、員工 1 次 SQL RPC、Edge 呼叫均為 0。
- LINE 官方 API 從資料庫 Vault 憑證驗證：bot/info HTTP 200 且 OA 身分正確、message/validate/push HTTP 200（僅驗證格式，未發送訊息）、兩種角色各六格選單與正式 MINI 連結正確。
- [一次性刪除嘗試](https://github.com/lab-google/Work/actions/runs/48014527665) 的正式網站驗收通過；刪除步驟因 Work repo 缺少 SUPABASE_ACCESS_TOKEN 未執行。舊端點已部署成不讀取憑證、不查詢資料庫、不發送任何外部請求的 HTTP 410 Gone 回應；正式讀回確認。原 Edge 業務原始碼從 MAIN 移除。隨後透過原 LINE repo 已有、曾授權同一 Supabase 專案的管理憑證，[一次性實體刪除工作](https://github.com/lab-google/LINE/actions/runs/48015085409) 成功；未轉移或公開憑證。獨立以 Supabase 管理清單及舊 URL 驗證：`wm-line` 不存在、HTTP 404，其他 37 個函式仍存在、SQL LINE 設定正常、空佇列排程 0。兩個一次性刪除 workflow 均移除，不保留任何 Edge 部署入口。
- 當前沒有已綁定的 LINE 使用者，真實 LINE 手機身分綁定及收件尚未驗收；須以授權測試者手機完成，不能偽造 LINE 身分或以驗證格式代替實際收件。
