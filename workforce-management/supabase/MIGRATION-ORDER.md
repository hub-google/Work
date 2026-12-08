# Workforce 資料庫遷移執行順序

 > 2026-11-05。僅適用 `hub-google/LINE/workforce-management`。不可與 `QueueMonster` 等其他獨立產品混用。
>
> **必須遵照以下順序執行，不能按檔名字母排序。** 後續多個檔案含相同 RPC 函式的完整 `CREATE OR REPLACE` 定義；順序錯誤會退回舊功能。

1. [`20261104094313_workforce_management_initial_schema_20261104.sql`](./migrations/20261104094313_workforce_management_initial_schema_20261104.sql)
2. [`20261104094523_workforce_demo_fictional_seed_20261104.sql`](./migrations/20261104094523_workforce_demo_fictional_seed_20261104.sql)
3. [`20261104094626_workforce_demo_scoped_public_api_20261104.sql`](./migrations/20261104094626_workforce_demo_scoped_public_api_20261104.sql)
4. [`20261104095758_workforce_restrict_anonymous_tables_and_tenant_security_20261104.sql`](./migrations/20261104095758_workforce_restrict_anonymous_tables_and_tenant_security_20261104.sql)
5. [`20261104_workforce_prd_departments_invitations_inbox.sql`](./migrations/20261104_workforce_prd_departments_invitations_inbox.sql)
6. [`20261104_workforce_prd_monthly_reports_corrections.sql`](./migrations/20261104_workforce_prd_monthly_reports_corrections.sql)
7. [`20261104_workforce_prd_demo_extended.sql`](./migrations/20261104_workforce_prd_demo_extended.sql)
8. [`20261104_workforce_prd_monthly_demo_guards.sql`](./migrations/20261104_workforce_prd_monthly_demo_guards.sql)
9. [`20261104_workforce_prd_demo_member_projection.sql`](./migrations/20261104_workforce_prd_demo_member_projection.sql)
10. [`20261104_workforce_prd_copy_week_guard.sql`](./migrations/20261104_workforce_prd_copy_week_guard.sql)
11. [`20261104_workforce_prd_shift_swap_approval.sql`](./migrations/20261104_workforce_prd_shift_swap_approval.sql)
12. [`20261104_workforce_prd_demo_swap_flows.sql`](./migrations/20261104_workforce_prd_demo_swap_flows.sql)
13. [`20261104_workforce_prd_swap_event_guards.sql`](./migrations/20261104_workforce_prd_swap_event_guards.sql)
14. [`20261104_workforce_prd_shift_overlap_month_lock.sql`](./migrations/20261104_workforce_prd_shift_overlap_month_lock.sql)
15. [`20261104_workforce_prd_bulk_employee_import.sql`](./migrations/20261104_workforce_prd_bulk_employee_import.sql)
16. [`20261104_workforce_prd_demo_bulk_import.sql`](./migrations/20261104_workforce_prd_demo_bulk_import.sql)
17. [`20261104_workforce_prd_auto_schedule_drafts.sql`](./migrations/20261104_workforce_prd_auto_schedule_drafts.sql)
18. [`20261104_workforce_prd_demo_auto_draft.sql`](./migrations/20261104_workforce_prd_demo_auto_draft.sql)
19. [`20261104_workforce_prd_gps_punch_guard.sql`](./migrations/20261104_workforce_prd_gps_punch_guard.sql)
20. [`20261104_workforce_prd_demo_departments_templates_seed.sql`](./migrations/20261104_workforce_prd_demo_departments_templates_seed.sql)
21. [`20261104_workforce_prd_private_wages.sql`](./migrations/20261104_workforce_prd_private_wages.sql)
22. [`20261104_workforce_prd_leave_policy_versions.sql`](./migrations/20261104_workforce_prd_leave_policy_versions.sql)
23. [`20261104_workforce_prd_leave_pending_ledger.sql`](./migrations/20261104_workforce_prd_leave_pending_ledger.sql)
24. [`20261104_workforce_prd_request_approval_stages.sql`](./migrations/20261104_workforce_prd_request_approval_stages.sql)
25. [`20261104_workforce_prd_demo_leave_api.sql`](./migrations/20261104_workforce_prd_demo_leave_api.sql)
26. [`20261104_workforce_prd_demo_leave_seed.sql`](./migrations/20261104_workforce_prd_demo_leave_seed.sql)
27. [`20261104_workforce_prd_demo_leave_stage_guard.sql`](./migrations/20261104_workforce_prd_demo_leave_stage_guard.sql)
28. [`20261104_workforce_prd_approval_policy_balances.sql`](./migrations/20261104_workforce_prd_approval_policy_balances.sql)
29. [`20261104_workforce_prd_demo_custom_leave_kinds.sql`](./migrations/20261104_workforce_prd_demo_custom_leave_kinds.sql)
30. [`20261104_workforce_prd_attendance_anomalies.sql`](./migrations/20261104_workforce_prd_attendance_anomalies.sql)
31. [`20261104_workforce_prd_private_evidence_bucket.sql`](./migrations/20261104_workforce_prd_private_evidence_bucket.sql)
32. [`20261104_workforce_prd_evidence_approval_guard.sql`](./migrations/20261104_workforce_prd_evidence_approval_guard.sql)
33. [`20261104_workforce_prd_shift_time_move.sql`](./migrations/20261104_workforce_prd_shift_time_move.sql)
34. [`20261104_workforce_prd_demo_shift_move.sql`](./migrations/20261104_workforce_prd_demo_shift_move.sql)
35. [`20261104_workforce_prd_month_wage_privacy.sql`](./migrations/20261104_workforce_prd_month_wage_privacy.sql)
36. [`20261105_workforce_line_identity_queue.sql`](./migrations/20261105_workforce_line_identity_queue.sql)
37. [`20261105_workforce_line_delivery_claim_ack.sql`](./migrations/20261105_workforce_line_delivery_claim_ack.sql)
38. [`20261105_workforce_line_scheduled_dispatch.sql`](./migrations/20261105_workforce_line_scheduled_dispatch.sql)
39. [`20261105_workforce_line_service_role_grants_fix.sql`](./migrations/20261105_workforce_line_service_role_grants_fix.sql)
40. [`20261105_workforce_company_schedule_rules.sql`](./migrations/20261105_workforce_company_schedule_rules.sql)
41. [`20261105_workforce_demo_company_schedule_rules.sql`](./migrations/20261105_workforce_demo_company_schedule_rules.sql)
42. [`20261105_workforce_cross_branch_assignments.sql`](./migrations/20261105_workforce_cross_branch_assignments.sql)
43. [`20261105_workforce_demo_cross_store_support.sql`](./migrations/20261105_workforce_demo_cross_store_support.sql)
44. [`20261105_workforce_dynamic_qr_clock.sql`](./migrations/20261105_workforce_dynamic_qr_clock.sql)
45. [`20261105_workforce_qr_replay_guard.sql`](./migrations/20261105_workforce_qr_replay_guard.sql)
46. [`20261117151000_workforce_gps_accuracy_guard.sql`](./migrations/20261117151000_workforce_gps_accuracy_guard.sql)
47. [`20261117091700_workforce_null_role_authorization_guard.sql`](./migrations/20261117091700_workforce_null_role_authorization_guard.sql) — 緊急跨企業授權修正，**須在第 46 份之後執行**，勿以檔名排序。
48. [`20261117092800_workforce_employment_status_role_guard.sql`](./migrations/20261117092800_workforce_employment_status_role_guard.sql) — 補強 `wm_set_employment_status`，**須在第 47 份之後執行**。
49. [`20261117192300_workforce_notification_complete_export.sql`](./migrations/20261117192300_workforce_notification_complete_export.sql) — 僅 Owner／HR 的完整通知匯出 RPC，**須在第 48 份之後執行**。
50. [`20261117195000_workforce_archive_gateway.sql`](./migrations/20261117195000_workforce_archive_gateway.sql) — 整合 33 類營運資料的 Owner／HR 權限及分頁 API，**須在第 49 份之後執行**。
51. [`20261117200200_workforce_retire_legacy_archive.sql`](./migrations/20261117200200_workforce_retire_legacy_archive.sql) — 主版已驗收統一 API 後，移除舊通知專用 RPC，**須在第 50 份之後執行**。

