---
name: git-commit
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
4. Group changes by logical change. If a change belongs in an earlier unpushed commit, stage it and run `git fixup <commit>` to squash it in.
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
   - Use the format `<area>: <lowercase imperative summary>`.
   - Keep the body short: a few sentences, rarely more than one paragraph. Omit it when the summary says enough.
   - In the body, explain only what the diff can't show, such as why and rejected alternatives. Don't describe what the code does.
6. Run `git status`, then report the commits created and any changes left uncommitted.
