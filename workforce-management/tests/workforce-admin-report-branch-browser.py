"""Built /admin/: duplicate department names in different synthetic branches."""
import csv
import importlib.util
import os
from pathlib import Path
from playwright.sync_api import sync_playwright

spec=importlib.util.spec_from_file_location("admin",Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin=importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx=admin.fixture
OTHER=fx.uid(104)
DEPT_B,DEPT_A=fx.uid(110),fx.uid(111)
NAME="虛構客服中心"
DATE="2027-03-15"

class Fixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.selected=[]
        self.punches=[dict(id=fx.uid(121+i),tenant_id=fx.T,branch_id=branch,member_id=fx.MEMBERS[role]["id"],
                           kind=kind,punched_at=DATE+"T"+hour+":00:00+08:00",source="web")
                      for i,(role,branch,kind,hour) in enumerate([
                       ("employee",fx.B,"IN","09"),("employee",fx.B,"OUT","12"),
                       ("peer",OTHER,"IN","14"),("peer",OTHER,"OUT","16")])]

    def rows(self, endpoint, role):
        base=super().rows(endpoint,role)
        if endpoint=="wm_branches":
            return base+[dict(id=OTHER,tenant_id=fx.T,name="虛構支援門市",gps_required=False,radius_m=100)]
        if endpoint=="wm_departments":
            return [dict(id=DEPT_B,tenant_id=fx.T,branch_id=OTHER,name=NAME),
                    dict(id=DEPT_A,tenant_id=fx.T,branch_id=fx.B,name=NAME)]
        if endpoint=="wm_members":
            return [{**m,"branch_id":OTHER,"department_id":DEPT_B} if m["id"]==fx.MEMBERS["peer"]["id"] else
                    {**m,"department_id":DEPT_A} if m["id"]==fx.MEMBERS["employee"]["id"] else m for m in base]
        return base

    def select(self, endpoint, role, q):
        rows=super().select(endpoint,role,q)
        if endpoint=="wm_members" and "offset" in q:
            assert q.get("tenant_id")==["eq."+fx.T]
            self.selected.append((q.get("branch_id"),q.get("department_id")))
            for field in ("branch_id","department_id"):
                if field in q:
                    rows=[r for r in rows if "eq."+str(r.get(field))==q[field][0]]
        return rows


def check(browser,role,width):
    f=Fixture()
    with browser.new_context(viewport={"width":width,"height":900},service_workers="block",accept_downloads=True) as c:
        c.route("**/*",f.route)
        p=c.new_page();p.on("pageerror",lambda e:f.errors.append(("pageerror",str(e))))
        p.goto(fx.ORIGIN+"/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件",exact=True).fill(role+"@fixture.invalid")
        p.get_by_label("密碼",exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(p,"reports")
        branch,dept=p.locator("#detailBranch"),p.locator("#detailDepartment")
        run=p.locator('[data-extra="runAttendanceDetail"]')
        export=p.locator('[data-extra="exportAttendanceDetail"]')
        def query():
            run.click()
            p.wait_for_function("document.querySelector('[data-extra=exportAttendanceDetail]')?.disabled===false")
        p.locator("#detailFrom").fill(DATE)
        p.locator("#detailTo").fill(DATE)
        branch.select_option(fx.B)
        dept.select_option(label=NAME)
        query()
        assert f.selected[-1]==(["eq."+fx.B],["eq."+DEPT_A]),f.selected
        result=p.locator("#detailResultRows")
        result.get_by_text("180",exact=True).wait_for()
        assert result.get_by_text("120",exact=True).count()==0
        with p.expect_download() as waited:
            export.click()
        file=waited.value
        try:
            with file.path().open(encoding="utf-8-sig",newline="") as data:
                rows=list(csv.DictReader(data))
            assert [(r["員工編號"],r["實際工作分鐘"]) for r in rows]==[("QA-04","180")]
        finally:
            file.delete()
        branch.select_option(OTHER)
        assert dept.input_value()==DEPT_A and dept.locator("option:checked").is_disabled() and export.is_disabled()
        n=len(f.selected);run.click()
        p.get_by_text("原篩選條件已不可用，請重新選擇",exact=True).last.wait_for()
        assert len(f.selected)==n and export.is_disabled()
        dept.select_option(label=NAME)
        query()
        result.get_by_text("120",exact=True).wait_for()
        assert f.selected[-1]==(["eq."+OTHER],["eq."+DEPT_B])
        branch.select_option("")
        assert dept.input_value()==DEPT_B and export.is_disabled()
        labels=dept.locator("option").all_text_contents()
        assert NAME+" · 測試中山門市" in labels and NAME+" · 虛構支援門市" in labels,labels
        assert not f.writes and not f.errors,(f.writes,f.errors)
        print(f"PASS: {role} {width}px; exact branch + department + CSV and no widened query")

if __name__=="__main__":
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None,args=["--no-sandbox"])
        check(browser,"owner",1366)
        check(browser,"hr",390)
        browser.close()
