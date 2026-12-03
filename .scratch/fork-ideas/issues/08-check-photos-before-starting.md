# 08: Check the photos before starting

**What to build:** Before a job starts, the app scans the image folder and warns about what usually makes a reconstruction fail: too few photos, blurry photos, near-duplicates, and photos of different sizes or shapes (crops, screenshots). The user can leave out the flagged photos or continue anyway.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Warns below about 20 photos
- [x] Each photo gets a sharpness score; blurry ones are listed with thumbnails
- [x] Near-duplicates are detected
- [x] Mixed resolutions and aspect ratios are flagged
- [x] Never blocks: "Continue anyway" is always available
- [x] The rims set (several different wheels, crops) produces clear warnings

**Source:** "capture-quality preflight" in NinjaKristo/simpogramm's SUGGESTIONS.md (an idea, not implemented); the scoring method from promiseeuler's frame picker (sharpness by Laplacian variance, exposure, dHash for duplicates). Can share the scoring code with 07 if 07 uses OpenCV.

**Size:** about a day.

## Comments

**2026-12-03, photo check.** Start on the rims project warns before the job. Four softer frames are listed with thumbnails and scores: frame_003.jpg 256, frame_023.jpg 300, frame_002.jpg 302, frame_036.jpg 308. Continue anyway and Leave out flagged photos are both there. Dismissing the warning leaves the job unstarted: the 58 photos stay in place, and the finished job is unchanged. Every rims frame is 1920×1080, so size and shape stay quiet, and no pair is close enough to call a near-duplicate. Leaving flagged photos out was checked on a temporary project, where they move into that project's left-out folder. A photo folder outside the project is not moved.
