"""SCH-06: verify the built admin form with a fake server; nothing is saved remotely."""
import importlib.util
import json
import os
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location("admin_qa", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
base = admin.fixture


class TemplateFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.templates = []

    def _route(self, route):
        req = route.request
        url = urlparse(req.url)
        if url.hostname == "unapiwajmgqqtdkixaab.supabase.co" and url.path == "/rest/v1/wm_shift_templates" and req.method == "POST":
            self.templates.append(json.loads(req.post_data))
            return route.fulfill(headers=self.headers, status=201, json=[])
        return super()._route(route)


def check(browser, role, width):
    f = TemplateFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as ctx:
        ctx.route("**/*", f.route)
        page = ctx.new_page()
        page.on("pageerror", lambda exc: f.errors.append(("pageerror", str(exc))))
        page.goto(base.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role+"@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("fixture-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        base.go(page, "schedule")
        trigger = page.locator('[data-action="newTemplate"]')
        trigger.click()
        form = page.locator('#overlay form[data-form="template"]')
        start, end, pause = (form.locator("#"+key) for key in ("starts_local", "ends_local", "break_minutes"))
        save = form.get_by_role("button", name="儲存班型")
        name = form.locator('input[name="name"]')
        name.fill("隔離短班")
        start.fill("09:00")
        end.fill("09:30")
        pause.fill("60")
        hint = form.locator("#wfTemplateDurationHint")
        if not hint.count():
            with page.expect_request(lambda req: urlparse(req.url).path == "/rest/v1/wm_shift_templates" and req.method == "POST"):
                save.click()
            base.assert_closed(page)
        assert not f.templates, "The baseline UI saved a 60-minute break in a 30-minute template"
        save.click()
        assert hint.inner_text() == "休息時間須短於班型長度（30 分鐘）。"
        assert pause.evaluate("(el) => !el.validity.valid")
        pause.fill("30")
        save.click()
        assert not f.templates and hint.inner_text() == "休息時間須短於班型長度（30 分鐘）。"
        pause.fill("0")
        save.click()
        base.assert_closed(page)
        assert f.templates[-1] == {"tenant_id": base.T, "name": "隔離短班", "starts_local": "09:00", "ends_local": "09:30", "break_minutes": 0}

        trigger.click()
        name.fill("隔離跨午夜")
        start.fill("23:45")
        end.fill("00:15")
        pause.fill("45")
        save.click()
        assert len(f.templates) == 1 and hint.inner_text() == "休息時間須短於班型長度（30 分鐘）。"
        pause.fill("10")
        save.click()
        base.assert_closed(page)
        assert len(f.templates) == 2 and f.templates[-1] == {"tenant_id": base.T, "name": "隔離跨午夜", "starts_local": "23:45", "ends_local": "00:15", "break_minutes": 10}
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print("PASS: SCH-06", role, width, "px; zero/equal/over-length and midnight fixture verified")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        for role, width in (("owner", 1366), ("hr", 390)):
            check(browser, role, width)
        browser.close()
