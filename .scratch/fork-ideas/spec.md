# Ideas from other forks

[Current Kanban board](../board.md)

Backlog of features and fixes found in the forks of
[edin45/simple_photogrammetry_gui](https://github.com/edin45/simple_photogrammetry_gui)
that are worth bringing into the `macos-support` branch. Surveyed on 2026-12-02.

## How the forks were surveyed

The upstream repository has 36 forks besides ours. Every branch of every fork was
compared with every upstream branch, and only commits that upstream does not
contain were counted. Eight forks have work of their own; the other 28 are
unchanged copies. Nothing from the forks was run.

| Fork | What it adds |
|---|---|
| NinjaKristo/simpogramm | Video input (FFmpeg), "Create Both", crash-safe resume, job log and status sidebar, failed-job recovery, semantic version compare |
| sdawka | Headless Python server with a web UI, learned matching (ALIKED + LightGlue), alignment diagnostics, SuperSplat viewer, Brush cache fix |
| promiseeuler | Video frame picker: sharpest, distinct frames per second (Python + OpenCV) |
| EveraertJan | Early macOS port: staged prebuilt tools, OpenMVS meshing instead of PoissonRecon |
| stoneburner | macOS helper lookup inside the app bundle, tools-folder environment variable |
| Darling-02-02 | Official INRIA 3DGS (CUDA) instead of Brush |
| sgeisselsoeder | Nix launcher for non-NixOS Linux distributions |
| sifhg | Mermaid diagram of the UI flow |

## Tickets

| # | Ticket | Source |
|---|---|---|
| 01 | Update check compares versions | NinjaKristo |
| 02 | Keep Brush snapshots and cache out of the output folder | sdawka, verified on our runs |
| 03 | Version check leaves OpenMVS logs in the current folder | found during the survey |
| 04 | Stop at the step that failed and say why | NinjaKristo |
| 05 | Rate the camera alignment and advise how to reshoot | sdawka |
| 06 | Learned feature matching | sdawka |
| 07 | Start from a video | NinjaKristo, promiseeuler |
| 08 | Check the photos before starting | NinjaKristo (idea), promiseeuler (method) |
| 09 | Save each job's log in the output folder | NinjaKristo |
| 10 | Resume an interrupted or failed job | NinjaKristo, sdawka |
| 11 | Mesh and splat from one camera alignment | NinjaKristo |
| 12 | Progress for dense reconstruction, time per step | NinjaKristo |
| 13 | Actions when the job is done | NinjaKristo, sdawka |
| 14 | View the splat result | sdawka |
| 15 | Find helper programs inside the app bundle | stoneburner, EveraertJan |
| 16 | Turntable photogrammetry videos | NinjaKristo (idea only) |
| 17 | Project list and pipeline detail | window layout for the next UI pass |
| 18 | New project from the source | photo folder, or a video once card 07 extracts the frames into that project |
| 19 | Rename and delete a project | list actions beyond New project and Open folder |
| 20 | Name a project and import its photos | new project asks for a name and a description, then copies the photos in |
| 21 | Preview the source photos | thumbnails on the Sources tab |
| 22 | Project settings tab | mode, quality, and the project folders leave the header |

## Considered and not carded

- **sdawka's headless server.** It is a second copy of the whole pipeline in
  Python, Linux and CUDA only, and listens on all interfaces without
  authentication. Its useful parts are carded separately (05, 06, 13, 14).
- **Darling-02-02's official 3DGS.** CUDA only, and the INRIA licence allows
  non-commercial research use only.
- **EveraertJan's and stoneburner's macOS ports.** Superseded by `macos-support`;
  EveraertJan avoided the PoissonRecon crash by switching meshing, while we fixed
  it. The bundle lookup idea is ticket 15.
- **sgeisselsoeder's Nix launcher.** Linux only; a candidate for upstream instead.
- **sifhg's UI-flow diagram.** The About window's Pipeline tab covers the flow.
- **NinjaKristo leftovers.** The large-dataset "safe" mode and its 0.7× densify
  heuristic, the repair of its own legacy video jobs, and a Windows-specific
  COLMAP/OpenMVS input workaround.
- **Smaller ideas from NinjaKristo's SUGGESTIONS.md** (GLB export, scale tools, job
  queue, CLI, job dashboard) and Darling-02-02's splat-to-point-cloud converter:
  low value for now.
