# 工作怪獸｜每天都能在 LINE 找到的固定入口

2026-11-17

## 核心方案

**LINE MINI App 不會自動建立 LINE Official Account，也不會自動出現在與 OA 的聊天清單**。QR Code 只當一次性導流、貼在公司內部公告，不是每日員工打卡入口。

- **固定入口**：建立一個獨立「工作怪獸」LINE OA，員工加入好友後，從與 OA 的聊天室底部圖文選單進入 MINI App。
- **使用介面**：原本獨立的 `/LINE/workforce-mini/`，仍使用既有 Supabase 資料庫、員工權限和表單。
- **後續進階**：通過 Verified MINI App 認證後，可以提供 LINE 官方「加入手機主畫面」捷徑；未認證 Published 不能依賴該功能。台灣 LINE 的 MINI App「收藏」功能不適用於日本以外區域；不要拿它當員工入口。
- **一般網頁**：`/Work/` 僅宣傳；`/Work/admin/` 提供企業設定、報表與管理試用，員工及主管日常操作在 LINE MINI App。

官方文件：[MINI App 連 LINE OA 圖文選單](https://developers.line.biz/en/docs/line-mini-app/service/line-mini-app-oa/)、
[MINI App 主畫面捷徑限制](https://developers.line.biz/en/docs/line-mini-app/develop/add-to-home-screen/)。

## 工作怪獸 LINE OA Rich Menu（六格）

圖文選單圖片：**2500 × 1686 PNG**，需提供對應的 image 檔。此倉庫提供 JSON 區域設定：
- `line-oa/rich-menu.developing.json`：只有經授權的 LINE Developers 測試人員可使用，不能給一般員工。
- `line-oa/rich-menu.published.json`：LINE MINI App Published 狀態可正常開啟後，給一般員工的正式選單。

| 畫面格子 | 入口 | 發布後 URI |
|---|---|---|
| 左上 | 上下班打卡 | https://miniapp.line.me/2012649406-KzlLEZT6/?tab=punch |
| 中上 | 我的班表 | https://miniapp.line.me/2012649406-KzlLEZT6/?tab=schedule |
| 右上 | 差勤申請 | https://miniapp.line.me/2012649406-KzlLEZT6/?tab=requests |
| 左下 | 通知紀錄 | https://miniapp.line.me/2012649406-KzlLEZT6/?tab=inbox |
| 中下 | 工作總覽 | https://miniapp.line.me/2012649406-KzlLEZT6/?tab=overview |
| 右下 | 審核中心（主管專用） | https://miniapp.line.me/2012649406-KzlLEZT6/?tab=approvals |

**重要**：在 Rich Menu 選擇 **URI 動作**時，請填寫上面 `miniapp.line.me` 的正式 LINE MINI App 連結，**不要填寫** GitHub Pages 網頁 URL。透過 Rich Menu 開啟 MINI App 時，query parameter `tab` 會在 `liff.init()` 後還原；WF 會在還原後切換到對應畫面，其他 tab 名稱忽略。權限仍然由後端驗證，點「審核中心」不會授予員工主管權限。

[官方永久連結說明](https://developers.line.biz/en/docs/line-mini-app/develop/permanent-links/)｜[LIFF 初始化後再讀取參數](https://developers.line.biz/en/tips/2026/07/16/liff-url-additional-info/)

## LINE OA Manager（需要 OA 擁有者執行）

1. 開啟 [LINE Official Account Manager](https://manager.line.biz/)，建立獨立「工作怪獸」OA，**不可直接改排隊怪獸的 OA 圖文選單**。若已有專用 OA，直接選它。
2. 進入「圖文選單」→「建立」，選擇寬圖 **2500 × 1686，六區塊（3 欄 × 2 列）**。上傳對應 PNG 圖片。
3. 按上表將六格設定成 **開啟連結（URI）**，填入 Published 的 MINI App URL。設為「顯示」並發布。如果目前 Published 尚未正式開放，先不要向全體員工公開這六格；內部測試使用 Developing JSON。
4. 員工加入「工作怪獸」OA 好友，只需一次。以後每天打開與「工作怪獸」的 LINE 對話，從下方選單選「上下班打卡」，關閉後再進入也不必掃 QR。
5. 若要讓 MINI App 在首次授權時引導加入 OA：LINE Developers → MINI App → Basic settings → Linked LINE Official Account 選工作怪獸 OA；Web app settings → Add friend option 開啟。此功能須同 Provider、有 Messaging API 連結及管理權限，非強制。

**不需拿聊天推播做打卡入口**：Rich Menu 不因員工點擊而消耗 OA 的推播訊息額度。若後續需要實際推播，再另外依配額評估。

## 每日免重打密碼不是同一件事

目前 WF 為了避免權限殘留，企業登入工作階段仍保存在 `sessionStorage`。LINE WebView 關閉、OS 回收後可能遺失，因此即使 Rich Menu 固定存在，也**不能保證下次完全免登入**。要達到長期免密碼，仍需完成安全的 LINE 身分映射與伺服器端登入簽發、登出、停用員工立即撤銷及裝置安全測試；在此之前**不能用客戶端 userId 就直接通過企業身分認證**。切勿僅為了省一次登入就取消 Supabase 權限檢查。

## 手機驗收

- 在手機 LINE 中從工作怪獸 OA 的 Rich Menu 開啟 **發布後的** MINI App，確認在 LINE 裡而非外部瀏覽器。
- 檢查首次登入、下一次關閉重開、點打卡直達打卡頁、不同角色的審核權限、LINE 身分綁定及 GPS 授權。
- 測試 iOS／Android、登入失效、員工離職、跨公司、拒絕位置權限。

## 2026-12-07：角色分流

聊天室預設員工圖文選單：上下班打卡、我的班表、差勤申請、通知紀錄、工作總覽、換班申請。主管選單將班表改為排班管理，右下為審核中心。只有完成 LINE 身分綁定並通過企業在職角色確認後才設定個人選單。選單本身不授予任何權限。未綁定者使用一般員工預設選單。

## 2026-12-07 LINE 官方 API 實際驗證（本節為最新狀態）

- 工作怪獸專用 OA：`@415aaykm`，Messaging API Channel ID `2012650797`；[加入好友或開啟聊天室](https://line.me/R/ti/p/%40415aaykm)。
- 官方 API 已回讀確認員工版及主管版各六格的 Published 圖文選單與 PNG 圖片（SHA-256 一致），員工版為預設選單。主管個人選單於已驗證 LINE 身分及有效企業角色後同步。
- 員工版：`richmenu-14ff2b2a13cc0e5fd472e5d8b0509192`；主管版：`richmenu-914b1cf0e36e262a255be9273c3a3f91`。
- **LINE Console 尚未完成搬家**：官方 MINI App 公開入口 HTTP 200，但實際 Endpoint 仍是舊 `/LINE/workforce/` 或 `/LINE/workforce-mini/`；Published 舊端點 HTTP 404。不得把 LINE 公開入口回應 200 認成實機操作成功。
- [LINE Developers Console](https://developers.line.biz/console/) → 工作怪獸 MINI App → Web app settings → Endpoint URL，三個環境應改為：

| 環境 | Endpoint URL |
|---|---|
| Developing | https://hub-google.github.io/Work/mini/?line_env=developing |
| Review | https://hub-google.github.io/Work/mini/?line_env=review |
| Published | https://hub-google.github.io/Work/mini/?line_env=published |

- 不復原舊 LINE 專案網站、不改 release、不使用其他 OA 憑證。新 Work Pages 真實 Chromium 驗收通過；LINE 手機內首次登入、GPS、請假、主管審核仍須在端點更新後驗收。未聲稱手機實機通過。

## 2026-12-07 已登記端點相容入口

LINE Developers 仍指向舊端點，現有憑證無法修改管理設定。為恢復 LINE 入口且不搬回舊專案，舊 gh-pages 僅保留兩個無業務邏輯的 HTML 載入入口：
- /LINE/workforce/?mini=1（Developing）
- /LINE/workforce-mini/?line_env=review 或 published（Review / Published）

兩入口直接讀取 Work/mini/ 的當前 HTML，所有 JS、CSS、資料與驗證均由 Work 維護。保留原始 document URL、query、hash 供 LIFF 初始化與二次導向，不以一般網頁跳轉破壞 LINE 登入。不得在舊 repo 複製或維護工作怪獸業務程式。Console 端點正式更新並驗收後即可移除相容入口。
