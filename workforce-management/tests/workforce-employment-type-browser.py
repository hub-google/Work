"""Built /admin/ with synthetic roster. Owner CSV import is intercepted, never sent."""
import importlib.util
import json
import os
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

spec = importlib.util.spec_from_file_location(
    "admin", Path(__file__).with_name("workforce-admin-leave-browser.py")
)
admin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(admin)
fx = admin.fixture
CODE = "QA-HOURLY-BROWSER"


class EmploymentFixture(admin.AdminLeaveFixture):
    def __init__(self):
        super().__init__()
        self.created = []
        self.staff_rows = [
            self.staff(1, "QA-HOURLY", "hourly"),
            self.staff(2, "QA-PART", "part_time"),
            self.staff(3, "QA-FULL", "full_time"),
            self.staff(4, "QA-UNKNOWN", None),
        ]

    @staticmethod
    def staff(i, code, category, name=None):
        return dict(id=fx.uid(310 + i), tenant_id=fx.T, branch_id=fx.B, user_id=None, role="employee",
                    status="active", display_name=name or "隔離測試人員" + str(i),
                    employee_code=code, employment_type=category)

    def rows(self, endpoint, role):
        result = super().rows(endpoint, role)
        return result + self.staff_rows if endpoint == "wm_members" and role in ("owner", "hr") else result

    def _route(self, route):
        url = urlparse(route.request.url)
        if (url.hostname == "unapiwajmgqqtdkixaab.supabase.co"
                and url.path == "/rest/v1/rpc/wm_import_employees" and route.request.method == "POST"):
            assert route.request.headers.get("authorization") == "Bearer wm-fixture-owner"
            body = json.loads(route.request.post_data)
            assert body["p_tenant"] == fx.T and len(body["p_rows"]) == 1
            item = body["p_rows"][0]
            assert item["branch_id"] == fx.B and item["code"] == CODE and item["employment_type"] == "hourly"
            self.created.append(item)
            self.staff_rows.append(self.staff(5, CODE, item["employment_type"], item["name"]))
            return route.fulfill(headers=self.headers, body=json.dumps({"created": 1, "skipped_existing": 0}))
        return super()._route(route)


def check(browser, role, width):
    f = EmploymentFixture()
    with browser.new_context(viewport={"width": width, "height": 900}, service_workers="block") as context:
        context.route("**/*", f.route)
        p = context.new_page()
        p.on("pageerror", lambda e: f.errors.append(("pageerror", str(e))))
        p.goto(fx.ORIGIN + "/admin/")
        p.locator("#authBtn").click()
        p.get_by_label("電子郵件", exact=True).fill(role + "@fixture.invalid")
        p.get_by_label("密碼", exact=True).fill("test-only-password")
        p.locator("#authSubmit").click()
        p.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
        fx.go(p, "employees")
        heading = p.get_by_role("heading", name="企業員工", exact=False)
        roster = p.locator("#appContent .panel").filter(has=heading).first

        def category(code):
            row = roster.locator("tbody tr").filter(has=p.get_by_role("cell", name=code, exact=True))
            return row.locator("td").nth(4).inner_text()

        assert category("QA-HOURLY") == "計時", category("QA-HOURLY")
        assert category("QA-PART") == "兼職"
        assert category("QA-FULL") == "正職"
        assert category("QA-UNKNOWN") == "聘僱型態不明"
        if role == "owner":
            p.on("dialog", lambda d: d.accept())
            p.locator('[data-extra="importCsv"]').click()
            csv = ("員工編號,姓名,分店,角色,聘僱類型\n"
                   f"{CODE},隔離計時匯入測試,測試中山門市,員工,計時")
            p.locator("#csvFile").set_input_files({"name": "qa-hourly.csv", "mimeType": "text/csv",
                                                  "buffer": csv.encode()})
            p.locator('[data-extra="previewImport"]').click()
            p.locator("#wfCsvPreviewResult").get_by_text("員工／計時", exact=True).wait_for()
            p.locator("#wfCsvConfirm").click()
            p.locator("#overlay").wait_for(state="hidden")
            assert category(CODE) == "計時"
            assert len(f.created) == 1
        else:
            assert not f.created
        assert not f.writes and not f.errors, (f.writes, f.errors)
        print(f"PASS: {role} {width}px roster and {'intercepted hourly CSV import' if role == 'owner' else 'read-only view'}")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None, args=["--no-sandbox"])
        check(browser, "owner", 1366)
        check(browser, "hr", 390)
        browser.close()
