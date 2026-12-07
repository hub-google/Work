"""ATT-06 built enterprise UI; all coordinates and saves are local fixture data."""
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


class BranchFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.saves = []

    def _route(self, route):
        request = route.request
        url = urlparse(request.url)
        if url.hostname == "unapiwajmgqqtdkixaab.supabase.co" and url.path == "/rest/v1/wm_branches" and request.method == "PATCH":
            self.saves.append(json.loads(request.post_data))
            return route.fulfill(headers=self.headers, json=[])
        return super()._route(route)


def check(browser, role, width):
    fixture = BranchFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as ctx:
        ctx.route("**/*", fixture.route)
        page = ctx.new_page()
        page.on("pageerror", lambda exc: fixture.errors.append(("pageerror", str(exc))))
        page.goto(base.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("fixture-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        base.go(page, "settings")
        trigger = page.locator('[data-action="gpsEdit"]').first
        trigger.click()
        form = page.locator('#overlay form[data-form="branch_gps"]')
        toggle, latitude, longitude = (form.locator("#"+key) for key in ("gps_required", "latitude", "longitude"))
        save = form.get_by_role("button", name="儲存打卡規則")
        toggle.select_option("true")
        hint = form.locator("#wfGpsSettingsHint")
        if not hint.count():
            with page.expect_request(lambda req: urlparse(req.url).path.endswith("/wm_branches") and req.method == "PATCH"):
                save.click()
            base.assert_closed(page)
        assert not fixture.saves, "The UI let a GPS-required store save without coordinates"
        assert hint.inner_text() == "啟用強制定位前，請填寫門市的緯度與經度。"
        assert latitude.evaluate("(el) => el.required") and longitude.evaluate("(el) => el.required")
        latitude.fill("91")
        longitude.fill("181")
        save.click()
        assert latitude.evaluate("(el) => !el.validity.valid") and longitude.evaluate("(el) => !el.validity.valid")
        assert not fixture.saves
        latitude.fill("0")
        longitude.fill("0")
        save.click()
        base.assert_closed(page)
        assert fixture.saves[-1] == {"gps_required": True, "latitude": 0, "longitude": 0, "radius_m": 100}
        trigger.click()
        toggle.select_option("false")
        latitude.fill("25")
        save.click()
        assert hint.inner_text() == "門市緯度與經度需一併填寫，或一併留空。"
        assert len(fixture.saves) == 1
        latitude.fill("")
        save.click()
        base.assert_closed(page)
        assert fixture.saves[-1] == {"gps_required": False, "latitude": None, "longitude": None, "radius_m": 100}
        assert len(fixture.saves) == 2 and not fixture.errors and not fixture.writes
        print("PASS: ATT-06", role, width, "px; empty, partial and out-of-range rejected, zero pair valid, optional empty allowed")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        for role, width in (("owner", 1366), ("hr", 390)):
            check(browser, role, width)
        browser.close()
