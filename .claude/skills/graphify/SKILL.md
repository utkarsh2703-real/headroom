---
name: graphify
description: Find where something lives in the Swift code without reading whole files. Use before opening a large source file, when you need the layout of a file, or when the user says "graphify".
---

# Graphify

A local map of the code in `graphify-out/` (git ignores it). Nothing leaves this Mac.

1. `graphify update .` builds or refreshes the map in about a second. Run it first, and after changing code.
2. `graphify outline <file>` lists every symbol with its line number. Then read only the lines you need. Outlines are about a seventh of the size of the files.
3. `graphify def <Name>` gives the file and line of a type or function.

**Don't trust `callers`, `tests`, `importers` or `chain` here.** They miss most Swift calls: checked 2026-12-14, `callers plan` found 0 of more than 40. Use `grep -rn` to find callers, and always before changing a shared function. "Not found" proves nothing.

Don't run the full documentation and image scan. It reads every picture through the model and costs far more than it saves.

If `graphify` is missing, use `grep`. To install the version that was checked:

```bash
python3 -m venv ~/.local/share/graphify
~/.local/share/graphify/bin/pip install --only-binary :all: graphifyy==0.9.130
ln -s ~/.local/share/graphify/bin/graphify ~/.local/bin/graphify
```
