"""Built /admin/ department controls with synthetic home and support branches; never save."""
import importlib.util
import os
from pathlib import Path
from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location("admin", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
OTHER = fx.uid(100)
DEPT, DEPT_ALT, DEPT_OTHER = fx.uid(101), fx.uid(102), fx.uid(103)

class DepartmentFixture(admin.AdminLeaveFixture):
    def rows(self, endpoint, role):
        rows = super().rows(endpoint, role)
        if endpoint == "wm_branches":
            return rows + [dict(id=OTHER,tenant_id=fx.T,name="虛構支援門市",gps_required=False,radius_m=100)]
        if endpoint == "wm_departments":
            return [dict(id=identifier,tenant_id=fx.T,branch_id=branch,name=name) for identifier,branch,name in [
                (DEPT,fx.B,"虛構總店理貨"), (DEPT_ALT,fx.B,"虛構總店客服"), (DEPT_OTHER,OTHER,"虛構支援店櫃檯")
            ]]
        if endpoint == "wm_members":
            return [{**r,"department_id":DEPT if r["id"]==fx.MEMBERS["employee"]["id"] else
                     DEPT_OTHER if r["id"]==fx.MEMBERS["peer"]["id"] else None} for r in rows]
        return rows

def check(browser, role, width):
    f = DepartmentFixture()
    with browser.new_context(viewport={"width": width,"height":900},service_workers="block") as c:
        c.route("**/*", f.route)
        p = c.new_page()
        p.on("pageerror", lambda e: f.errors.append(("pageerror", str(e))))
        p.goto(fx.ORIGIN + "/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        p.get_by_label("密碼", exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        for tab,action,sel in (("org",'[data-org="edit"]',"#p_department"),
                                ("employees",'[data-action="employeeEdit"]',"#department_id")):
            fx.go(p, tab)
            for person in ("employee","peer"):
                uid = fx.MEMBERS[person]["id"]
                p.locator(f'{action}[data-id="{uid}"]').first.click()
                form = p.locator("#overlay form")
                opts = form.locator(sel)
                opts.wait_for()
                assert opts.locator(f'option[value="{DEPT_OTHER}"]').count() == 0, opts.locator("option").all_text_contents()
                assert opts.locator(f'option[value="{DEPT}"]').count() == 1
                assert opts.locator(f'option[value="{DEPT_ALT}"]').count() == 1
                save = form.locator('[type="submit"]')
                if person == "employee":
                    assert opts.input_value() == DEPT and save.is_enabled()
                    opts.select_option(DEPT_ALT)
                    assert save.is_enabled()
                else:
                    assert opts.locator("option:checked").is_disabled() and save.is_disabled()
                    assert opts.locator("option:checked").inner_text() == "原部門不屬於此門市或已不可用，請重新選擇"
                    opts.select_option("")
                    assert save.is_enabled()
                form.get_by_role("button",name="取消").click()
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print(f"PASS: {role} {width}px; both editors use home-branch departments and preserve unresolved values")

if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None,args=["--no-sandbox"])
        check(browser, "owner", 1366)
        check(browser, "hr", 390)
        browser.close()
