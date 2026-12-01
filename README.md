# easyprax-releases

Release files for the easyPrax desktop app (signed installers and latest.json for the built-in updater). No source code.

Tests: `.github/workflows/test-installers.yml` checks a release's installers (signatures, latest.json, imports/GLIBC, silent install, launch, a UI walk with made-up data via tauri-driver) on Windows and Ubuntu 22.04/24.04; run it with `gh workflow run test-installers.yml -f tag=vX.Y.Z`.
