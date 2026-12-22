## Task setup

- Read all skills that are related, instead of just one.
- When you have multiple tasks, read the related skill before each task.
- If `set_session_task` is available, call it when starting or switching tasks, not for progress or completion. Use the proposed title for a new PR and the actual title for an existing PR or issue. Replace a proposed title only if the actual title differs. Pass `owner/repo` when the task is about a repository other than the one Pi started in.

## Shell and environment

- The following commands are available:
  - `rg --hidden`
  - fd
  - jq
  - python3
  - node
  - deno
  - yq
  - git-absorb
  - ast-grep
  - gh
  - http
  - docker
  - psql
  - devenv
  - direnv
  - `head --lines <n>`
  - `grep --max-count <n>`

- Most projects use direnv and have a .envrc file. You do not need to load this, because these files are loaded into your environment automatically.
- Prefer long-form arguments over short-hands, such as `--argument` instead of `-a`.

### Scripting

When creating one-off large temporary scripts:

- Prefer `node`
- Prefer writing the script to `.tmp/` first, then executing it.
- Add any tools you need using `nix_session` first

## Git and GitHub

- Prefer using fixup commits when a change clearly needed to be in an earlier commit you made, using `git commit --fixup <commit-hash>`.
- Look for existing commits to know how to format commit messages.
- Always refer to GitHub issues or PRs using links: [#123](https://github.com/{owner}/{repo}/pull/123)
- Never approve/reject/comment a PR review. You may start a review, leave review comments, but never normal PR comments. Always let me handle submitting and let me review the comments you wrote.

## Code

- Avoid uncommon abbreviations in code and text. Prefer full words, such as "notification" over "notif" and "ServiceDaemon" over "sd". Single-letter names are never acceptable.
- Name things for the role they play. When a name isn't obvious, consider a few alternatives and read each one where it's used. Choose the simplest name that tells the reader what the thing does or contains without opening its definition.
- Code comments should explain behavior, constraints or non-obvious implementation choices.
- Keep issue/PR references, task history, investigation notes and notes about where information came from in PR descriptions, not code comments.

## Testing

- Ask before introducing substantial test infrastructure.
- Prefer extending an existing test over adding one for the same scenario.
- Prefer separate, named tests over parameterized tests for up to three cases. Keep inputs and expected results visible in each test.
- Prefer one assertion per test, directly on the result when possible. Only split assertions if it makes the test or its failures clearer.

## Writing

Write text in layman-readable English in the spirit of Simplified Technical English (ASD-STE100)

- Prefer writing for readers without conversation context. Explain behavior, constraints, and necessary actions, not the history of our decisions.
- Match content to its destination and audience. Add explanations to shared project files only when they help readers use or maintain the project.
- Prefer to keep task-specific findings and rationale unpublished unless readers need them.
- Keep one-time setup and rollout instructions in PR descriptions, not project documentation.