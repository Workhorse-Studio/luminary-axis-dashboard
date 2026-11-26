#!/usr/bin/env python3
"""Read-only production check behind the sign-in.

Run it only through the verifier session, which supplies the credentials:

  node scripts/e2e/prod_verifier.cjs run -- python3 scripts/e2e/prod_smoke.py OUT_DIR

It signs in, opens each admin page, waits for it to render, and records
console errors, failed requests and a screenshot per page. It clicks nothing
but the sign-in button: no Refresh, Send, Edit or Save.
Needs Playwright (pip install playwright) and Chromium (CHROME_EXECUTABLE).
"""
import json
import os
import sys

from playwright.sync_api import sync_playwright

SITE = os.environ.get('SITE_URL', 'https://dashboard.axiseducation.org')
PAGES = {
    'dashboard': ['Dashboard'],
    'invoicing': ['Refresh Invoices'],
    'termDetails': [],
    'teachers': [],
    'syllabus': [],
    'onboarding': [],
    'metrics': [],
}
# Firestore aborts its listen channel whenever the page changes; harmless.
IGNORED = ('GPU stall', 'GL Driver Message', 'Zone mismatch', 'Firestore/Listen/channel')


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    email = os.environ['VERIFIER_EMAIL']
    password = os.environ['VERIFIER_PASSWORD']
    report = {'site': SITE, 'pages': {}}
    with sync_playwright() as pw:
        browser = pw.chromium.launch(
            executable_path=os.environ.get('CHROME_EXECUTABLE', '/usr/bin/chromium'),
            args=['--no-sandbox', '--enable-unsafe-swiftshader'],
        )
        page = browser.new_page(viewport={'width': 1600, 'height': 1000})
        log = []
        page.on('console', lambda m: m.type == 'error' and log.append(m.text[:300]))
        page.on('pageerror', lambda e: log.append('pageerror: ' + str(e)[:300]))
        page.on('requestfailed', lambda r: log.append(f'request failed: {r.url[:150]} {r.failure}'))

        page.goto(f'{SITE}/#/login', wait_until='load', timeout=90000)
        page.wait_for_timeout(12000)
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        page.wait_for_timeout(1500)
        # Flutter reuses one hidden <input>, so focus each field and type.
        for label, value in (('Email', email), ('Password', password)):
            page.get_by_role('textbox', name=label).click()
            page.wait_for_timeout(500)
            page.keyboard.type(value, delay=10)
            page.wait_for_timeout(300)
        page.get_by_role('button', name='Sign in').last.click()
        page.wait_for_timeout(10000)
        report['signedIn'] = '/login' not in page.url
        report['loginErrors'] = list(log)
        page.screenshot(path=os.path.join(out_dir, 'after_login.png'))

        for route, expected in PAGES.items():
            log.clear()
            page.goto(f'{SITE}/#/{route}', wait_until='load', timeout=90000)
            page.wait_for_timeout(15000)
            page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
            page.wait_for_timeout(1500)
            text = page.evaluate("document.querySelector('flt-semantics-host')?.innerText || ''")
            page.screenshot(path=os.path.join(out_dir, f'{route}.png'))
            report['pages'][route] = {
                'url': page.url,
                'expectedTextFound': {t: t in text for t in expected},
                'semanticTextChars': len(text),
                'errors': [e for e in log if not any(i in e for i in IGNORED)],
            }
        browser.close()
    json.dump(report, open(os.path.join(out_dir, 'report.json'), 'w'), indent=2)
    print(json.dumps(report, indent=2))
    bad = not report['signedIn'] or any(
        p['errors'] or not all(p['expectedTextFound'].values())
        for p in report['pages'].values()
    )
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'prod_smoke_out'))
