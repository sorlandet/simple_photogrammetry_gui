# 03: Version check leaves OpenMVS logs in the current folder

**What to build:** Reading the tool versions for the About window no longer leaves files behind. OpenMVS writes a `<Program>-<timestamp>.log` into its working directory on every start, including `--help`, so each version check adds an `InterfaceCOLMAP-*.log` to the app's current folder (the repository root under `flutter run`). Run the version probes in a temporary or cache folder.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Opening About repeatedly creates no files in the app's current folder
- [x] The OpenMVS version is still shown
- [x] The pipeline's own OpenMVS runs keep writing their logs into the job's `temp` folder, as now

**Source:** found during the fork survey: `InterfaceCOLMAP-*.log` files from 14:43 and 14:55 in the repository root, each with `Command line: InterfaceCOLMAP --help`.

**Size:** under an hour.

## Comments

**2026-12-02, done.** The version probes run in a temporary folder that is deleted afterwards. The new test, whose fake programs write a log the way OpenMVS does, fails on the old code: that run left a `probe-*.log` in the repository root. The pipeline's own OpenMVS logs still go to the job's `temp` folder (checked on a real Sceaux Castle job).
