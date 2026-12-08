"""RPT-03 via actual built admin HTML, with no network requests leaving the fixture."""
import importlib.util
import os
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location("admin_qa", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
base = admin.fixture
CUSTOM = "custom_isolatedplan"


class ReportFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.show_custom = True
        self.leave_reads = 0
        self.hold_leave = False
        self.held = []
        for i, leave_kind in enumerate((CUSTOM, "annual")):
            self.requests.append(dict(id=base.uid(114 + i), tenant_id=base.T, member_id=base.MEMBERS["employee"]["id"],
                kind="leave", status="approved", leave_kind=leave_kind, leave_policy_id=base.uid(104 + i),
                starts_at=base.at(base.TODAY, 10 + i), ends_at=base.at(base.TODAY, 11 + i), created_at=base.NOW.isoformat()))

    def rows(self, endpoint, role):
        rows = super().rows(endpoint, role)
        if endpoint == "wm_leave_policies":
            return rows + ([dict(id=base.uid(104), tenant_id=base.T, leave_kind=CUSTOM, label="測試專案假",
                        is_active=True, effective_from="2020-01-01", accrual_basis="calendar")] if self.show_custom else [])
        return rows

    def _route(self, route):
        url = urlparse(route.request.url)
        if url.path == "/rest/v1/wm_requests" and parse_qs(url.query).get("kind") == ["eq.leave"]:
            self.leave_reads += 1
            if self.hold_leave:
                self.held.append(route)
                return
        return super()._route(route)


def check(browser, role, width):
    f = ReportFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as ctx:
        ctx.route("**/*", f.route)
        page = ctx.new_page()
        page.on("pageerror", lambda err: f.errors.append(("pageerror", str(err))))
        page.goto(base.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("fixture-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        base.go(page, "reports")
        mode, leave = page.locator("#detailMode"), page.locator("#detailLeaveKind")
        query = page.locator('[data-extra="runAttendanceDetail"]')
        export = page.locator('[data-extra="exportAttendanceDetail"]')
        rows = page.locator("#detailResultRows")
        mode.select_option("leave")
        leave.select_option(CUSTOM)
        query.click()
        rows.get_by_text("測試專案假", exact=True).wait_for()
        assert export.is_enabled()
        from_value, to_value = [page.locator(selector).input_value() for selector in ("#detailFrom", "#detailTo")]
        initial_reads = f.leave_reads
        base.go(page, "schedule")
        base.go(page, "reports")
        assert mode.input_value() == "leave" and leave.input_value() == CUSTOM
        assert [page.locator(selector).input_value() for selector in ("#detailFrom", "#detailTo")] == [from_value, to_value]
        assert rows.get_by_text("測試專案假", exact=True).count() == 0 and export.is_disabled()
        assert f.leave_reads == initial_reads
        query.click()
        rows.get_by_text("測試專案假", exact=True).wait_for()
        assert export.is_enabled()
        f.show_custom = False
        page.locator("#refreshBtn").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        assert leave.input_value() == CUSTOM, f"Refresh silently changed the removed custom leave filter to all; old CSV still enabled: {export.is_enabled()}"
        assert leave.locator("option:checked").is_disabled()
        assert rows.get_by_text("測試專案假", exact=True).count() == 0 and export.is_disabled()
        requests_before = f.leave_reads
        query.click()
        page.locator("#toast").get_by_text("原篩選條件已不可用，請重新選擇").wait_for(state="attached")
        assert f.leave_reads == requests_before and export.is_disabled()
        leave.select_option("annual")
        query.click()
        rows.get_by_text("特休", exact=True).wait_for()
        assert rows.get_by_text("測試專案假", exact=True).count() == 0 and export.is_enabled()
        page.locator("#refreshBtn").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        assert leave.input_value() == "annual" and export.is_disabled()
        assert rows.get_by_text("特休", exact=True).count() == 0
        f.hold_leave = True
        with page.expect_request(lambda r: "kind=eq.leave" in r.url):
            query.click()
        reset = page.get_by_role("button", name="重設篩選條件")
        reset.click()
        assert mode.input_value() == "punch" and export.is_disabled()
        assert page.locator("#detailResultStatus").inner_text().startswith("已重設篩選")
        for request in f.held:
            with page.expect_response(lambda r: "kind=eq.leave" in r.url):
                request.fulfill(headers=f.headers, json=[])
        assert rows.get_by_text("特休", exact=True).count() == 0 and export.is_disabled()
        assert page.locator("#detailResultStatus").inner_text().startswith("已重設篩選")
        f.hold_leave = False
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print("PASS: RPT-03", role, width, "px; stale CSV revoked, unavailable leave filter unbroadened, explicit requery works")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        for role, width in (("owner", 1366), ("hr", 390)):
            check(browser, role, width)
        browser.close()
