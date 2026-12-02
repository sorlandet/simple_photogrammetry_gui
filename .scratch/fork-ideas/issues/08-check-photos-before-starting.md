# 08: Check the photos before starting

**What to build:** Before a job starts, the app scans the image folder and warns about what usually makes a reconstruction fail: too few photos, blurry photos, near-duplicates, and photos of different sizes or shapes (crops, screenshots). The user can leave out the flagged photos or continue anyway.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Warns below about 20 photos
- [ ] Each photo gets a sharpness score; blurry ones are listed with thumbnails
- [ ] Near-duplicates are detected
- [ ] Mixed resolutions and aspect ratios are flagged
- [ ] Never blocks: "Continue anyway" is always available
- [ ] The rims set (several different wheels, crops) produces clear warnings

**Source:** "capture-quality preflight" in NinjaKristo/simpogramm's SUGGESTIONS.md (an idea, not implemented); the scoring method from promiseeuler's frame picker (sharpness by Laplacian variance, exposure, dHash for duplicates). Can share the scoring code with 07 if 07 uses OpenCV.

**Size:** about a day.
