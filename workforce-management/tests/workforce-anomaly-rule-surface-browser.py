"""HR-ATT-05/08: real admin/employee HTML and synthetic read-only routes."""
import importlib.util
import os
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location("admin_qa", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
base = admin.fixture


class RuleFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.case_reads = []

    def rows(self, endpoint, role):
        if endpoint == "wm_attendance_rules":
            return [dict(tenant_id=base.T, grace_minutes=9, anomaly_sla_hours=54, quiet_from="21:00", quiet_until="07:00")]
        if endpoint == "wm_attendance_anomalies":
            member, shift = base.MEMBERS["employee"]["id"], base.uid(101)
            return [{
                "id": base.uid(102), "tenant_id": base.T, "member_id": member, "shift_id": shift,
                "kind": "late", "status": "open", "expected_at": base.at(base.TODAY, 9),
                "observed_at": base.at(base.TODAY, 10), "deviation_minutes": 60,
                "due_at": base.at(base.TODAY, 20), "resolution_note": None,
                "shift": {"id": shift, "tenant_id": base.T, "member_id": member, "branch_id": base.B, "starts_at": base.at(base.TODAY, 9)},
            }]
        return super().rows(endpoint, role)

    def _route(self, route):
        req = route.request
        url = urlparse(req.url)
        if url.hostname == "unapiwajmgqqtdkixaab.supabase.co" and url.path == "/rest/v1/wm_attendance_anomalies" and req.method in ("GET", "HEAD"):
            self.case_reads.append((req.method, parse_qs(url.query)))
        return super()._route(route)


def login(browser, fixture, role, width, entrance):
    ctx = browser.new_context(viewport={"width": width, "height": 900}, service_workers="block")
    ctx.route("**/*", fixture.route)
    page = ctx.new_page()
    page.on("pageerror", lambda exc: fixture.errors.append(("pageerror", str(exc))))
    page.goto(base.ORIGIN + entrance)
    if entrance == "/admin/":
        page.locator("#authBtn").click()
    page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
    page.get_by_label("密碼", exact=True).fill("fixture-only-password")
    page.locator("#authSubmit").click()
    page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
    return ctx, page


def check_admin(browser, role, width):
    f = RuleFixture()
    ctx, page = login(browser, f, role, width, "/admin/")
    with ctx:
        base.go(page, "anomalies")
        page.get_by_role("heading", name="企業異常判定設定").wait_for()
        assert page.get_by_role("heading", name="出勤異常清單").count() == 0
        page.locator('[data-extra="anomalyRule"]').click()
        form = page.locator('#overlay form[data-form="attendance_rule"]')
        assert form.locator("#grace_minutes").input_value() == "9"
        assert form.locator("#anomaly_sla_hours").input_value() == "54"
        page.locator('#overlay [data-action="closeModal"]').first.click()
        base.assert_closed(page)
        page.wait_for_timeout(350)  # Let a legacy queued auto-fetch hit the fixture.
        assert not f.case_reads, f"The rules-only admin page fetched hidden employee attendance cases: {[method for method, _ in f.case_reads]}"
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print("PASS: admin", role, width, "px; existing settings editable, zero case queries, no save")


def check_employee(browser):
    f = RuleFixture()
    ctx, page = login(browser, f, "employee", 390, "/employee/")
    with ctx:
        with page.expect_request(lambda r: r.method == "HEAD" and urlparse(r.url).path == "/rest/v1/wm_attendance_anomalies"):
            base.go(page, "anomalies")
        page.get_by_role("heading", name="出勤異常清單").wait_for()
        page.get_by_text("遲到", exact=True).wait_for()
        assert any(method == "GET" for method, _ in f.case_reads)
        assert page.locator('[data-extra="anomalyRule"]').count() == 0
        assert len(f.case_reads) >= 1
        assert f.case_reads[0][1].get("member_id") == ["eq." + base.MEMBERS["employee"]["id"]]
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print("PASS: independent employee entry retains its existing self-scoped inquiry; no write or LINE request")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check_admin(browser, "owner", 1366)
        check_admin(browser, "hr", 390)
        check_employee(browser)
        browser.close()