52. [`20261208052009_workforce_retire_qr_attendance.sql`](./migrations/20261208052009_workforce_retire_qr_attendance.sql) — 停用 QR 打卡三個 RPC 的公開／員工權限，保留原有紀錄與定位打卡；須在第 51 份後執行。

53. [`20261208052120_workforce_optional_break_punch.sql`](./migrations/20261208052120_workforce_optional_break_punch.sql) — 企業休息打卡選項，預設關閉，保留歷史紀錄。
54. [`20261208052954_workforce_organization_schedule_scope.sql`](./migrations/20261208052954_workforce_organization_schedule_scope.sql) — 組織上下級及員工班表可見範圍。
55. [`20261208054349_workforce_employee_anomaly_explanation.sql`](./migrations/20261208054349_workforce_employee_anomaly_explanation.sql) — 員工本人異常說明及時間，保留原始打卡；已套用共用資料庫。
56. [`20261208054523_workforce_custom_org_levels.sql`](./migrations/20261208054523_workforce_custom_org_levels.sql) — 企業自訂組織層級名稱與數量；指定層級控制組織班表。
57. [`20261208060817_workforce_org_chart_unit_managers.sql`](./migrations/20261208060817_workforce_org_chart_unit_managers.sql) — 平行組織體系、跨據點單位、多單位主管授權及簽核開關。
58. [`20261208061340_workforce_org_chart_scope_audit.sql`](./migrations/20261208061340_workforce_org_chart_scope_audit.sql) — 主管授權異動稽核、避免換班跨越授權範圍。
59. [`20261208062120_workforce_matrix_review_delegation.sql`](./migrations/20261208062120_workforce_matrix_review_delegation.sql) — 兼任組織、七類簽核權限、期間代理。
60. [`20261208062220_workforce_scoped_attendance_refresh.sql`](./migrations/20261208062220_workforce_scoped_attendance_refresh.sql) — 正式異常查閱時自動更新已結束班次、限制本人或授權組織，無新增排程。
61. [`20261208062303_workforce_org_history_effective_import.sql`](./migrations/20261208062303_workforce_org_history_effective_import.sql) — 歷史組織、批次匯入預覽、異動生效日。
62. [`20261208063025_workforce_delegated_availability_scope.sql`](./migrations/20261208063025_workforce_delegated_availability_scope.sql) — 代理可排班審核、兼任據點保護。
63. [`20261208063214_workforce_org_member_read_grants.sql`](./migrations/20261208063214_workforce_org_member_read_grants.sql) — 組織欄位讀取授權。
64. [`20261208065606_workforce_org_schedule_write_permission.sql`](./migrations/20261208065606_workforce_org_schedule_write_permission.sql) — 排班修改權限與簽核權獨立。

