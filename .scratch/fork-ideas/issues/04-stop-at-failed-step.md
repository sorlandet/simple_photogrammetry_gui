# 04: Stop at the step that failed and say why

**What to build:** After each helper program, the pipeline checks its exit code and the files that step must produce. If either is wrong, the job stops right there with a message such as "Failed at camera alignment: COLMAP produced no model" or "Failed at texturing: texrecon exited with code 1". Today it carries on and fails later at an unrelated step; for example, when alignment builds no model the user sees "went wrong at DensifyPointCloud".

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Alignment that builds no model stops at step 3 with a message naming camera alignment
- [x] A non-zero exit code is reported with the tool name and the code
- [x] The existing retry loops for densification and meshing keep working
- [x] Stop still works at every step
- [x] On macOS, Brush's exit code reaches the app through the `script` wrapper (verify)
- [x] Tests with a fake tool runner cover one successful and one failing run

**Source:** NinjaKristo/simpogramm checks exit codes and expected outputs after every tool (`360eaae`, `11a8dcf`); upstream never checked them. Also closes our open item about the misleading DensifyPointCloud message.

**Size:** about half a day.

## Comments

**2026-12-02, done.** The root cause: `runCommand` ended with `return exitCode;` after a `try` block that declared the local `exitCode`, so the name resolved to `dart:io`'s own process exit code. Every step therefore "succeeded". `runCommand` now returns the program's exit code (null if it could not start), and each step checks it and the files it must write. The final attempt of the densify and meshing retry loops no longer reports a failure when that attempt succeeded.

With the real tools: Sceaux Castle ends "Done" (37 s). The rims set now stops after 5 s with "Failed at camera alignment: COLMAP could not align the photos, so no camera model was built (COLMAP global_mapper exited with code 1)", where it used to fail later at "DensifyPointCloud". COLMAP 4.2.1 exits with code 1 ("Global mapping failed") rather than writing nothing, so both cases get the plain-words message. `script` passes Brush's exit code through (checked with `exit 3`).

Eight tests run the pipeline against shell-script stand-ins for the tools. Seven of them were run against the old code and six failed; only the all-steps-succeed case passed. The eighth, for global_mapper exiting with code 1, was added afterwards.
