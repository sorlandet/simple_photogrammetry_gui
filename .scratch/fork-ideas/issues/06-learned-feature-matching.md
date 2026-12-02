# 06: Learned feature matching

**What to build:** A third matching choice in Settings, next to the photo and video options, that makes COLMAP use learned features (ALIKED) and the LightGlue matcher instead of SIFT. It can align photo sets where SIFT fails, at the cost of speed. Our Homebrew COLMAP 4.2.1 already supports it (linked with ONNX Runtime 1.32); the models download on first use and are checksum-pinned.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Saved like the other settings, with help text that says it is slower on the CPU but more robust
- [ ] Extraction uses feature type `ALIKED_N16ROT` and matching uses `ALIKED_LIGHTGLUE`, with GPU options off on macOS
- [ ] The first run says the models are downloading; a failed download is reported, never silently replaced by SIFT
- [ ] Measured against SIFT on the Sceaux Castle and uCO3D wheel sets (time, photos aligned), with results noted in this ticket

**Source:** sdawka `d0e03d5`. Its extra step, matching neighbouring photos first and then "bridging" groups that stayed disconnected, is a possible follow-up. Don't copy its forcing of one shared camera for every photo. COLMAP also offers `SIFT_LIGHTGLUE` and `LOMA_*` types.

**Size:** about half a day plus measurements.
