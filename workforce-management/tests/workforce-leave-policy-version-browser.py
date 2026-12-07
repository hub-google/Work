"""Built /admin/: change a fictional leave policy without resetting its other fields."""
import importlib.util
import json
import os
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "admin", Path(__file__).with_name("workforce-admin-leave-browser.py")
)
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
ACTIVE, EARLIER, LATER = "2025-05-05", "2025-03-03", "2035-01-01"


def version(i, kind, label, day, carry, levels, *, special=True):
    return dict(id=fx.uid(310 + i), tenant_id=fx.T, leave_kind=kind, label=label, effective_from=day,
                yearly_basis="anniversary" if special else "calendar", balance_required=not special,
                carryover_hours=carry, approval_levels=levels, requires_document=special, is_active=not special)


class PolicyFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.policies = [
            version(1, "annual", "已生效週年規則", ACTIVE, 7.25, 3),
            version(2, "annual", "較早曆年規則", EARLIER, 2, 2, special=False),
            version(3, "annual", "遠期規則", LATER, 70, 1, special=False),
            version(4, "sick", "既有病假規則", EARLIER, 0, 2, special=False)
        ]
        self.simulated_saves, self.reads, self.pending = [], [], []
        self.hold_kind = None
        self.fail_kind = None

    def _route(self, route):
        url = urlparse(route.request.url)
        if url.hostname != "unapiwajmgqqtdkixaab.supabase.co":
            return super()._route(route)
        token = route.request.headers.get("authorization", "")
        if url.path == "/rest/v1/rpc/wm_save_leave_policy" and route.request.method == "POST":
            assert token in ("Bearer wm-fixture-owner", "Bearer wm-fixture-hr")
            body = json.loads(route.request.post_data)
            assert body["p_tenant"] == fx.T
            self.simulated_saves.append(body)
            return route.fulfill(headers=self.headers, body=json.dumps({"id": fx.uid(311)}))
        if url.path == "/rest/v1/wm_leave_policies" and route.request.method == "GET" and token.startswith("Bearer wm-fixture-"):
            q = parse_qs(url.query)
            assert token in ("Bearer wm-fixture-owner", "Bearer wm-fixture-hr")
            assert q.get("tenant_id") == ["eq." + fx.T]
            selected = sorted(self.policies, key=lambda x: x["effective_from"], reverse=True)
            if "leave_kind" in q:
                op, kind = q["leave_kind"][0].split(".", 1)
                bound, day = q["effective_from"][0].split(".", 1)
                assert op == "eq" and bound == "lte"
                assert q.get("limit") == ["1"] and q.get("order") == ["effective_from.desc"]
                self.reads.append((kind, day))
                selected = [x for x in selected if x["leave_kind"] == kind and x["effective_from"] <= day][:1]
                if self.hold_kind == kind:
                    self.pending.append((route, selected))
                    return
                if self.fail_kind == kind:
                    return route.fulfill(status=503, headers=self.headers, body='{"message":"temporary fixture failure"}')
            return self.reply(route, selected)
        return super()._route(route)

    def reply(self, route, rows):
        return route.fulfill(headers=self.headers, body=json.dumps(rows, ensure_ascii=False))


def enter(browser, role, width):
    f = PolicyFixture()
    c = browser.new_context(viewport={"width": width, "height": 900}, service_workers="block")
    c.route("**/*", f.route)
    p = c.new_page()
    p.on("pageerror", lambda err: f.errors.append(("pageerror", str(err))))
    p.goto(fx.ORIGIN + "/admin/")
    p.locator("#authBtn").click()
    p.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
    p.get_by_label("密碼", exact=True).fill("test-only-password")
    p.locator("#authSubmit").click()
    p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
    fx.go(p, "requests")
    p.locator('[data-extra="newLeavePolicy"]').click()
    return f, c, p, p.locator('#overlay form[data-form="leave_policy"]')


def choose_date(form, day):
    control = form.locator("#effective_from")
    control.fill(day)
    control.dispatch_event("change")


def wait_version(page, text):
    page.wait_for_function("label=>document.querySelector('#overlay #label')?.value===label", arg=text)


def check_existing(browser, role, width):
    f, c, p, form = enter(browser, role, width)
    try:
        choose_date(form, ACTIVE)
        # Submit a purely local intercepted edit; the expected payload may only change the label.
        if form.locator("#wfLeavePolicyStatus").count():
            wait_version(p, "已生效週年規則")
        form.locator("#label").fill("只修改假別顯示名稱")
        form.get_by_role("button", name="儲存規則版本").click()
        p.locator("#overlay").wait_for(state="hidden")
        assert f.simulated_saves == [dict(p_tenant=fx.T, p_kind="annual", p_label="只修改假別顯示名稱",
            p_effective=ACTIVE, p_basis="anniversary", p_needs_balance=False, p_carryover=7.25,
            p_levels=3, p_document=True, p_active=False)], f.simulated_saves
        assert ("annual", ACTIVE) in f.reads
        assert not f.writes and not f.errors, (f.writes, f.errors)
        print(f"PASS: {role} {width}px existing version preserves all untouched fields in intercepted save")
    finally:
        c.close()


def check_changes(browser):
    f, c, p, form = enter(browser, "hr", 390)
    try:
        wait_version(p, "已生效週年規則")
        choose_date(form, EARLIER)
        wait_version(p, "較早曆年規則")
        form.locator("#label").fill("未儲存的名稱草稿")
        f.hold_kind = "annual"
        choose_date(form, LATER)
        assert form.get_by_role("button", name="儲存規則版本").is_disabled()
        for _ in range(20):
            if f.pending:
                break
            p.wait_for_timeout(50)
        assert len(f.pending) == 1
        form.locator("#leave_kind").select_option("sick")
        wait_version(p, "既有病假規則")
        route, rows = f.pending.pop()
        f.reply(route, rows)
        p.wait_for_timeout(100)
        assert form.locator("#label").input_value() == "既有病假規則", "Old read replaced a different kind"
        f.hold_kind = None
        form.locator("#leave_kind").select_option("annual")
        wait_version(p, "遠期規則")
        # The chosen label draft survives a switch, but untouched values come from a fresh read.
        f.policies[1]["carryover_hours"] = 9.5
        choose_date(form, EARLIER)
        wait_version(p, "未儲存的名稱草稿")
        assert form.locator("#carryover_hours").input_value() == "9.5"
        form.locator("#leave_kind").select_option("personal")
        p.get_by_text("所選日期沒有先前版本，將建立新的假別規則。", exact=True).wait_for()
        assert form.locator("#label").input_value() == "事假"
        f.fail_kind = "sick"
        form.locator("#leave_kind").select_option("sick")
        p.get_by_text("無法確認此假別版本，未開放儲存。", exact=True).wait_for()
        assert form.get_by_role("button", name="儲存規則版本").is_disabled()
        f.fail_kind = None
        form.get_by_role("button", name="重試讀取規則").click()
        wait_version(p, "既有病假規則")
        form.get_by_role("button", name="取消").click()
        assert not f.writes and not f.simulated_saves and not f.errors, (f.writes, f.simulated_saves, f.errors)
        print("PASS: out-of-order version reads, draft by date, new-kind baseline, failed read and explicit retry")
    finally:
        c.close()


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check_existing(browser, "owner", 1366)
        check_existing(browser, "hr", 390)
        check_changes(browser)
        browser.close()
