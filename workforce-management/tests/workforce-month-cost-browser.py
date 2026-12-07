"""Build first, then run against /admin/ with isolated month results and no network writes."""
import csv
import importlib.util
import json
import os
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "admin", Path(__file__).with_name("workforce-admin-leave-browser.py")
)
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
MONTH = "2025-05"


def month(tenant):
    return dict(
        tenant_id=tenant, year=2025, month=5,
        rows=[dict(name=name, employee_code=f"QA-{i}", scheduled_minutes=120,
                   observed_minutes=120, leave_minutes=0, incomplete_count=0,
                   hourly_rate=rate, estimated_cost=cost)
              for i, (name, rate, cost) in enumerate([
                  ("未設定時薪", None, 0), ("時薪未知", None, 273.15),
                  ("確實零元", 0, 0), ("有費率", 200.5, 401),
                  ("數值不完整", 150, "missing")
              ], 1)])


class MonthFixture(admin.AdminLeaveFixture):
    def __init__(self, locked):
        super().__init__()
        self.month_reads = 0
        if locked:
            self.closed_period = dict(id=fx.uid(91), tenant_id=fx.T, year=2025, month=5,
                                      status="closed", closed_at="2025-06-02T02:00:00Z",
                                      snapshot=month(fx.T))

    def _route(self, route):
        url = urlparse(route.request.url)
        if (url.hostname == "unapiwajmgqqtdkixaab.supabase.co"
                and url.path == "/rest/v1/rpc/wm_month_report" and route.request.method == "POST"):
            token = route.request.headers.get("authorization", "")
            assert token == "Bearer wm-fixture-owner"
            assert json.loads(route.request.post_data) == {"p_tenant": fx.T, "p_year": 2025, "p_month": 5}
            self.month_reads += 1
            return route.fulfill(headers=self.headers, body=json.dumps(month(fx.T), ensure_ascii=False))
        return super()._route(route)


def check(browser, role, width, locked):
    fixture = MonthFixture(locked)
    with browser.new_context(viewport={"width": width, "height": 900},
                             service_workers="block", accept_downloads=True) as context:
        context.route("**/*", fixture.route)
        page = context.new_page()
        page.on("pageerror", lambda err: fixture.errors.append(("pageerror", str(err))))
        page.goto(fx.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("test-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(page, "periods")
        page.locator("#monthPicker").fill(MONTH)
        page.locator("#monthPicker").dispatch_event("change")
        if locked:
            page.get_by_text("已鎖定", exact=True).wait_for()
        else:
            page.get_by_text("目前未月結；請先試算並處理異常。", exact=True).wait_for()
            page.locator('[data-action="monthPreview"]').click()
        costs = {}
        for i in range(1, 6):
            row = page.get_by_role("row").filter(has_text=f"QA-{i}")
            row.wait_for()
            costs[f"QA-{i}"] = row.get_by_role("cell").last.inner_text()
        assert list(costs.values()) == ["—", "—", "NT$ 0", "NT$ 401", "—"], costs
        with page.expect_download() as awaited:
            page.locator('[data-action="monthExport"]').click()
        download = awaited.value
        assert download.suggested_filename == f"LINE-Workforce-{MONTH}.csv"
        try:
            with download.path().open(encoding="utf-8-sig", newline="") as result:
                costs_csv = {row["員工編號"]: row["成本預估"] for row in csv.DictReader(result)}
        finally:
            download.delete()
        assert list(costs_csv.values()) == ["", "", "0", "401", ""], (
            "Admin table hides an unconfigured/invalid cost but the CSV disagrees", costs_csv)
        assert fixture.month_reads == (0 if locked else 1), fixture.month_reads
        assert not fixture.writes and not fixture.errors, (fixture.writes, fixture.errors)
        print(f"PASS: /admin/ {role} {width}px {'closed snapshot' if locked else 'preview'}: cost/UI/CSV parity, no writes")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check(browser, "owner", 1366, locked=False)
        check(browser, "hr", 390, locked=True)
        browser.close()
