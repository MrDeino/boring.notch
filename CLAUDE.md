# Clive (Boring Notch fork)

Personal fork of TheBoredTeam/boring.notch (Swift/SwiftUI macOS notch app, GPL-3.0). It adds an Orchestrator tab for reading, steering and answering the local Claude Code orchestrator from the notch. Fork code is in `boringNotch/Orchestrator/`; the app builds as `Clive.app`.

## Hard rules

- This repo is PUBLIC: never commit business data, customer data, store names beyond what's already public, tokens or internal URLs. This includes `.planning/`, test fixtures and screenshots.
- Never push; stay on the current branch, no GSD phase/milestone branches.
- Change files through a GSD command (`/gsd-quick`, `/gsd-debug`, `/gsd-execute-phase`) unless the user says to bypass it.
- Keep the diff to upstream small: new files where possible, minimal hooks into existing ones.
- Music: must not regress now-playing or music controls.
- No new third-party packages unless unavoidable.
- Sandbox: talk to the orchestrator only over its HTTP API; never spawn processes.
- Never launch the app or touch anything in `/Applications` unless the user asks.

## Build and test

Run from the repo root on macOS 26 (deployment target 14.0), after `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Builds are local and ad-hoc signed.

- Debug: `xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -derivedDataPath /tmp/notch-dd CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build`
- Release: `xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release -derivedDataPath ./build CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO build`
- Install copy: `mkdir -p build/notch-rel && ditto build/Build/Products/Release/Clive.app build/notch-rel/Clive.app` (the user installs it)
- Unit tests (prints `OK`): `mkdir -p build && xcrun swiftc -o build/orch-test boringNotch/Orchestrator/{OrchestratorModels,OrchestratorPure,OrchestratorTranscript,OrchestratorPromptParse,OrchestratorRunsPure,OrchestratorStream,OrchestratorComposerInput,OrchestratorAsk,OrchestratorKeyQueue,OrchestratorBackgroundModel}.swift boringNotch/Orchestrator/Tests/*.swift && ./build/orch-test | tail -1`
- Snapshots (after a Debug build): `boringNotch/Orchestrator/Snapshots/run.sh`; other modes are listed at the top of that script.
