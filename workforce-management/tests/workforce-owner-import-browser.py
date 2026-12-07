"""Owner CSV round trip against the real standalone UI and a local fixture."""
import csv
import importlib.util
import io
import os
import re
from pathlib import Path
from playwright.sync_api import sync_playwright

spec=importlib.util.spec_from_file_location("workforce_isolated", Path(__file__).with_name("workforce-isolated-browser.py"))
fixture=importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)

class OwnerImportFixture(fixture.Fixture):
    def __init__(self):
        super().__init__()
        self.fixture_branches=list(super().rows("wm_branches","owner"))

    def rows(self, endpoint, role):
        return self.fixture_branches if endpoint=="wm_branches" else super().rows(endpoint,role)

B,T,uid=fixture.B,fixture.T,fixture.uid
go,sign_in,download=fixture.go,fixture.sign_in,fixture.download

def check_employee_import_template(browser,width):
    f=OwnerImportFixture()
    f.fixture_branches[0]["name"]="+中山分店"
    context,page=sign_in(browser,f,"owner",width)
    go(page,"employees")
    data=download(page,'[data-extra="sampleCsv"]')
    sample=list(csv.reader(io.StringIO(data.decode("utf-8-sig"))))
    assert len(sample)==3 and all(row[2]=="'+中山分店" for row in sample[1:])
    def inspect_sample():
        page.locator('[data-extra="importCsv"]').click()
        page.locator("#csvFile").set_input_files({"name":"sample.csv","mimeType":"text/csv","buffer":data})
        page.locator('[data-extra="previewImport"]').click()
        out=page.locator("#wfCsvPreviewResult")
        out.get_by_text(re.compile("共 2 筆")).first.wait_for()
        return out
    out=inspect_sample()
    assert page.locator("#wfCsvConfirm").is_enabled(), "A downloaded template must preview for a unique formula-like branch name"
    assert out.get_by_text("+中山分店",exact=False).count()>=1
    page.locator('#overlay [data-action="closeModal"]').first.click()
    f.fixture_branches.append(dict(id=uid(89),tenant_id=T,name="'+中山分店",gps_required=False,radius_m=100))
    page.reload()
    page.wait_for_function("document.querySelector('#connectionLabel')?.textContent.includes('資料已同步')")
    go(page,"employees")
    out=inspect_sample()
    assert page.locator("#wfCsvConfirm").is_disabled()
    assert out.get_by_text(re.compile("分店名稱相近，無法判斷應使用哪一家")).count()>=1
    assert not f.writes and not f.errors,(f.writes,f.errors)
    context.close()
    print("PASS: Owner employee template",width,"px; spreadsheet-safe branch label round trips, ambiguity blocked, no staff writes")

if __name__=="__main__":
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=os.getenv("WM_CHROME") or None,args=["--no-sandbox"])
        for width in (1366,390):
            check_employee_import_template(browser,width)
        browser.close()
