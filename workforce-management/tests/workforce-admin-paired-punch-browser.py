"""Use built enterprise report UI with a synthetic incomplete break and complete overnight."""
import csv
import importlib.util
import os
import zipfile
from pathlib import Path

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "admin", Path(__file__).with_name("workforce-admin-leave-browser.py")
)
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
FIRST, LAST = "2035-01-03", "2035-01-04"
EVENTS = [
    ("IN", "2035-01-03T09:00:00+08:00"),
    ("BREAK_START", "2035-01-03T11:00:00+08:00"),
    ("OUT", "2035-01-03T17:00:00+08:00"),
    ("IN", "2035-01-04T21:00:00+08:00"),
    ("BREAK_START", "2035-01-04T15:00:00Z"),
    ("BREAK_END", "2035-01-05T00:30:00+08:00"),
    ("OUT", "2035-01-04T18:00:00Z"),
]


class PunchFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.staff = fx.MEMBERS["employee"]["id"]
        self.punches = [dict(id=fx.uid(320+i), tenant_id=fx.T, branch_id=fx.B, member_id=self.staff,
                             punched_at=stamp, kind=kind, source="web")
                        for i, (kind, stamp) in enumerate(EVENTS)]


def check(browser, role, width):
    f = PunchFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, accept_downloads=True,
                             service_workers="block", timezone_id="America/Los_Angeles") as context:
        context.route("**/*", f.route)
        p = context.new_page()
        p.on("pageerror", lambda err: f.errors.append(("pageerror", str(err))))
        p.goto(fx.ORIGIN + "/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        p.get_by_label("密碼", exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(p, "reports")
        p.locator("#detailFrom").fill(FIRST)
        p.locator("#detailTo").fill(LAST)
        p.locator("#detailMember").select_option(f.staff)
        p.locator('[data-extra="runAttendanceDetail"]').click()
        report = p.locator("#detailResultRows tbody")
        first = report.get_by_role("row").filter(has=p.get_by_role("cell", name=FIRST, exact=True))
        last = report.get_by_role("row").filter(has=p.get_by_role("cell", name=LAST, exact=True))
        first.wait_for()
        assert first.get_by_role("cell").all_inner_texts()[-2:] == ["—", "未完成"], first.inner_text()
        assert last.get_by_role("cell").all_inner_texts()[-2:] == ["210", "已配對"], last.inner_text()
        for node, extension in (("exportAttendanceDetail", "csv"), ("exportAttendanceXlsx", "xlsx")):
            with p.expect_download() as waiting:
                p.locator(f'[data-extra="{node}"]').click()
            download = waiting.value
            assert download.suggested_filename == f"workforce-attendance-{FIRST}-{LAST}.{extension}"
            try:
                if extension == "csv":
                    with download.path().open(encoding="utf-8-sig", newline="") as file:
                        rows = list(csv.DictReader(file))
                    assert [(x["實際工作分鐘"], x["資料狀態"]) for x in rows] == [("", "未完成"), ("210", "已配對")], rows
                else:
                    with zipfile.ZipFile(download.path()) as z:
                        xml = z.read("xl/worksheets/sheet1.xml").decode()
                    assert '<c r="G2"/>' in xml and '<c r="G3" t="n"><v>210</v></c>' in xml
            finally:
                download.delete()
        if role == "owner" and os.getenv("WM_EVIDENCE_DIR"):
            p.locator("#detailResultRows").screenshot(path=str(Path(os.environ["WM_EVIDENCE_DIR"])/"admin-paired-punch-fixture.png"),
                              animations="disabled")
        if role == "owner":
            p.locator("#detailMode").select_option("events")
            p.locator('[data-extra="runAttendanceDetail"]').click()
            p.locator("#detailResultStatus").get_by_text("原始打卡 5 筆。", exact=False).wait_for()
            assert report.locator("tr").count() == 5
        assert not f.errors and not f.writes, (f.errors, f.writes)
        print(f"PASS: {role} {width}px admin; incomplete reason, Taiwan overnight, CSV/XLSX agreement")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check(browser, "owner", 1366)
        check(browser, "hr", 390)
        browser.close()
