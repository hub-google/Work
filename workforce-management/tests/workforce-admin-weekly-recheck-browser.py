"""Built /admin/; a fictional membership is changed between querying and exporting."""
import csv
import importlib.util
import json
import os
from pathlib import Path
from urllib.parse import parse_qs,urlparse
from playwright.sync_api import sync_playwright

spec=importlib.util.spec_from_file_location("admin",Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin=importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx=admin.fixture
DAY="2035-06-01"
DENIED="無法再次確認週報查閱權限，未下載。請重新查詢。"

class WeeklyFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.revoked=False
        self.verifications=0
        self.held=None
        self.hold=False
        self.punches=[dict(id=fx.uid(121+i),tenant_id=fx.T,branch_id=fx.B,member_id=fx.MEMBERS["peer"]["id"],
                           kind=kind,punched_at=DAY+"T"+hour+":00:00+08:00",source="web")
                      for i,(kind,hour) in enumerate([("IN","09"),("OUT","12")])]

    def _route(self, route):
        u=urlparse(route.request.url);q=parse_qs(u.query)
        if u.hostname=="unapiwajmgqqtdkixaab.supabase.co" and u.path=="/rest/v1/wm_members" and (
            route.request.method=="GET" and q.get("limit")==["2"] and "user_id" in q):
            role=route.request.headers.get("authorization","").removeprefix("Bearer wm-fixture-")
            assert role in ("owner","hr") and q.get("tenant_id")==["eq."+fx.T]
            assert q.get("user_id")==["eq."+fx.MEMBERS[role]["user_id"]]
            self.verifications+=1
            if self.revoked:
                return route.fulfill(headers=self.headers,body=json.dumps([{**fx.MEMBERS[role],"role":"manager"}]))
            if self.hold:
                self.held=(route,role)
                return
        return super()._route(route)


def check(browser,role,width):
    f=WeeklyFixture()
    with browser.new_context(viewport={"width":width,"height":900},service_workers="block",accept_downloads=True) as c:
        c.route("**/*",f.route)
        p=c.new_page();p.on("pageerror",lambda err:f.errors.append(("pageerror",str(err))))
        p.goto(fx.ORIGIN+"/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件",exact=True).fill(role+"@fixture.invalid")
        p.get_by_label("密碼",exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(p,"reports")
        p.locator("#reportDate").fill(DAY)
        p.locator('[data-action="refreshReport"]').click()
        export=p.locator('[data-action="exportCsv"]')
        with p.expect_download() as waiting:
            export.click()
        allowed=waiting.value
        try:
            with allowed.path().open(encoding="utf-8-sig",newline="") as csvfile:
                rows=list(csv.DictReader(csvfile))
            assert any(row["員工編號"]=="QA-05" and row["配對工時(小時)"]=="3.00" for row in rows),rows
        finally:
            allowed.delete()
        denied_downloads=[]
        p.on("download",lambda download:denied_downloads.append(download))
        f.revoked=True
        checked=f.verifications
        export.click()
        # Either the fixed app reports revocation or the unchanged app wrongly downloads.
        for _ in range(40):
            if denied_downloads or p.get_by_text(DENIED,exact=True).count():
                break
            p.wait_for_timeout(75)
        assert not denied_downloads,"Formerly authorized enterprise CSV downloaded after the server role changed"
        p.get_by_text(DENIED,exact=True).wait_for()
        assert f.verifications==checked+1 and export.is_disabled()
        assert p.get_by_text("不在主管範圍的同事",exact=True).locator("xpath=ancestor::td").count()==0
        if role=="owner":
            f.revoked=False
            p.locator('[data-action="refreshReport"]').click()
            p.wait_for_function("!document.querySelector('[data-action=exportCsv]')?.disabled")
            f.hold=True
            export.click()
            for _ in range(20):
                if f.held:
                    break
                p.wait_for_timeout(50)
            assert f.held and export.is_disabled()
            p.locator("#reportDate").fill("2035-06-02")
            route,held_role=f.held
            route.fulfill(headers=f.headers,body=json.dumps([fx.MEMBERS[held_role]]))
            p.wait_for_timeout(150)
            assert not denied_downloads and export.is_disabled()
        assert not f.errors and not f.writes,(f.errors,f.writes)
        print(f"PASS: {role} {width}px only current membership can export; prior rows removed, no data writes")

if __name__=="__main__":
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None,args=["--no-sandbox"])
        check(browser,"owner",1366)
        check(browser,"hr",390)
        browser.close()
