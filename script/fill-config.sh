#!/usr/bin/env bash
# Fill docs/config.js + README placeholders from deploy outputs.
# Usage: REGISTRY=0x.. BOOK=0x.. VAULT=0x.. AGENT=0x.. DEPLOY_BLOCK=123 DEMO_URL=https://.. COMMIT=abc1234 bash script/fill-config.sh
set -eu
cd "$(dirname "$0")/.."
python3 - <<'PY'
import os
reg = os.environ["REGISTRY"]; book = os.environ["BOOK"]; vault = os.environ["VAULT"]
agent = os.environ["AGENT"]; block = os.environ["DEPLOY_BLOCK"]
demo = os.environ.get("DEMO_URL", ""); commit = os.environ.get("COMMIT", "")

cfg = open("docs/config.js").read()
cfg = cfg.replace('vault: "0x0000000000000000000000000000000000000000"', f'vault: "{vault}"')
cfg = cfg.replace('registry: "0x0000000000000000000000000000000000000000"', f'registry: "{reg}"')
cfg = cfg.replace('book: "0x0000000000000000000000000000000000000000"', f'book: "{book}"')
cfg = cfg.replace('agent: "0x0000000000000000000000000000000000000000"', f'agent: "{agent}"')
cfg = cfg.replace("deployBlock: 0", f"deployBlock: {block}")
open("docs/config.js", "w").write(cfg)

rd = open("README.md").read()
rd = rd.replace("REGISTRY_PLACEHOLDER", f"`{reg}`")
rd = rd.replace("BOOK_PLACEHOLDER", f"`{book}`")
rd = rd.replace("VAULT_PLACEHOLDER", f"`{vault}`")
if demo: rd = rd.replace("DEMO_URL_PLACEHOLDER", demo)
if commit: rd = rd.replace("COMMIT_PLACEHOLDER", commit)
open("README.md", "w").write(rd)
print("filled")
PY
