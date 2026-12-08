"""Actual admin pages with fictional staffing, branches, and approved leave."""
import importlib.util
import os
from pathlib import Path
from playwright.sync_api import sync_playwright
spec = importlib.util.spec_from_file_location("admin", Path(__file__).with_name("workforce-admin-leave-browser.py"))
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
BRANCH_OTHER = fx.uid(4)
MONDAY = "2025-02-03"
TUESDAY = "2025-02-04"

class CoverageFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.coverage_reads = []
        self.shifts = [dict(id=fx.uid(100+i), tenant_id=fx.T, branch_id=branch, member_id=fx.MEMBERS[who]["id"],
                            status=status, starts_at=MONDAY+"T22:00:00+08:00", ends_at=TUESDAY+"T02:00:00+08:00")
                       for i,(branch,who,status) in enumerate([
                           (fx.B,"employee","published"), (fx.B,"peer","published"),
                           (fx.B,"manager","draft"), (BRANCH_OTHER,"hr","published")
                       ])]
        self.requests = [dict(id=fx.uid(120), tenant_id=fx.T, member_id=fx.MEMBERS["peer"]["id"], kind="leave",
                              status="approved",starts_at=TUESDAY+"T00:30:00+08:00",ends_at=TUESDAY+"T01:30:00+08:00")]

    def rows(self, endpoint, role):
        if endpoint == "wm_staffing_requirements":
            return [dict(id=fx.uid(99), tenant_id=fx.T, branch_id=fx.B, weekday=1,
                         starts_local="22:00:00", ends_local="02:00:00", needed=2)]
        rows = super().rows(endpoint, role)
        if endpoint == "wm_branches":
            return rows + [dict(id=BRANCH_OTHER,tenant_id=fx.T,name="虛構第二門市",gps_required=False,radius_m=100)]
        return rows

    def select(self, endpoint, role, q):
        selected = super().select(endpoint, role, q)
        if "branch_id" in q:
            target = q["branch_id"][0]
            assert q["tenant_id"] == ["eq." + fx.T]
            assert target in ["eq." + fx.B, "eq." + BRANCH_OTHER]
            self.coverage_reads.append((endpoint, target, q.get("status", []), q.get("ends_at", [])))
            selected = [x for x in selected if "eq." + x["branch_id"] == target]
        return selected


def check(browser, role, width):
    f = CoverageFixture()
    with browser.new_context(viewport={"width": width,"height": 900},service_workers="block") as c:
        c.route("**/*", f.route)
        p = c.new_page()
        p.on("pageerror", lambda err: f.errors.append(("pageerror", str(err))))
        p.goto(fx.ORIGIN + "/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        p.get_by_label("密碼", exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(p, "schedule")
        p.get_by_role("heading", name="門市最低人力需求", exact=True).wait_for()
        assert not f.coverage_reads and p.locator("#weekPicker").count() == 0
        head = p.get_by_role("heading", name="已發布班表人力覆蓋", exact=True)
        if role == "manager":
            assert head.count() == 0
        else:
            assert head.count() == 1, "Admin staffing requirements have no read-only coverage checker"
            panel = p.locator("#appContent .panel").filter(has=head)
            p.locator("#wfStaffingView").select_option("day")
            p.locator("#wfStaffingDate").fill(TUESDAY)
            button = panel.locator('[data-extra="staffingCoverage"]')
            button.click()
            panel.get_by_text("缺 1 人", exact=True).wait_for()
            rows = panel.locator("tbody tr")
            assert rows.count() == 3
            assert [rows.nth(i).get_by_role("cell").all_inner_texts()[-3:] for i in range(3)] == [
                ["2","2","達標"], ["2","1","缺 1 人"], ["2","2","達標"]]
            assert "2025/02/03 22:00:00" in rows.first.inner_text()
            assert "2025/02/04 00:30:00" in rows.nth(1).inner_text()
            assert any(table=="wm_shifts" and branch=="eq."+fx.B and status==["eq.published"]
                       for table,branch,status,_ in f.coverage_reads)
            reads = len(f.coverage_reads)
            toggle = panel.get_by_role("checkbox", name="只看人力缺口")
            toggle.check()
            assert panel.locator("tbody tr:visible").count() == 1
            assert panel.get_by_role("status").inner_text() == "顯示 1 個有缺口的時段。"
            toggle.uncheck()
            assert panel.locator("tbody tr:visible").count() == 3
            assert panel.get_by_role("status").inner_text() == "共 3 個時段，1 個有缺口。"
            assert len(f.coverage_reads) == reads
            p.locator("#wfStaffingBranch").select_option(BRANCH_OTHER)
            assert panel.get_by_text("缺 1 人", exact=True).count() == 0
            assert toggle.count() == 0
            button.click()
            panel.get_by_text("此分店於所選期間沒有已設定的最低人力班段。", exact=True).wait_for()
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print(f"PASS: {role} {width}px; branch, Taiwan overnight staffing and leave; read-only")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None,args=["--no-sandbox"])
        for role,width in (("owner",1366),("hr",390),("manager",1366)):
            check(browser, role, width)
        browser.close()