## 已部署情況與重建注意事項

- 前四份最初透過 Supabase `apply_migration` 套用，已在遠端遷移歷史中。
- 第 5–20 份先前以 Supabase SQL 即時套用，**已真正存在遠端資料庫，但尚未另外登記進 `supabase_migrations.schema_migrations`**。檔案已提交到 GitHub 作為版本化原始資料。請勿在同一正式環境直接重跑全套 SQL；重建應先於隔離的空資料庫依序測試。
- 第 21–51 份以 Supabase migration 或 SQL 套用（具體 SQL 版本已提交 GitHub）；**先遵照順序在隔離資料庫演練，不要在已建立的正式資料庫整套重跑**。
- 歷史 LINE Edge 排程建立於第 38 份，已由第 65、66 份取代；原 Edge 業務原始碼從 MAIN 移除。正式環境 wm-line 已實體刪除，管理清單不含其 slug，舊 URL HTTP 404；正式 SQL RPC 保持可用。
- 不執行清空或 TRUNCATE，原預約／叫號和人資 DEMO 資料皆保留。
- 函式及 RLS 的完整正式驗證，必須使用不同權限的真實測試帳號及資料庫交易測試；不能單憑部署判定全案完成。

- **2026-11-17 GPS 驗收：** 第 46 份已套用遠端並在 `BEGIN ... ROLLBACK` 中驗證：超大定位誤差被拒、正常有效定位可打卡、相同冪等鍵重送不重複新增、同鍵改打卡類型被拒。此測試沒有保留打卡資料，也沒有改動其他專案。

- **2026-11-17 NULL 角色權限修正（第 47 份）：** 已於既有 Workforce Supabase 後端正式套用，僅替換 13 個 `public.wm_*` SECURITY DEFINER 函式的角色拒絕判斷；在回滾交易演練及正式交易中，以實際員工／HR 身分確認跨企業薪資、月報、LINE 統計均受拒絕，企業 HR 的本企業薪資統計仍可用。**此變更影響共用 Supabase 後端，但不修改 `release` 前端分支；其他產品 schema 和資料未動。**

- **2026-11-17 就業狀態授權補強（第 48 份）：** 已在回滾演練驗證後套用共用 Supabase，修正 `wm_set_employment_status` 未授權跨企業人員的空角色拒絕問題；既有員工狀態、分店與原始出勤資料均未更動。

- **2026-11-17 第 49 份驗收：** 在交易回滾測試後套用通知完整匯出 RPC；一般人事收件匣 RLS 保留個人可見，Owner／HR 以特殊匯出 RPC 取得指定企業全部通知並核對筆數。實測 HR 一般視圖 13 筆、授權匯出 75 筆，員工或跨企業要求拒絕；其他專案資料未更動。

- **2026-11-17 第 50 份驗收：** 授權封存 API 已透過交易回滾演練及正式套用；針對 HR 測試 33 種白名單資料來源、完整通知數量核對、跨企業/一般員工/邀請憑證表格存取拒絕。前端所有 33 類資料均走同一授權函式，避免混用個人 RLS 清單造成漏匯出。仍非 Auth／Storage 備份及跨表交易一致性還原。

