# sundayloops-effect

A Claude Code skill: the rules and workflow for SundayLoops layer types. `SKILL.md` is the entry point, with `loops.md` and `translate.md` beside it.

## The optional technique references

`techniques/` isn't in git. `./fetch-techniques.sh` makes it: 14 GLSL technique notes from MiniMax-AI/skills (`skills/shader-dev/techniques/`, pinned to a commit), with their MIT licence as `techniques/LICENSE.txt`. The script adds a header to each file and replaces every line with a `sin()`-based hash.

They're kept out of the repository so third-party text isn't redistributed here:

- **The MIT notice stays with the copies.** Keep `LICENSE.txt` and the header in each file.
- **Code in the app is written fresh**, not pasted from `techniques/`. Ideas and maths aren't covered by copyright, but snippets are. If a recognisable function is copied into `app/public/shaders/`, add a comment crediting it and its licence.
- **The upstream credits are incomplete.** Many snippets are well-known code by other people, such as Inigo Quilez's 2D distance functions, the cosine palette and ShaderToy shaders. MiniMax's licence only covers what MiniMax wrote. ShaderToy's default licence is CC BY-NC-SA 3.0 (non-commercial, share-alike). Find the original and its licence before copying one, or write it from the maths.
