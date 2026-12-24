#!/bin/bash
set -euo pipefail
ditto -x -k "PulseDeck-$VERSION.zip" .
codesign --verify --deep --strict --verbose=2 PulseDeck.app
test "$(plutil -extract CFBundleShortVersionString raw -o - PulseDeck.app/Contents/Info.plist)" = "$VERSION"
# The preceding step has verified the release signature and archive digest.
# Validate the isolated helper without requesting access or sending key events.
if [[ -f PulseDeck.app/Contents/Resources/keys-v1.zip ]]; then
  app="$(cd PulseDeck.app && pwd -P)"
  "$app/Contents/Helpers/node" "$app/Contents/Resources/server.mjs" --keys-check
fi
if [[ -x PulseDeck.app/Contents/Helpers/PulseDeckPrizeKey ]]; then
  # Exercise the signed client with an ephemeral test entry only.
  "$app/Contents/Helpers/node" --input-type=module <<'JS'
import {identity,vault} from './PulseDeck.app/Contents/Resources/prize-sync.mjs'
import assert from 'node:assert/strict'
const client=identity()
await vault('add',client.id,client.privateKey)
try {
 const recovered=identity(await vault('read',client.id))
 assert.equal(recovered.id,client.id)
 assert.equal(recovered.token,client.token)
 assert.equal(recovered.publicKey,client.publicKey)
} finally {await vault('delete',client.id)}
console.log('PulseDeck Prize: signed Node, client identity and Keychain restoration OK')
JS
fi
python -m pip install --only-binary=:all: --require-hashes -r tools/.github/dmg/requirements.txt
image="PulseDeck-$VERSION.dmg"
dmgbuild -s tools/.github/dmg/settings.py PulseDeck "$image"
hdiutil verify "$image"
mount=$(mktemp -d "$RUNNER_TEMP/mounted.XXXXXX")
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image"
trap 'hdiutil detach "$mount"' EXIT
test -f "$mount/.DS_Store"
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --deep --strict --verbose=2 "$mount/PulseDeck.app"
python - "$mount" <<'PY'
import sys
from ds_store import DSStore
with DSStore.open(sys.argv[1]+'/.DS_Store','r') as db:
    for name,x in [('PulseDeck.app',166),('Applications',494)]:
        assert db[name]['Iloc'] == (x,210), db[name]['Iloc']
PY
# Guard both the mounted payload and the image's visible supporting files.
python - "$mount" <<'PY'
from pathlib import Path
import re,sys
pattern=re.compile(rb'https://[a-z0-9.-]+\.chatgpt\.site|-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----|gh[pousr]_[a-zA-Z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,}',re.I)
hits=0
for p in Path(sys.argv[1]).rglob('*'):
    if p.is_symlink() or not p.is_file(): continue
    if p.name in {'devices.json','layout.json','prize-watch.json','signing.pem'} or pattern.search(p.read_bytes()): hits+=1
print('secret_hits ==',hits)
if hits: raise SystemExit(1)
PY
