# 20: Name a project and import its photos

**What to build:** New project asks for a name and a description, then for the folder where the source photos are. The app creates the project under Documents, in `Simple Photogrammetry`, using that name. A name that is already taken is refused. The photos are copied into the project's `images` folder. The folder the user picked is left as it is. Files that are not photos are not copied.

The description is stored in the project and shown on its detail. A project with no `job.json` still says Not started, and it does not offer Resume. The job reads the imported photos when it starts.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] New project asks for a name and a description, then for the source folder. The new row is selected.
- [x] The project folder is created under Documents, in `Simple Photogrammetry`, with the name the user entered. A taken name is refused.
- [x] The photos are copied into the project. The source folder is unchanged, and files that are not photos stay there.
- [x] The description is saved in the project and shown on the detail. A project that has not started does not offer Resume.

## Comments

**2026-12-03.** The detail no longer has Change Image Folder or Change Output Folder. The project folder is the output, and the photos are the ones imported into it. Open folder still opens an existing project.

**2026-12-03.** Checked in the macOS window. New project asked for a name and a description, then for the source folder. `spg-card20` with description "a wheel" was created under Documents, in `Simple Photogrammetry`. `keep.jpg` was copied into `images`, `note.txt` was not, and the source folder was unchanged. The detail showed the description, the imported photos, and Start. There was no `job.json`. Delete said the imported photos go with the project, and the source folder remained. A name that is already a project folder is refused before the photos are chosen.

**Source:** The creation flow from card 18 named the project after the photo folder and left the photos where they were. A new project should have its own name and description, and the photos should be imported into it.

**Size:** about a day.
