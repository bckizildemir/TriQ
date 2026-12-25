#!/bin/bash
# Build a Hosting-only staging site locally.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
python3 -I - "$root" <<'PY'
import json
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1])
output = root / "build/staging-site"
public = output / "public"
site = "triq-staging-20261217"
production_host = b"triq.web.app"
production_app = b"A355549DDD.app.berke.can.kizildemir.ttb"
staging_app = production_app + b".staging"

if output.exists():
    shutil.rmtree(output)
shutil.copytree(root / "Website", public)

hosting = next(entry for entry in json.loads((root / "firebase.json").read_text())["hosting"]
               if entry["target"] == "main")
del hosting["target"]
hosting["site"] = site
hosting["public"] = "public"
# The ignore patterns are relative to the Firebase config, including the hidden AASA exception.
hosting["ignore"] = [pattern.replace("Website/", "public/") for pattern in hosting["ignore"]]
(output / "firebase.json").write_text(json.dumps({"hosting": hosting}, indent=2) + "\n")

association = public / ".well-known/apple-app-site-association"
association.write_bytes(association.read_bytes().replace(b'"' + production_app + b'"', b'"' + staging_app + b'"'))
app_association = json.loads(association.read_bytes())
app_ids = [app_id for detail in app_association["applinks"]["details"] for app_id in detail["appIDs"]]
if (app_ids != [staging_app.decode()] or app_association["applinks"]["apps"]
        or app_association["webcredentials"]["apps"] != [staging_app.decode()]):
    sys.exit("Staging association must name only the staging app ID")

for path in output.rglob("*"):
    if not path.is_file():
        continue
    data = path.read_bytes()
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        pass
    else:
        replaced = data.replace(production_host, (site + ".web.app").encode())
        if replaced != data:
            path.write_bytes(replaced)
            data = replaced
    # The staging app ID itself contains the production app ID as a prefix.
    if (production_host in data or b"ttbp-9d652" in data
            or production_app in data.replace(staging_app, b"")):
        sys.exit(f"Production reference in {path.relative_to(output)}")

print("Built build/staging-site")
PY
