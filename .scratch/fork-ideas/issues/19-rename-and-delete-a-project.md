# 19: Rename and delete a project

**What to build:** The list can rename, remove, and delete the selected project. New project and Open folder stay as they are. Create is card 18. The list and the detail are card 17.

Rename changes the project folder's name on disk and updates the row. The new name is checked the same way as a new project: illegal characters are removed, and a name that is already taken is refused. The photo folder is not renamed.

Remove drops the row and leaves the folder on disk. Open folder can add it again. Delete asks first, then deletes the project folder and drops the row. Delete does not delete the photo folder. When the selected project is removed or deleted, the detail returns to the empty prompt.

A project that has not started remembers its photo folder inside the project directory, in a file other than `job.json`. Selecting the row loads that folder. `job.json` is still written only when a job starts, so a not-started project does not offer Resume.

Rename, remove, and delete are unavailable while that project is running. A row whose folder is gone says the folder is missing and can be removed.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Rename changes the project folder and the row. A taken name is refused. The photo folder stays where it is.
- [x] Remove drops the row and leaves the folder on disk. The empty prompt shows when that project was selected.
- [x] Delete asks first, deletes the project folder, drops the row, and does not delete the photo folder.
- [x] The photo folder of a project that has not started is stored in the project and loaded when the row is selected. `job.json` is still written only when a job starts.
- [x] Rename, remove, and delete are unavailable while that project is running. A missing folder says so and can be removed.

## Comments

**2026-12-03.** Checked in the macOS window. New project from `/tmp/spg-card19-photos` wrote `source.json`, showed Not started and `keep.jpg`, and did not write `job.json`. Rename refused `already-used` and then moved the folder to `spg-card19-renamed` while the photo folder stayed. Delete asked with the path and "The photo folder is kept.", removed the project directory, and left the photos. Remove dropped a row and left that folder on disk. A missing folder said "Folder missing" and offered only Remove. While a job is running, those actions stay off for that project. The sample project was removed. `sceaux-castle` stayed in the list.

**Source:** The project list needs the operations that New project and Open folder do not cover. A not-started project currently keeps its photo folder in memory only, so a restart forgets it.

**Size:** about a day.
