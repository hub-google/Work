"""Test ORG-13 in the built admin UI without forwarding any requests."""
import importlib.util
import json
import os
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location("admin_qa", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fmod = admin.fixture


class SupportFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.submissions = []

    def rows(self, endpoint, role):
        rows = super().rows(endpoint, role)
        if endpoint == "wm_branches":
            rows += [{"id": fmod.uid(91), "tenant_id": fmod.T, "name": "測試支援門市"}]
        if endpoint == "wm_members" and role in ("owner", "hr"):
            rows += [{**fmod.MEMBERS["employee"], "id": fmod.uid(92), "user_id": fmod.uid(93),
                      "status": "inactive", "employee_code": "OFF-01", "display_name": "測試停用員工"}]
        return rows

    def _route(self, route):
        req = route.request
        url = urlparse(req.url)
        if url.hostname == "unapiwajmgqqtdkixaab.supabase.co" and url.path == "/rest/v1/rpc/wm_assign_branch" and req.method == "POST":
            body = json.loads(req.post_data)
            self.submissions.append(body)
            if body["p_until"] and body["p_until"] < body["p_from"]:
                return route.fulfill(status=400, headers=self.headers, json={"message": "員工、分店或派駐期間格式錯誤"})
            return route.fulfill(headers=self.headers, json={"id": fmod.uid(94)})
        return super()._route(route)


def check(browser, role, width):
    fixture = SupportFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as ctx:
        ctx.route("**/*", fixture.route)
        page = ctx.new_page()
        page.on("pageerror", lambda err: fixture.errors.append(("pageerror", str(err))))
        page.goto(fmod.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("fixture-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fmod.go(page, "employees")
        trigger = page.locator('[data-extra="showBranchSupport"]')
        trigger.click()
        form = page.locator('#overlay form[data-form="assign_branch"]')
        start, end = form.locator("#active_from"), form.locator("#active_until")
        submit = form.get_by_role("button", name="儲存跨店授權")
        member, branch = form.locator('[name="member_id"]'), form.locator('[name="branch_id"]')
        worker, support = fmod.MEMBERS["employee"]["id"], fmod.uid(91)
        member.select_option(worker)
        branch.select_option(support)
        start.fill("2030-05-12")
        end.fill("2030-05-11")
        submit.click()
        hint = form.locator("#wfBranchSupportDateHint")
        error = page.locator("#toast").get_by_text("員工、分店或派駐期間格式錯誤")
        hint.or_(error).first.wait_for(state="attached")
        assert not fixture.submissions, "The reversed date form reached the server"
        assert hint.is_visible() and hint.inner_text() == "結束日期不能早於開始日期。"
        assert end.get_attribute("min") == "2030-05-12"
        assert form.locator('option[value="'+fmod.uid(92)+'"]').count() == 0
        assert member.input_value() == worker and branch.input_value() == support
        assert start.input_value() == "2030-05-12" and end.input_value() == "2030-05-11"
        end.fill("2030-05-12")
        submit.click()
        fmod.assert_closed(page)
        assert fixture.submissions == [{"p_tenant": fmod.T, "p_member": worker, "p_branch": support,
                                        "p_from": "2030-05-12", "p_until": "2030-05-12"}]
        trigger.click()
        member.select_option(worker)
        branch.select_option(support)
        start.fill("2030-05-15")
        assert end.input_value() == ""
        submit.click()
        fmod.assert_closed(page)
        assert len(fixture.submissions) == 2 and fixture.submissions[-1]["p_until"] is None
        assert not fixture.errors and not fixture.writes, (fixture.errors, fixture.writes)
        print("PASS: /admin/", role, width, "px; invalid dates blocked; same-day and open-ended accepted only by the fixture")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        for role, width in (("owner", 1366), ("hr", 390)):
            check(browser, role, width)
        browser.close()
