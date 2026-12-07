"""Exercise built /admin/ against isolated schedule-rule versions, without saving any rule."""
import importlib.util
import os
from datetime import date, datetime, timedelta
from pathlib import Path

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "admin", Path(__file__).with_name("workforce-admin-leave-browser.py")
)
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
START = date(2032, 7, 17)


class ScheduleRuleFixture(admin.AdminLeaveFixture):
    def __init__(self, configured):
        super().__init__()
        self.rules_queries = []
        self.configured = configured

    def select(self, endpoint, role, q):
        if endpoint != "wm_schedule_rules":
            return super().select(endpoint, role, q)
        assert q.get("tenant_id") == ["eq." + fx.T]
        self.rules_queries.append(q)
        versions = [
            (START + timedelta(days=i), 600 + i, 480, 2400) for i in range(1, 13)
        ]
        if self.configured:
            versions += [(START - timedelta(days=1), 600, 360, 1800),
                         (START, 0, 540, 2880)]
        filter_date = q.get("effective_from", ["lte.2199-12-31"])[0]
        op, day = filter_date.split(".", 1)
        assert op == "lte"
        return [dict(id=fx.uid(300 + index), tenant_id=fx.T, effective_from=effective.isoformat(),
                     min_rest_minutes=rest, max_shift_minutes=shift, max_week_minutes=week)
                for index, (effective, rest, shift, week)
                in enumerate(sorted(versions, reverse=True)) if effective.isoformat() <= day]


def check(browser, role, width, configured):
    f = ScheduleRuleFixture(configured)
    with browser.new_context(viewport={"width": width, "height": 900},
                             timezone_id="America/Los_Angeles", service_workers="block") as context:
        context.route("**/*", f.route)
        page = context.new_page()
        # In Taipei it is Jul 17, even though the device is still on Jul 16.
        page.clock.set_fixed_time(datetime.fromisoformat("2032-07-16T16:15:00+00:00"))
        page.on("pageerror", lambda err: f.errors.append(("pageerror", str(err))))
        page.goto(fx.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("test-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(page, "schedule")
        heading = page.get_by_role("heading", name="企業排班休息與工時規則")
        heading.wait_for()
        panel = page.locator(".panel").filter(has=heading)
        content = panel.inner_text()
        if configured:
            assert START.isoformat() in content and "540 分鐘" in content and "2880 分鐘" in content, content
            assert panel.locator(".bar-row").filter(has_text="班間最低休息").locator("strong").inner_text() == "0 分鐘"
            assert "尚未設定" not in content
        else:
            assert "尚未設定" in content, content
        assert f.rules_queries, f.trace
        for q in f.rules_queries:
            assert q.get("effective_from")==["lte." + START.isoformat()] and q.get("limit")==["1"], q
            assert q.get("order")==["effective_from.desc"], q
        panel.locator('[data-extra="showScheduleRules"]').click()
        form = page.locator('#overlay form[data-form="schedule_rules"]')
        assert form.locator("#effective_from").input_value() == START.isoformat()
        assert form.locator("#min_rest_minutes").input_value() == "0"
        assert form.locator("#max_shift_minutes").input_value() == ("540" if configured else "0")
        assert form.locator("#max_week_minutes").input_value() == ("2880" if configured else "0")
        form.get_by_role("button", name="取消").click()
        assert not f.writes and not f.errors, (f.writes, f.errors)
        print(f"PASS: {role} {width}px; Taipei rule as-of today; configured={configured}; no save")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check(browser, "owner", 1366, configured=True)
        check(browser, "hr", 390, configured=True)
        check(browser, "hr", 390, configured=False)
        browser.close()
