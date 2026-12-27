# Nora Desktop releases

Follow the Nora project instructions in `../AGENTS.md`.

After each completed change to Nora Desktop, run the relevant checks and release the next patch version unless the user requests a different version or asks to hold the release. Write release notes in `Nora(v <version>).md`, then run `./release.sh <version>` from this directory.

The release script builds a universal DMG, saves a source backup, and publishes the signed update through the existing iCloud Drive feed. Verify the DMG, the published version in `latest.json`, and the file that the manifest points to. Report local packaging and publication separately if publication fails.
