# Bugger

Guidance for any agent working in this repository. `README.md` covers using the package, and `RELEASING.md` covers how merges, approvals and releases work.

- Engineering rules: before any engineering work in this repo, or a pull request review, read the `engineering` skill's index and the areas your task touches; the index says when each area applies. If that skill isn't installed, read https://raw.githubusercontent.com/ky1ejs/kstack/main/plugins/engineering/skills/engineering/SKILL.md and the area files beside it.
- Review gate: never edit `.github/workflows/review-gate.yml`, `.github/workflows/pr-events.yml` or `.github/scripts/review-gate.cjs`. They decide which pull requests may merge, and a change that an agent pushes with an admin's token can merge with nobody reading it, so only the repository's owner changes them. If your task needs a change there, name the file and the change, and leave it to the owner.
- Decisions: settled choices are in `docs/decisions/`, one per file. Read its `README.md` index and open the records your task touches before you change what they cover. Record a new lasting choice there, not in this file.
