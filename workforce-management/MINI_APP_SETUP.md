# 工作怪獸 MINI App｜獨立網站、同一後端

更新：2026-11-17

**品牌／預定正式網址**：Work（工作怪獸）／`https://work.monsterport.com/`。目前 LINE 三環境 Endpoint 仍指向 GitHub Pages，以免尚未完成正式網域部署時中斷登入；等正式網域部署與端點更新驗證後再切換。

## 不會取代原本 WF 網頁

| 服務 | 網址 | 用途 |
|---|---|---|
| **原本 WF 網頁** | https://hub-google.github.io/Work/ | 一般瀏覽器、主管、人資、桌面管理 |
| **工作怪獸 MINI App** | https://hub-google.github.io/Work/mini/ | 專用 MINI App 網頁，從 LINE 啟動 |

**兩個獨立網站入口**：各自有自己的 `index.html`、打包部署目錄與版本號；MINI App 多一份專用 `mini.css`，原本網頁不載入它。兩邊共用相同版本的業務邏輯（`app.js`）、Supabase Auth、`wm_` 資料表、RPC、員工資料與角色。部署將同一版本的 JavaScript 複製到兩個不同靜態目錄，不另外建一份資料庫、不增加 Cloudflare Worker。

### LINE Developers 三個 Endpoint URL

進入 [LINE Developers Console](https://developers.line.biz/console/) → 「工作怪獸」的 **LINE MINI App Channel** → **Web app settings**。請把原本的 `/LINE/workforce/?mini=1` 或官方預設 URL 改成：

| LINE 環境 | MINI App 連結 | 必須填寫的 Endpoint URL |
|---|---|---|
| Developing | https://miniapp.line.me/2012649404-nz3TBQdG | **https://hub-google.github.io/Work/mini/** |
| Review | https://miniapp.line.me/2012649405-ADWLM7h9 | **https://hub-google.github.io/Work/mini/?line_env=review** |
| Published | https://miniapp.line.me/2012649406-KzlLEZT6 | **https://hub-google.github.io/Work/mini/?line_env=published** |

LINE Console 的 Review 和 Published 設定是否立即生效，依認證狀態及官方審核／發布同步規則而定；若目前只能改 Developing，先設定 Developing，Review/Published 階段再檢查正確值。

**Scopes**：必須啟用 `openid`（讓 `liff.getIDToken()` 可以取得 ID Token）；`profile` 可保留。`chat_message.write` 非必要，暫時不啟用。MINI App Size 保留 full，Add friend option 保留 Off 即可。請核對 MINI App Provider 與舊 LINE Login/OA Provider 是否一致，否則相同人的 userId 未必相同。 <https://developers.line.biz/en/reference/liff/>

## 系統已完成的部分

1. LINE 前端 SDK 使用每個環境對應的 LIFF ID，`/workforce/` 不會初始化 MINI App。
2. Supabase `wm-line` Edge Function 以 LINE 官方 Verify ID Token 端點驗證 JWT audience、有效期限與使用者 LINE 身分，僅允許已登入且在職的企業成員綁定。
3. 保留既有平台 OA 通知，若新的 LINE 身分和舊綁定不一致，不靜默覆蓋。
4. 公開的 Channel ID、LIFF ID 已寫入專用程式與後端；**不必額外提供 Channel Secret 或 Access Token**。
5. GitHub Actions 分別發布 `/workforce/` 與 `/workforce-mini/`，保留其他 LINE 產品的部署目錄不動。

## 手機實機完整驗收

1. 將測試者 LINE 帳號加入 LINE MINI App Channel 的 Tester／Admin（Developing 只開放授權帳號）。
2. 開啟 [Developing MINI App](https://miniapp.line.me/2012649404-nz3TBQdG)，確認是「工作怪獸」而不是原本 WF 網頁或 LINE 預設頁。
3. 企業帳號登入（Supabase 企業身分），進入「LINE 通知」→「以 LINE 驗證並綁定」。預期只綁到自己所屬公司的在職員工；驗證失敗不得寫入綁定。
4. 用主管、員工各一組帳號操作出勤打卡、排班、請假、補卡、加班、簽核、站內通知、匯出；驗證不同角色權限、不得跨企業查改。
5. iPhone 與 Android 實測 GPS 授權同意／拒絕、室內定位誤差、超出打卡範圍、假定位及 QR 方案。MINI App **不免除定位授權**，也不等於已通過 GPS 防作弊實機驗收。
6. 在 Chrome/Safari 開啟原本 [WF 網頁](https://hub-google.github.io/Work/)：檢查預設公開 Demo、企業帳號登入、網頁管理／匯出均無回歸。
7. Developing 驗收通過再依 LINE Console 送 Review，發布 Published。Review 通道預設給 LINE 審核人員使用，Published 通道才是一般使用者入口。

## 尚未完成（需 LINE Console／手機）

- LINE Console 每個環境 Endpoint 改為 **獨立的** `/workforce-mini/`，並確認 `openid` scope。
- LINE 手機端真實身分綁定、GPS、企業全流程 E2E 驗收。
- LINE MINI App 認證及 MINI App Service Messages 審核。原本 `wm-line` 平台 OA 推播**不是**免費 MINI App 服務通知，不會自動切換。

官方參考：[LINE MINI App Console Guide](https://developers.line.biz/en/docs/line-mini-app/discover/console-guide/)｜[LINE MINI App Getting started](https://developers.line.biz/en/docs/line-mini-app/develop/develop-overview/)。


## 日常使用：從 LINE OA 固定選單進入（不必每天掃 QR）

掃描 QR 或 LINE MINI App Published 連結只適合第一次導流；員工每天打卡應使用獨立「工作怪獸」LINE OA 的圖文選單。「工作怪獸」MINI App 的 Channel 並不會自動產生 LINE OA。OA 需要另外建立和管理，並放入正確的 Published 永久連結（而非 GitHub Pages 直連網頁）。

已新增六格圖文選單設定及 LIFF 初始化後的 `tab` 深連結路由，詳細設定見 [LINE OA 固定入口](./line-oa/README.md)。只有 Verified MINI App 才能在正式環境使用 LINE 的官方手機主畫面捷徑；不能將未認證 Published 誤當成可加手機桌面的版本。

**登入注意**：目前 WF 將 Supabase 登入保存在 `sessionStorage`，LINE WebView 關閉後不保證仍保持登入；此為登入工作階段安全問題，不可透過把 OA 選單設成固定入口而視為已解決。

## 2026-12-07 介面分流（取代前文舊入口用途）

- /Work/：公開宣傳首頁，不載入日常工作台。
- /Work/admin/：企業管理後台，組織、員工、排班／假別／出勤規則、報表、月結、備份；一般員工不進入。
- /Work/mini/：LINE 內日常工作，員工查看班表、打卡、差勤、換班、通知；主管另可排班與審核。LINE 原始瀏覽器網址僅引導回 LINE。
- 新員工邀請及 QR 打卡連結使用 Published MINI App 永久連結。現有後端、資料與權限不變。
- LINE Console 的 Published Endpoint 必須仍為 /Work/mini/?line_env=published；實際手機操作、首次登入、邀請及 QR 尚須實機驗收。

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