- **2026-11-17 第 51 份驗收：** GitHub Pages 兩個測試入口的 `app.js` 與 `main` 一致，均使用 `wm_archive_table_page`。原通知專用 RPC 已回滾演練確認無相依性後正式移除；統一 API 保留。避免重複維護兩條相同用途的後端程式。

- **2026-12-08 第 52 份驗證：** 已套用共用 Supabase。authenticated 與 anon 均不能執行 QR 打卡、發行或設定三個 RPC；authenticated 仍可執行 `wm_clock`，原有 GPS、本人打卡、歷史紀錄均保留。

- **2026-12-08 第 53 份驗證：** 已套用共用 Supabase；QA 企業回滾交易驗證負責人可設定、一般員工及跨企業修改被拒絕、關閉時休息開始／結束被拒絕但上下班可打卡、開啟時兩種休息打卡可用。未保留測試打卡或設定資料。

- **2026-12-08 第 54 份驗證：** 已套用共用 Supabase。隔離 QA 企業回滾測試通過所屬科、上級部、本人班表、禁止跨企業查詢／員工改設定、組織循環防護及不回傳班表備註；測試資料均回滾。

- **2026-12-08 第 55 份驗證：** 已套用共用 Supabase。QA 企業回滾測試通過自訂名稱、12 層定義、刪除閒置層級、保護使用中層級、限制實際組織深度、指定上／下層班表、員工與跨企業設定拒絕、本人班表隔離；試用前端函式另驗證 15 層與可見範圍。舊有相對層級設定保留至企業首次儲存新版設定，未修改既有員工歸屬。

- **2026-12-08 第 56 份驗證：** 已套用共用 Supabase。QA 企業交易回滾測試通過平行體系隔離、管理下級、跨單位明確授權、關閉簽核保留管理範圍、禁止自行審核、跨企業與主管自行修改組織拒絕、使用中單位禁止刪除。舊主管直屬鏈權限不自動改寫。

- 第 57 份已套用：明確單位管理排除企業負責人及 HR，換班核准須有雙方授權，主管範圍與簽核開關變更列入稽核。此追加遷移仍需完整操作驗收。

- [`20261208063214_workforce_org_member_read_grants.sql`](./migrations/20261208063214_workforce_org_member_read_grants.sql)：正式帳號會員查詢補齊四個組織欄位的 SELECT 權限，保留 RLS 及薪資欄位保護。

- **2026-12-08 進階組織 QA：** 已套用兼任、分類簽核、代理、歷史、有效日期及匯入預覽相關遷移。隔離 QA 回滾測試確認兼任範圍、代理撤銷、跨企業匯出拒絕、預覽無寫入、異動計畫生效及歷史資料不變；排班權限遷移另驗證關閉排班權仍可簽核，新增／發布／刪除／改期均拒絕，反向權限亦通過。所有測試資料回滾。

65. [20261208071808_workforce_line_sql_gateway.sql](./migrations/20261208071808_workforce_line_sql_gateway.sql) — LINE SQL gateway、Vault、事件驅動 pg_net 佇列。
66. [20261208072127_workforce_line_retire_edge_dispatch.sql](./migrations/20261208072127_workforce_line_retire_edge_dispatch.sql) — 停止原五分鐘 Edge 排程與舊 claim/ack 授權。新環境需安全設定工作怪獸專用 Vault secret，再由可信資料庫管理員執行 `wm_private.wm_line_activate()`。

## 職位與組織班表可見權限（2026-12-08）

- 在既有組織／LINE 遷移之後執行 [`20261208150700_workforce_position_schedule_visibility.sql`](./migrations/20261208150700_workforce_position_schedule_visibility.sql)、[`20261208151000_workforce_schedule_legacy_manager_visibility.sql`](./migrations/20261208151000_workforce_schedule_legacy_manager_visibility.sql)，兩份均已透過 Supabase migration 套用共用資料庫。
- 私有 schema 保存規則、版本與歷史；設定／預覽僅 owner、HR；正式班表查詢仍限制在職本人與同企業已發布班次。不修改原本管理班表寫入及簽核授權。既有企業未啟用新規則時沿用舊設定，主管仍保留管理範圍；首次啟用後未匹配的一般員工預設僅本人。明確禁止優先，本人始終可見。
- 已使用隔離 QA 企業在 rollback 交易測試跨單位、職位過濾、禁止、負責人、主管、競爭版本、跨企業、員工無設定/預覽權、班表 RPC 與本人模式；未保存任何 QA 規則。
