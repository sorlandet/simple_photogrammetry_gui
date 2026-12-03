# 22: Project settings tab

**What to build:** The choices made before a job starts move onto a Settings tab. That tab holds the mode, the quality, the description, and the two folder paths. Start and Stop stay above the tabs, while live progress and output appear on Status. A project that has not been started opens on Settings.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Settings is the first tab in both modes, and a project that has not started opens there.
- [x] The tab shows the mode, the quality, the description, and the folder paths.
- [x] Start and Stop stay above the tabs. The Status tab holds live job progress and output.

## Comments

**2026-12-03.** Checked in the macOS window on rims, which has not been started. The detail opened on Settings. Start sat above the tabs. Settings showed Photogrammetry, the GPU line, "rims description", both folder paths, and Medium. Gaussian splatting changed the tabs to Settings, Sources, Cameras, Splat, and Scene. Switching back and opening Sources showed "58 photos in images." with frame_001.jpg onward.

**2026-12-03.** Commit `134c040` moved job progress and command output to Status. The Settings tab still holds the pre-run choices.

**Source:** The detail header held the setup for a project above the pipeline. Those choices belong on their own tab.

**Size:** under a day.
