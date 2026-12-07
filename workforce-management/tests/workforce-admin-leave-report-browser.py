"""Actual admin app against a network-isolated, read-only historical leave fixture."""
import csv
import importlib.util
import os
from pathlib import Path
from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location("admin", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
VOL, CLASS = "custom_volunteer", "custom_training"
OLD, NEW, TRAINING = "公益志工假（舊制）", "志工服務假", "教育訓練假"

class Fixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.reads = []
        self.policies = [dict(id=fx.uid(i), tenant_id=fx.T, leave_kind=kind, effective_from=day, label=label)
                         for i, kind, day, label in [
                             (51, VOL, "2025-01-01", OLD), (52, VOL, "2025-06-01", NEW),
                             (53, CLASS, "2025-03-01", TRAINING), (54, CLASS, "2025-06-01", OLD)]]
        self.requests = [dict(id=fx.uid(i), tenant_id=fx.T, member_id=fx.MEMBERS["employee"]["id"],
                              kind="leave", status="approved", leave_kind=kind, leave_policy_id=fx.uid(policy),
                              starts_at="2025-05-02T09:00:00+08:00", ends_at="2025-05-02T11:00:00+08:00")
                         for i, kind, policy in [(70, VOL, 51), (71, CLASS, 53)]]

    def rows(self, endpoint, role):
        result = super().rows(endpoint, role)
        return result + self.policies if endpoint == "wm_leave_policies" else result

    def select(self, endpoint, role, q):
        result = super().select(endpoint, role, q)
        if endpoint == "wm_requests" and "offset" in q:
            assert q.get("tenant_id") == ["eq." + fx.T]
            self.reads.append(q.get("leave_kind", []))
            if q.get("leave_kind"):
                result = [r for r in result if "eq." + r["leave_kind"] == q["leave_kind"][0]]
        return result


def check(browser, role, width):
    f = Fixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block", accept_downloads=True) as c:
        c.route("**/*", f.route)
        p = c.new_page()
        p.on("pageerror", lambda e: f.errors.append(("pageerror", str(e))))
        p.goto(fx.ORIGIN + "/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        p.get_by_label("密碼", exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(p, "reports")
        p.locator("#detailMode").select_option("leave")
        start, end, menu = (p.locator("#detail" + x) for x in ("From", "To", "LeaveKind"))
        run = p.locator('[data-extra="runAttendanceDetail"]')
        export = p.locator('[data-extra="exportAttendanceDetail"]')
        def query():
            run.click()
            p.wait_for_function("document.querySelector('[data-extra=exportAttendanceDetail]')?.disabled===false")
        label = lambda code: menu.locator(f'option[value="{code}"]').inner_text()
        start.fill("2025-05-01")
        end.fill("2025-05-05")
        menu.select_option(label=OLD)
        query()
        assert f.reads[-1] == ["eq." + VOL], f.reads
        assert label(VOL) == OLD and label(CLASS) == TRAINING
        assert p.locator("#detailResultRows").get_by_text(OLD, exact=True).count() == 1
        with p.expect_download() as waiting:
            export.click()
        file = waiting.value
        try:
            with file.path().open(encoding="utf-8-sig", newline="") as content:
                rows = list(csv.DictReader(content))
            assert [(r["假別"], r["查詢區間重疊分鐘"]) for r in rows] == [(OLD, "120")], rows
        finally:
            file.delete()
        end.fill("2025-06-04")
        assert label(VOL) == NEW and menu.input_value() == VOL and export.is_disabled()
        menu.select_option(CLASS)
        start.fill("2025-02-01")
        end.fill("2025-02-03")
        assert label(CLASS) == TRAINING + "（迄日尚無版本）" and menu.input_value() == CLASS
        query()
        assert f.reads[-1] == ["eq." + CLASS]
        menu.select_option("")
        query()
        assert f.reads[-1] == []
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print(f"PASS: {role} {width}px exact historical name, CSV and retained pre-policy filter")

if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check(browser, "owner", 1366)
        check(browser, "hr", 390)
        browser.close()
