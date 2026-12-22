---
status: complete
---
# Quick 261222-cmd: trim CLAUDE.md

- `CLAUDE.md` cut from 133 lines to the project summary, hard rules, and build/test commands.
- Removed the stack research block and the empty conventions, architecture, skills and profile stubs.
- Added the public-repo rule. Left out `ORCH_NO_SPARKLE`: c89e505 turned self-update off in code.
- Checked: unit tests print OK; Release build succeeded. Debug build and snapshots were not run.
- Done inline, without planner/executor agents.
