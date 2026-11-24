# sst: ScreenshotSticky CLI for AI agents

`sst` gives coding agents (Claude Code, ChatGPT, Google Antigravity, Grok Bot, SuperGrok) scriptable
screen capture, screen recording, voice recording, narration and video assembly on macOS 14+, so an agent
can film a tutorial about the thing it just built, with no human touch.

```bash
swift build -c release            # .build/release/sst
sst doctor --json                 # permissions + displays + mics
sst daemon start                  # per-Mac capture broker (needed for concurrent agents)
SST_AGENT=claude-code sst capture --region 0,0,1280,800 -o shot.png --json
SST_AGENT=claude-code sst record start --mic -o demo.mp4 --json   # -> {"session": "..."}
SST_AGENT=claude-code sst record stop --session <id> --json
sst say "Here is what I built" -o n.m4a
sst title --text "My feature" --subtitle "built by an agent" -o t.mp4
sst stitch t.mp4 demo.mp4 --audio n.m4a -o final.mp4
sst tutorial examples/demo-tutorial.json -o tutorial.mp4 --json   # end-to-end, plus .srt captions + manifest
sst usage --json                  # per-agent ledger
```

Every command prints one JSON object (`--json` for a single line) and uses fixed exit codes:
0 ok, 1 failure, 2 usage, 3 TCC permission, 4 no device, 6 auth, 7 timeout.
Full design: ../docs/cli-design.md (also copied to cli/docs/ in the repo commit)
