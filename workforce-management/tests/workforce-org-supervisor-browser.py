"""ORG-09 through the built enterprise admin UI; no requests leave this fixture."""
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


class SupervisorFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.edits = []

    def rows(self, endpoint, role):
        rows = super().rows(endpoint, role)
        if endpoint != "wm_members":
            return rows
        updates = {
            base.MEMBERS["manager"]["id"]: {"status": "inactive"},
            base.MEMBERS["employee"]["id"]: {"reports_to": base.MEMBERS["manager"]["id"]},
            base.MEMBERS["peer"]["id"]: {"reports_to": base.MEMBERS["owner"]["id"]},
        }
        return [dict(row, **updates.get(row["id"], {})) for row in rows]

    def _route(self, route):
        req = route.request
        url = urlparse(req.url)
        if url.hostname == "unapiwajmgqqtdkixaab.supabase.co" and url.path == "/rest/v1/rpc/wm_org_set_member" and req.method == "POST":
            self.edits.append(json.loads(req.post_data))
            return route.fulfill(headers=self.headers, json={"ok": True})
        return super()._route(route)


def check(browser, role, width):
    f = SupervisorFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as ctx:
        ctx.route("**/*", f.route)
        page = ctx.new_page()
        page.on("pageerror", lambda exc: f.errors.append(("pageerror", str(exc))))
        page.goto(base.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("fixture-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        base.go(page, "org")
        owner = base.MEMBERS["owner"]["id"]
        worker = base.MEMBERS["employee"]["id"]
        overlay = page.locator("#overlay")
        def form_for(member):
            page.locator(f'[data-org="edit"][data-id="{member}"]').first.click()
            return overlay.locator('form[data-form="wf_org_edit"]')
        form = form_for(worker)
        form.locator('[name="p_job_title"]').fill("測試只想改職稱")
        save = form.get_by_role("button", name="儲存組織設定")
        if save.is_enabled():
            with page.expect_request(lambda req: urlparse(req.url).path.endswith("/wm_org_set_member")):
                save.click()
            base.assert_closed(page)
        assert not f.edits, "Editing only the title silently removed the original supervisor"
        chooser = form.locator('[name="p_reports_to"]')
        assert chooser.locator("option:checked").inner_text() == "原直屬主管已不可用，請重新選擇"
        assert overlay.get_by_text("原直屬主管已不可用，請重新選擇", exact=True).count() >= 1
        assert save.is_disabled()
        chooser.select_option(owner)
        assert save.is_enabled()
        save.click()
        base.assert_closed(page)
        assert f.edits[-1]["p_reports_to"] == owner and f.edits[-1]["p_job_title"] == "測試只想改職稱"

        form = form_for(worker)
        chooser.select_option("")
        assert save.is_enabled()
        save.click()
        base.assert_closed(page)
        assert len(f.edits) == 2 and f.edits[-1]["p_member"] == worker and f.edits[-1]["p_reports_to"] is None

        form_for(base.MEMBERS["peer"]["id"])
        assert chooser.input_value() == owner and save.is_enabled()
        overlay.locator('[data-action="closeModal"]').first.click()
        base.assert_closed(page)
        assert len(f.edits) == 2 and not f.errors and not f.writes, (f.edits, f.errors, f.writes)
        print("PASS: ORG-09", role, width, "px; no silent hierarchy clear, explicit reassignment and clearing only in fixture")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        for role, width in (("owner", 1366), ("hr", 390)):
            check(browser, role, width)
        browser.close()
