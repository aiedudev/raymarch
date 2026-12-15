Always pull changes from remote and reconcile before making changes. 
Always commit your changes. Always rebuild and rerun after changes.
Whenever you release a moderate sized feature with no major issues, automatically upgrade the homebrew tab.
When restarting raymarch always make sure there's only one (newest) version running at a time.

# Multi-Agent Git Protocol

## Workspace Isolation
- Create linked worktrees in the main checkout’s `.worktrees/` directory to keep them out of the home directory and build cache.
- Every agent must work in its own Git worktree.
- Every agent must use a dedicated feature branch.
- Never modify another agent's working directory.
- Never work directly on `main`.

## Commit Rules
- Commit changes only to your assigned branch.
- Stage specific files rather than using `git add .`.
- Never force-push.
- Do not rebase, and do not merge into main by hand: `make install` does the merge (see Integration).
- Do not modify shared dependency lockfiles without coordination.

## Task Boundaries
- Only modify files relevant to your assigned task.
- Coordinate before modifying shared interfaces or configuration.
- Do not overwrite another agent's work.
- Communicate changes to shared APIs and data structures.

## Completion
Before reporting completion:
1. Run relevant tests.
2. Verify your working tree.
3. Commit all intended changes.
4. Report your branch name and commit hash.
5. Summarize modified files and any integration concerns.

## Integration
- `make install` is the integration step, and the only way to install. From a branch it merges main into the branch, runs the tests if main brought changes, moves main forward to the branch, then builds and installs from the main checkout. Thus the installed copy always has the work of every agent.
- Commit before `make install`; it stops if the branch has changes that are not committed.
- If it stops on a conflict or a failed test, fix that on your branch, commit and run it again.
- One install runs at a time; a second one waits.
- Do not use `INSTALL_BRANCH=1` (installs the branch with no merge) unless the user asks.
