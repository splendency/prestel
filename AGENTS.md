# Prestel

## UI/UX design

At the start of every task in this project, read and follow the three UI/UX skills:
`/Users/ianesquivel/Library/CloudStorage/GoogleDrive-ianesquivel2006@gmail.com/My Drive/AI files/skills/app-ui-ux-standard/SKILL.md` (Apple HIG, usability heuristics, Laws of UX,
WCAG), `/Users/ianesquivel/Library/CloudStorage/GoogleDrive-ianesquivel2006@gmail.com/My Drive/AI files/skills/Enrico-Learned-UI-UX/SKILL.md` (Enrico
Tartarotti's UI/UX bar) and `/Users/ianesquivel/Library/CloudStorage/GoogleDrive-ianesquivel2006@gmail.com/My Drive/AI files/skills/layout-and-spacing/SKILL.md` (padding,
spacing, alignment, radii and sizes). Read their `references/` files when the matching work
comes up. The rules in this file win where they conflict.

## Clean code

At the start of every task that writes, changes, reviews or refactors code, read
and follow `/Users/ianesquivel/Library/CloudStorage/GoogleDrive-ianesquivel2006@gmail.com/My Drive/AI files/skills/clean-codebase/SKILL.md`.
Read its `references/` files when the matching work comes up. The rules in this
project win where they conflict.

## Glass buttons

- Every clickable control on glass gets the system press: `.chromeGlass(interactive: true)` (or `.glassEffect(.regular.interactive())`).
- Don't put interactive glass inside a `ViewThatFits`. It can lose its press. To swap layouts by width, measure instead, as `CodeReviewPanel.controls()` does: draw the wide layout hidden with `.fixedSize()`, read both widths with `onGeometryChange`, and pass a compact flag.
- Glass buttons don't bounce their SF Symbol on press; use the plain button style there, not `SymbolPressStyle`.

## Linear

Track all work in Linear, team Prestel (key PRE).

- When a bug or request comes in, find its issue or open one before starting, and move it to In Progress.
- Keep the issue true as you work: what changed, the cause of a bug, and anything left unverified.
- Once the work is committed, write the commit hash on the issue and move it to Done. Uncommitted work stays In Review.
- Anything found but not fixed (a side bug, a known limit, an open question) gets its own issue, related to the one it came from.
