# AGENTS.md

## Agent skills

### Issue tracker

Issues and specs live as local markdown files under `.scratch/<feature>/`. See `docs/agents/issue-tracker.md`.

Use [the Kanban board](.scratch/board.md) to pick up work. Update the card's `Stage:` and `Next:` when work moves, then run `python3 .scratch/board.py`.

Record experiment results and reproduction steps in the relevant issue card. Capture project-wide findings in [Lessons learned](docs/lessons-learned.md) and link to the supporting evidence.

### Triage labels

The five default roles (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`), recorded as a `Status:` line in each issue file. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
