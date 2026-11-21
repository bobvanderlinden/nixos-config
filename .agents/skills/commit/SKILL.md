---
name: commit
description: Group working-tree changes into logical commits that follow this repository's message style.
---

1. Inspect the working tree:

   ```sh
   git status --porcelain
   git diff --no-ext-diff --staged
   git diff --no-ext-diff
   ```

   Read untracked files before grouping them.
2. Commit only changes from the current task unless the user asks for more. Ask about unrelated or unfinished changes. Never commit secrets or local-only files.
3. Commit already staged changes as their own group, or ask before unstaging them.
4. Group changes by logical change. If a change belongs in an earlier unpushed commit, use `git commit --fixup <commit>` or `git absorb`.
5. For each group:
   - Stage whole files with `git add <path>`.
   - Stage part of a file by line range:

     ```sh
     git diff --no-ext-diff --unified=0 -- <path> \
       | filterdiff --lines=<first>-<last> \
       | git apply --cached --unidiff-zero -
     ```

     Take the line numbers from the `@@ -<line>` hunk headers, not from the read tool. Use `--hunks=<number>` to select hunks by position instead. If one hunk mixes changes from several groups, ask the user how to split it.
   - Check `git diff --no-ext-diff --staged` before committing.
   - Use the format `<area>: <lowercase imperative summary>`, matching `git log --format=%s`. Use the body to explain why the change was made this way, such as constraints, rejected alternatives, and non-obvious choices.
6. Run `git status`, then report the commits created and any changes left uncommitted.
