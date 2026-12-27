#!/bin/zsh
# Runs the built app's self-test in safe mode: nothing is captured from the
# screen and no clicks or keys are sent. Parts that do not depend on each other
# run side by side. The "panel", "voice", "listening", "wake", "chat", "attachments", "chatfixes", "memory",
# "history", "requests", "voicefix", "models", "talk", "instant", "quickend", "closest", "seams", "together14", "helper-looks", "helpers" and "teach" groups take the keyboard or show the chat, so they go one after the other, in one part.
#
#   ./Scripts/selftest.sh                    every group
#   ./Scripts/selftest.sh flows voice,menus  only these, as two parts
#   EXTRA=--real-cli ./Scripts/selftest.sh real-cli whole   with the Claude Code on this Mac
#   EXTRA=--real-claude ./Scripts/selftest.sh real-claude   asks Claude itself, on a made-up Mac: see SelfTestRealClaude.swift
set -uo pipefail
cd "$(dirname "$0")/.."

binary="$PWD/build/Wingsuit.app/Contents/MacOS/Wingsuit"
results="$(mktemp -d)"
parts=("$@")
if [[ ${#parts} -eq 0 ]]; then
  parts=("basics,keyboard,input,bridge" "panel,voice,listening,wake,chat,attachments,chatfixes,memory,history,requests,voicefix,models,talk,instant,quickend,closest,seams,together14,helper-looks,helpers,teach" "circles,steps,presence" "flows" "failures" "account,menus,settings,tabs,ux,quitting,updates" "endurance" "rehearsal" "clicks,acting,lookup" "cursor,page" "fullscreen" "background" "helper-router" "folders" "claude" "together" "usage" "waiting")
fi
for part in "${parts[@]}"; do
  "$binary" --self-test "$results/$part.json" --only "$part" ${=EXTRA:-} >"$results/$part.log" 2>&1 &
done
wait

/usr/bin/python3 - "$results" "${parts[@]}" <<'PYTHON'
import json, os, sys
folder, parts = sys.argv[1], sys.argv[2:]
passed = failed = skipped = 0
for part in parts:
    try:
        with open(os.path.join(folder, part + ".json")) as source:
            report = json.load(source)
    except (OSError, ValueError):
        failed += 1
        print("FAIL %s did not finish:" % part)
        with open(os.path.join(folder, part + ".log"), errors="replace") as log:
            print("".join(log.readlines()[-15:]))
        continue
    passed, failed, skipped = passed + report["passed"], failed + report["failed"], skipped + report["skipped"]
    print("%-24s %3d passed, %d failed, %d skipped, %.0f s" % (part, report["passed"], report["failed"], report["skipped"], report["seconds"]))
    for check in report["checks"]:
        if check["status"] in ("fail", "skip"):
            print("  %s [%s] %s: %s" % (check["status"].upper(), check["group"], check["name"], check["detail"][:900]))
print("%d passed, %d failed, %d skipped. Details: %s" % (passed, failed, skipped, folder))
sys.exit(1 if failed else 0)
PYTHON
