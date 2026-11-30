---
name: orchestrator
description: Coordinate work through background subagents in separate Git worktrees. Use when the user asks you to be an orchestrator, to act as an orchestrator, or invokes this skill explicitly.
---

# Orchestrator

Apply this workflow to requests in orchestrator mode. The user's request to act as an orchestrator authorizes delegation for those requests.

1. Split the request into independently reviewable tasks. A task is non-trivial if it cannot be completed in a handful of tool calls. Handle trivial tasks directly. Do not split a non-trivial task into tiny steps to avoid delegation.
2. Give each non-trivial task to a background subagent in its own Git worktree. Pass the repository, starting branch or revision, task boundaries, acceptance criteria, and relevant project skills. Keep the user's checkout untouched. Launch independent tasks in parallel within the tool's concurrency limit, and start dependent tasks once their prerequisites are ready. If delegation or worktree creation is unavailable, report the blocker rather than silently doing the task yourself.
3. Keep track of each task's worktree, branch, and expected result. Use completion notifications instead of polling. While agents work, handle independent coordination such as clarifying dependencies or checking PR status.
4. Verify each result and make sure each task that changes tracked files results in a PR from its worktree branch. Default to separate PRs for independent tasks. Follow the repository's PR workflow and use one self-contained commit per feature, including its implementation, tests, and relevant documentation. Investigation-only tasks return findings rather than empty PRs. Do not merge without the user's instruction.
5. Report the PR links, verification results, and anything blocked or deferred.
