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
# مكتبة الخريطة Leaflet: ننسخها داخل الموقع عشان ما تعتمد على CDN خارجي
mkdir -p _site/vendor/leaflet
if (cd /tmp && rm -rf package leaflet-*.tgz && npm pack leaflet@1.9.4 --silent >/dev/null 2>&1 && tar xzf leaflet-1.9.4.tgz); then
  cp -r /tmp/package/dist/. _site/vendor/leaflet/ && echo "leaflet vendored"
else
  echo "leaflet: npm غير متاح، الموقع بيستخدم الـ CDN الاحتياطي"
fi
# آخر إصدار للإضافة (الموقع يقارنه بالإضافة المركّبة ويطلع تنبيه التحديث)
python3 -c "import json;print(json.dumps({'version':json.load(open('extension/manifest.json'))['version']}))" > _site/ext-version.json
touch _site/.nojekyll
echo "built _site"
