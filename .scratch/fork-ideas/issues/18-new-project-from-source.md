# 18: New project from the source

**What to build:** New project asks only for the source. The user picks a photo folder. The app creates the project folder, names it from that folder, and selects the new row. The photos stay where they are. The job copies them into the project when it starts, as it does now. Open folder stays for a project that already exists.

The project folder is created under the user's Documents folder, in `Simple Photogrammetry`. The name is the photo folder's name. If that name is already taken, the app adds `-2`, then `-3`, and so on. It does not overwrite an existing project.

The working folders inside the project, including `temp/sparse` and `temp/dense/sparse`, are still created when the job starts. `temp/database.db` is not created before the job starts.

A video uses this same action. Card 07 extracts the frames into the project. Until that card is done, New project accepts a photo folder.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] New project asks for a photo folder and nothing else. The new row is selected, and the detail shows that project.
- [x] The project folder is created under Documents, in `Simple Photogrammetry`, named from the source. A taken name gets the next free suffix.
- [x] The photos stay in the folder the user picked. A project with no `job.json` says Not started.
- [x] Open folder still adds an existing output folder.
- [x] The pipeline's working folders, including `temp/database.db`, are created when the job starts.

## Comments

**2026-12-03.** New project uses `getDirectoryPath` and `getApplicationDocumentsDirectory`. Choosing `/tmp/spg-card18-check` created `Documents/Simple Photogrammetry/spg-card18-check`, selected that row, and showed its photo. The project directory had no `job.json` and no `temp/database.db`. A taken name gets `-2`, then `-3`, covered by the shell tests. Checked in the macOS window.

**2026-12-03.** Card 20 replaces the questions this card asked. A new project now asks for a name and a description, then copies the photos into the project.

**Source:** The creation flow agreed after the project-list shell. A new project should start from the photos or a video, and the app should make the project folder. Frame extraction into that folder is card 07.

**Size:** about a day.
