"""Exercise built /admin/ against isolated schedule-rule versions, without any connected save, with an intercepted save payload for exact minutes."""
import importlib.util
import json
import os
from datetime import date, datetime, timedelta
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "admin", Path(__file__).with_name("workforce-admin-leave-browser.py")
)
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
START = date(2032, 7, 17)


class ScheduleRuleFixture(admin.AdminLeaveFixture):
    def __init__(self, configured, exact_minutes=False):
        super().__init__()
        self.rules_queries = []
        self.configured = configured
        self.exact_minutes = exact_minutes
        self.simulated_saves = []

    def _route(self, route):
        u = urlparse(route.request.url)
        if (self.exact_minutes and u.hostname == 'unapiwajmgqqtdkixaab.supabase.co'
                and u.path == '/rest/v1/rpc/wm_save_schedule_rules' and route.request.method == 'POST'):
            role = route.request.headers.get('authorization', '').removeprefix('Bearer wm-fixture-')
            args = json.loads(route.request.post_data or '{}')
            assert role in ('owner', 'hr') and args['p_tenant'] == fx.T
            self.simulated_saves.append(args)
            return route.fulfill(headers=self.headers,
                                 body=json.dumps({'saved': True, 'effective_from': args['p_effective']}))
        return super()._route(route)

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
                         (START, 0, 545, 2881) if self.exact_minutes else (START, 0, 540, 2880)]
        filter_date = q.get("effective_from", ["lte.2199-12-31"])[0]
        op, day = filter_date.split(".", 1)
        assert op == "lte"
        return [dict(id=fx.uid(300 + index), tenant_id=fx.T, effective_from=effective.isoformat(),
                     min_rest_minutes=rest, max_shift_minutes=shift, max_week_minutes=week)
                for index, (effective, rest, shift, week)
                in enumerate(sorted(versions, reverse=True)) if effective.isoformat() <= day]


def check(browser, role, width, configured, exact_minutes=False):
    f = ScheduleRuleFixture(configured, exact_minutes)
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
        shift, week = (545, 2881) if exact_minutes else (540, 2880) if configured else (0, 0)
        if configured:
            assert START.isoformat() in content and f"{shift} 分鐘" in content and f"{week} 分鐘" in content, content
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
        shift_field = form.locator("#max_shift_minutes")
        week_field = form.locator("#max_week_minutes")
        assert shift_field.input_value() == str(shift)
        assert week_field.input_value() == str(week)
        if exact_minutes:
            submit = form.get_by_role("button", name="儲存排班規則")
            # Retain the integer minutes already stored while changing an unrelated field.
            # Not rounding is important: otherwise the existing caps would be altered.
            rest_field = form.locator("#min_rest_minutes")
            rest_field.fill("625")
            submit.click()
            for _ in range(20):
                if f.simulated_saves or f.errors:
                    break
                page.wait_for_timeout(50)
            assert f.simulated_saves == [dict(p_tenant=fx.T, p_effective=START.isoformat(), p_min_rest=625,
                                              p_max_shift=545, p_max_week=2881)], (
                  "Existing valid minute caps block saving a different field", f.simulated_saves, f.errors)
            page.get_by_text("已儲存", exact=True).wait_for()
            panel.locator('[data-extra="showScheduleRules"]').click()
            for field, invalid_value in ((shift_field, "545.5"), (week_field, "10081"),
                                         (shift_field, "-1"), (week_field, "")):
                original = field.input_value()
                field.fill(invalid_value)
                assert not field.evaluate("(el) => el.validity.valid")
                submit.click()
                field.fill(original)
            assert len(f.simulated_saves) == 1
            shift_field.fill("0")
            week_field.fill("0")
            submit.click()
            form.wait_for(state="hidden")
            assert f.simulated_saves[-1] == dict(p_tenant=fx.T, p_effective=START.isoformat(), p_min_rest=0,
                                                p_max_shift=0, p_max_week=0)
        else:
            form.get_by_role("button", name="取消").click()
        assert not f.writes and not f.errors, (f.writes, f.errors)
        print(f"PASS: {role} {width}px; Taipei rule as-of today; configured={configured}; intercepted saves={len(f.simulated_saves)}; zero connected writes")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check(browser, "owner", 1366, configured=True)
        check(browser, "hr", 390, configured=True)
        check(browser, "hr", 390, configured=False)
        check(browser, "owner", 1366, configured=True, exact_minutes=True)
        check(browser, "hr", 390, configured=True, exact_minutes=True)
        browser.close()
