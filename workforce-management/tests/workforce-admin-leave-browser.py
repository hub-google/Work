"""Playwright against the built /admin/ entry, with synthetic identities and leave balances only."""
import importlib.util
import json
import mimetypes
import os
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "workforce_isolated", Path(__file__).with_name("workforce-isolated-browser.py")
)
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
STATIC = fixture.ROOT / "dist"
PAST_DAY = "2025-02-27"


class AdminLeaveFixture(fixture.Fixture):
    def __init__(self):
        super().__init__()
        self.lookups = []
        self.simulated_grants = []

    def _route(self, route):
        url = urlparse(route.request.url)
        if url.hostname == "workmonster-fixture.invalid":
            relative = url.path.lstrip("/")
            asset = (STATIC / (relative + ("index.html" if relative.endswith("/") else ""))).resolve()
            if STATIC not in asset.parents or not asset.is_file():
                return route.fulfill(status=404, body="not found")
            return route.fulfill(
                body=asset.read_bytes(), content_type=mimetypes.guess_type(str(asset))[0]
            )
        if (url.hostname == "unapiwajmgqqtdkixaab.supabase.co"
                and url.path == "/rest/v1/rpc/wm_grant_leave_hours" and route.request.method == "POST"):
            args = json.loads(route.request.post_data or "{}")
            role = route.request.headers.get("authorization", "").removeprefix("Bearer wm-fixture-")
            assert role in ("owner", "hr") and args["p_tenant"] == fixture.T
            self.simulated_grants.append(args)
            return route.fulfill(headers=self.headers, json={"id": fixture.uid(97), "hours": args["p_hours"]})
        if (url.hostname == "unapiwajmgqqtdkixaab.supabase.co"
                and url.path == "/rest/v1/rpc/wm_leave_balances" and route.request.method == "POST"):
            role = route.request.headers.get("authorization", "").removeprefix("Bearer wm-fixture-")
            args = json.loads(route.request.post_data or "{}")
            assert args["p_tenant"] == fixture.T
            assert args["p_member"] in {m["id"] for m in self.rows("wm_members", role)}
            self.lookups.append((role, args["p_member"], args["p_on"]))
            result = []
            if args["p_on"] == PAST_DAY:
                assert role in ("owner", "hr")
                result = [{
                    "policy_id": fixture.uid(50), "kind": "annual", "label": "隔離舊假別",
                    "year": 2024, "starts_on": "2024-02-29", "ends_before": "2025-02-28",
                    "yearly_basis": "anniversary", "granted_hours": 40, "carryover_hours": 3,
                    "approved_hours": 28, "pending_hours": 3, "remaining_hours": 12,
                }]
            return route.fulfill(
                headers=self.headers, body=json.dumps(result, ensure_ascii=False)
            )
        return super()._route(route)


def check(browser, role, width):
    f = AdminLeaveFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as context:
        context.route("**/*", f.route)
        page = context.new_page()
        page.on("pageerror", lambda err: f.errors.append(("pageerror", str(err))))
        page.goto(fixture.ORIGIN + "/admin/")
        page.locator("#authBtn").click()
        page.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        page.get_by_label("密碼", exact=True).fill("test-only-password")
        page.locator("#authSubmit").click()
        page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        if role == "employee":
            assert page.locator("#pageTitle").inner_text() == "員工請使用工作入口"
            assert page.get_by_role("link", name="開啟員工工作入口").count() == 1
            assert page.locator("#nav [data-tab=requests]").is_hidden()
        else:
            fixture.go(page, "requests")
            page.get_by_role("heading", name="假別政策與生效版本").wait_for()
            assert page.locator('[data-action="newLeaveRequest"]').count() == 0
            assert page.get_by_role("heading", name="申請紀錄").count() == 0
        if role in ("owner", "hr"):
            page.locator('[data-extra="newLeaveGrant"]').click()
            grant = page.locator('#overlay form[data-form="leave_grant"]')
            hours, member, year = (grant.locator(s) for s in ('#hours', '[name="member_id"]', '#year'))
            assert hours.input_value() == "" and not grant.evaluate("el=>el.checkValidity()")
            for amount in ("0", "8.25", "4000"):
                hours.fill(amount)
                assert hours.evaluate("el=>el.validity.valid")
            for amount in ("-1", "8.251", "4000.01"):
                hours.fill(amount)
                assert not hours.evaluate("el=>el.validity.valid")
            hours.fill("8.25")
            year.fill(str(int(year.input_value()) + 1))
            assert hours.input_value() == "" and not grant.evaluate("el=>el.checkValidity()")
            hours.fill("60")
            original = member.input_value()
            alternate = next(v for v in member.locator("option").evaluate_all("els=>els.map(e=>e.value)") if v != original)
            member.select_option(alternate)
            assert hours.input_value() == "" and not grant.evaluate("el=>el.checkValidity()")
            hours.fill("64")
            member.select_option(original)
            assert hours.input_value() == ""
            assert not f.simulated_grants
            hours.fill("7.25")
            expected = {"p_tenant": fixture.T, "p_member": original, "p_year": int(year.input_value()),
                        "p_kind": grant.locator("#leave_kind").input_value(), "p_hours": 7.25}
            grant.get_by_role("button", name="儲存員工額度").click()
            grant.wait_for(state="hidden")
            assert f.simulated_grants == [expected], "Only the current explicit amount can reach the fake RPC"
            assert page.locator("#balanceMember").count() == 1, "Enterprise leave settings lost the balance lookup"
            member_id = fixture.MEMBERS["peer"]["id"]
            page.locator("#balanceMember").select_option(member_id)
            page.locator("#wfBalanceDate").fill(PAST_DAY)
            page.locator('[data-extra="lookupLeaveBalance"]').click()
            output = page.locator("#wfBalanceOutput")
            output.get_by_text("可用 12 小時").wait_for()
            text = output.inner_text()
            assert "2024-02-29 ～ 2025-02-27" in text and "待審保留 3 小時" in text
            assert (role, member_id, PAST_DAY) in f.lookups
            page.locator("#wfBalanceDate").fill("2025-02-28")
            assert output.get_by_text("可用 12 小時").count() == 0
            page.locator('[data-extra="lookupLeaveBalance"]').click()
            output.get_by_text("這個日期沒有可顯示的生效假別。").wait_for()
            assert (role, member_id, "2025-02-28") in f.lookups
        else:
            assert page.locator('[data-extra="newLeaveGrant"]').count() == 0
            assert page.locator("#balanceMember").count() == 0
            assert all(day == fixture.TODAY.isoformat() for _, _, day in f.lookups)
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print("PASS: /admin/", role, width, "px; leave balance permission and employee operations separation")


if __name__ == "__main__":
    if not (STATIC / "admin" / "index.html").exists():
        raise SystemExit("Build first: (cd workforce-management && node cf-pages-build.mjs)")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        for role, width in (("owner", 1366), ("hr", 390), ("manager", 1366), ("employee", 390)):
            check(browser, role, width)
        browser.close()
