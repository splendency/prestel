# Prestel

## Glass buttons

- Every clickable control on glass gets the system press: `.chromeGlass(interactive: true)` (or `.glassEffect(.regular.interactive())`).
- Don't put interactive glass inside a `ViewThatFits`. It can lose its press. To swap layouts by width, measure instead, as `CodeReviewPanel.controls()` does: draw the wide layout hidden with `.fixedSize()`, read both widths with `onGeometryChange`, and pass a compact flag.
- Glass buttons don't bounce their SF Symbol on press; use the plain button style there, not `SymbolPressStyle`.
