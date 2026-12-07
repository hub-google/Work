# 工作怪獸 Work Monster

- GitHub Pages：https://hub-google.github.io/Work/
- MINI App：https://hub-google.github.io/Work/mini/
- 原始來源：hub-google/LINE @ b76d3fbd1b315e5e92e2cf82afcbe3701c630ff0
- main：開發與 GitHub Pages。暫不發布 MonsterPort。
- 既有 Supabase 專案、資料表、Auth、LINE OA 後端不重新建立或搬動。正式功能測試使用原有獨立 QA 企業帳號。
- 原始部署定義保存在 migration-reference/；需要新 repo 專用 Secrets 的手動流程另行配置，不能直接轉移舊 repo 的 Secrets。
- [專案說明](workforce-management/README.md)

## 搬移狀態（2026-12-07）

- 原始 121 個專案檔案及 10 個腳本／部署定義已完整匯入。原始專案目錄 tree SHA：77d3b12d675bd296dcfc671c2b3ec34c3f564778。
- [首次部署](https://github.com/hub-google/Work/actions/runs/47759777981) 建置與核心程式測試成功，Pages 啟用失敗：GitHub 預設 token 不可建立新 Pages 站點（Resource not accessible by integration）。
- 管理員需在 [Settings → Pages](https://github.com/hub-google/Work/settings/pages) 將 Source 選為 GitHub Actions，然後重新執行部署。正式站及原資料庫未變更。
- 新 Pages 的真實瀏覽器驗收成功前，保留 LINE 原始專案及舊 Pages。若 LINE Developers 的 Developing / Review 仍指向舊 Pages，應先更新 Endpoint URL，避免 LINE MINI App 中斷。
- LINE OA 後端、Auth 網域及圖文選單流程僅手動執行；舊 repo 的加密 Secrets 無法直接複製，需在 Work repo 設定相同用途的 Secrets（SUPABASE_ACCESS_TOKEN、WORK_LINE_MESSAGING_CHANNEL_ID、WORK_LINE_MESSAGING_CHANNEL_SECRET、WORK_LINE_MESSAGING_ACCESS_TOKEN）。未經使用者要求不得發布 MonsterPort 或重新部署資料庫。
