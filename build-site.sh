#!/usr/bin/env bash
# يجمّع موقع بِنقة في _site (يستخدمه Cloudflare Pages و GitHub Pages)
set -euo pipefail
rm -rf _site && mkdir -p _site
cp -r web/. _site/
cp docs/privacy.html docs/support.html _site/ 2>/dev/null || true
python3 - <<'PY'
import os, zipfile
with zipfile.ZipFile('_site/pingah-extension.zip', 'w', zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk('extension'):
        for f in files:
            p = os.path.join(root, f)
            z.write(p, os.path.relpath(p, 'extension'))
PY
touch _site/.nojekyll
echo "built _site"
