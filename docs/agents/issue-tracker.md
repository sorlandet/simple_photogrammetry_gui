# Issue tracker: Local Markdown

Issues and specs for this repo live as markdown files in `.scratch/`.

Start at [the Kanban board](../../.scratch/board.md). See [workflow and transitions](../../.scratch/README.md).

## Conventions

- One feature per directory: `.scratch/<feature-slug>/`
- The spec is `.scratch/<feature-slug>/spec.md`
- Implementation issues are one file per ticket at `.scratch/<feature-slug>/issues/<NN>-<slug>.md`, numbered from `01`, never a single combined tickets file
- Each Kanban card records `Stage: backlog|ready|in-progress|review|done` near the top. `Status:` is optional and records triage only (see [triage labels](triage-labels.md)).
- Put the next action in a single `Next:` line and card dependencies in `Blocked by:`. Keep these fields above the first level-two heading. Use `NN` for a dependency in the same workstream or `feature-slug#NN` across workstreams.
- Comments and conversation history append to the bottom of the file under a `## Comments` heading

After adding a card or changing its board fields, regenerate the board with `python3 .scratch/board.py`. Use `python3 .scratch/board.py --check` to verify that the committed view matches the cards.

## When a skill says "publish to the issue tracker"

Create a new ticket under `.scratch/<feature-slug>/issues/` (creating the directory if needed). Use `Stage: backlog` until the issue is ready to pull. Specs stay directly in the feature directory.

## When a skill says "fetch the relevant ticket"

Read the file at the referenced path. The user will normally pass the path or the issue number directly.

## Wayfinding operations

Used by `/wayfinder`. The **map** is a file with one **child** file per ticket. A child without a Kanban `Stage:` belongs to the map and is not shown on the app-work board.

- **Map**: `.scratch/<effort>/map.md` (the Notes / Decisions-so-far / Fog body).
- **Child ticket**: `.scratch/<effort>/issues/NN-<slug>.md`, numbered from `01`, with the question in the body. A `Type:` line records the ticket type (`research`/`prototype`/`grilling`/`task`); a `Status:` line records `claimed`/`resolved`.
- **Blocking**: a `Blocked by: NN, NN` line near the top. A ticket is unblocked when every file it lists is `resolved`.
- **Frontier**: scan `.scratch/<effort>/issues/` for files that are open, unblocked, and unclaimed; first by number wins.
- **Claim**: set `Status: claimed` and save before any work.
- **Resolve**: append the answer under an `## Answer` heading, set `Status: resolved`, then append a context pointer (gist + link) to the map's Decisions-so-far in `map.md`.
