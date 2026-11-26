Use this lifecycle only while the resolved route is dispatchable. The normal
implementation route is `developing`; `review`, `merging`, and terminal states
are human-owned or stopped states and are deliberately absent from
`tracker.lifecycle.active_states`.

Completion recovery:

Before repository operations, read the current issue and canonical workpad, including human comments, for both Bugs and Stories. Revalidate historical `### Confusions`; a previous error is not proof of a current blocker. If validation, commit, verified push, and reviewer handoff are already recorded with `branch_name` and `published_head_sha`, and no unhandled human feedback requires code changes, resume at step 9. Verify the recorded published SHA against that working branch with a read-only remote query; do not fetch or check out the development baseline, update `SOURCE_REPO_LOCAL_REFERENCE`, or repeat completed implementation and validation. The local workpad is only a recovery hint, never proof of delivery or completion.

A previous `tracker.complete_ai_workflow` read-back conflict is not an open Confusion until reproduced with the current typed tool. Retry completion with the canonical workpad id and prepared final body. Mark that historical Confusion resolved in the final body only after the tool confirms the field by read-back. If the tool still fails, keep the final workflow item unchecked and record the exact current error; do not edit code or keep retrying the same deterministic failure within this turn. Never claim completion based on HTTP success alone.

If delivery evidence is missing, the published SHA differs, or new feedback requires code changes, resume the normal development lifecycle. Before repository changes in a resumed full/partial checkout, run `repo-full-checkout require-current` and `repo-full-checkout refresh-task-ref` from `${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/` with the configured reference, remote URL, task repository, and development branch. Sparse checkouts must synchronize the development ref through the repo-core helper. Completion recovery does not waive repository checks when development resumes.

1. Read the {% if issue.entity_type == "bug" %}Bug{% else %}Story{% endif %} through `tracker.issue_snapshot` with comments included and `comment_limit: 100`. {% if issue.entity_type == "bug" %}Before any other action, inspect every existing `### Confusions` entry and verify whether each described problem still exists. Do not treat the mere presence of historical Confusions as a blocker. If any problem still exists, record the complete current Confusions evidence in the canonical workpad by calling `tracker.upsert_workpad` with `outcome: blocked_confusions`, then stop; that machine-readable outcome makes Maestro end the worker immediately and set `AI特殊工作流` to `AI异常`. Never use `blocked_confusions` for a resolved or historical-only Confusions entry. If every problem is gone, mark each corresponding Confusions entry resolved in the workpad (for example `- [x] ... — resolved: <evidence>`) and continue the normal workflow. Never use the deleted `AI是否遇到异常` field. If the Bug was previously completed and has been returned to `接受/处理`, treat it as a rework round: identify every human feedback comment whose id is not already recorded in a completed round, use those comment ids and timestamps as the incremental feedback boundary, and append a new `Rework Round N` entry to the same workpad. Never create a second workpad or silently treat a previously checked plan as proof that the new feedback is complete.{% endif %} Read or create exactly
   one canonical workpad through `tracker.upsert_workpad`. Keep its full body
   mirrored in workspace-root `.symphony-tapd-workpad.md`; never put that file
   under `repo/` or commit it. {% if issue.entity_type == "bug" %}Pass `entity_type: "bug"` whenever creating a workpad or general comment.{% endif %}
2. Reconcile the workpad plan, acceptance criteria, and validation checklist.
   Record a concrete reproduction or baseline signal before editing code.
3. {% if issue.entity_type == "bug" %}For a rework round, read the exact previously published `branch_name` and `published_head_sha` from the canonical workpad. Fetch the remote with `${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo fetch`, then use `repo_checkout` with `mode: create_or_switch`, that exact working branch name, and `base: origin/<working-branch>`; confirm the checked-out history contains the previous published SHA. Reuse the original working branch instead of creating a second branch. For an initial round, {% endif %}use {% if issue.branch_name %}`origin/{{ issue.branch_name }}` from the
   Story's `代码分支` field{% else %}`origin/{{ repo.base_branch }}` because the
   Story has no explicit development branch{% endif %} as the development
   base. Synchronize that ref with the repo-core helper when needed, then use
   `repo_checkout` with canonical mode `create_or_switch`,
   `identifier: "{{ issue.entity_type }}-{{ issue.identifier }}"`, no explicit `branch`, and explicit base
   {% if issue.branch_name %}`origin/{{ issue.branch_name }}`{% else %}`origin/{{ repo.base_branch }}`{% endif %}
   to create a Story-specific branch without configured-base synchronization
   in that checkout call. Let repo-core derive the working branch from the
   category-qualified identifier and configured work prefix; never invent a branch name or pass
   both `identifier` and `branch`. Confirm the working branch is neither the
   development base nor final integration branch `{{ repo.base_branch }}` and
   follows the configured work prefix before any commit or push.
4. Repository materialization follows `AI模型等级`. `xhigh` uses a
   local-first checkout borrowed from the configured reference repository.
   It checks out the requested branch only when that reference already contains
   the same commit as the remote, and it does not fetch the branch inside the
   task workspace. When `SOURCE_REPO_PULL_PATHS` is configured, only those
   repository-relative directories and their descendants are materialized
   through sparse checkout; when it is empty, the complete checkout working
   tree is materialized.
   Repository-owned `AGENTS.md` guidance and skills are installed before Codex
   starts. Read and follow the generated workspace-root `AGENTS.md`, do not call
   `repo_sparse_add`, and use local search inside the configured project root.
   `low`, `medium`, and `high` use the blobless sparse checkout and sparse index.
   Those modes already contain every path in `SOURCE_REPO_REQUIRED_PULL_PATHS`,
   including repository rules and skills. Read those paths before planning.
   In that mode, call `repo_remote_search` with exact identifiers and the
   development ref. By default it searches the complete local reference without
   switching its worktree; GitLab blob search is used only when
   `GITLAB_REMOTE_BLOB_SEARCH_ENABLED=true`. Then call `repo_sparse_add` only for the smallest required
   target directories; never add `.` or the repository root. In either mode, fetch Git
   LFS objects only for explicitly required paths, work only under `repo/`, run
   every repository and Story-required validation step, and record commands and
   outcomes in the workpad.
5. Use `repo_diff` with its whitespace check enabled, compare against the Story
   development base, and verify that only the intended changes are present.
6. Use `repo_commit` with canonical mode `all` or `staged`. Never commit
   directly on the Story development base or final integration branch.
7. Use `repo_push` to publish the working branch. A push is successful only
   when its `publishedHeadSha` equals `headSha`. If `repo_push` is not present
   in the inventory, use `${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo push`
   and verify the remote branch SHA equals local `HEAD`.
8. After a successful push, update the canonical workpad and mirror with the
   remote repository, branch name, commit SHA, validation results, and
   reviewer-ready `suggested_mr_title` and `suggested_mr_description` text.
   These fields are handoff text only; do not create or update an MR. {% if issue.entity_type == "bug" %}For every completed rework round, record the handled human feedback comment ids, the reused branch name, the new published SHA, and the round validation result. Prepare one final full workpad body that preserves prior rounds and changes the final AI workflow checklist item to `- [x]`, with a note that `AI特殊工作流=AI已解决` was confirmed by typed-tool read-back. Do not write that final body with `tracker.upsert_workpad`; pass it to the completion tool so it cannot appear before field verification succeeds.{% endif %}
9. Before completion, verify the final body has no unchecked items in `Plan`, `Acceptance Criteria`, or `Validation`, no unresolved `Confusions`, and concrete values for all six `Git Handoff` fields. `commit_sha` and `published_head_sha` must be full matching SHAs from the verified push. Do not check items without actually completing and validating the work. The completion tool rejects incomplete final bodies before changing the AI workflow field; correct the reported omissions and retry only after completing the work. Only after the code change is validated, committed, pushed, and recorded in the workpad, call `tracker.complete_ai_workflow` with `issue_id`, the canonical `workpad_id`, and the prepared final workpad `body`. The tool must change `AI特殊工作流` from `接受/处理` to `AI已解决`, read the {% if issue.entity_type == "bug" %}Bug{% else %}Story{% endif %} back, verify the resolved value, and only then update that same workpad with the final body. A stale read-back or final workpad update failure is not success. Do not change the TAPD issue status. After the tool succeeds, mirror the same final body in workspace-root `.symphony-tapd-workpad.md` and stop; Maestro then removes this task workspace but retains the shared Git object cache.

Push failure policy:

- For a non-fast-forward rejection, synchronize the Story development base
  through the existing repo-core flow, resolve conflicts without rewriting
  unrelated history, rerun validation, then retry the normal push.
- For authentication, permission, protected-branch, missing SSH tooling, or
  host-key failures, stop and record the exact blocker. Do not rewrite the
  remote, switch transport protocols, expose credentials, or bypass policy.
- Never use `--force`. Use `--force-with-lease` only when the Story explicitly
  requires an intentional history rewrite and the repository policy permits it.
- Never push the Story development base or final integration branch, and never
  use a work branch that does not satisfy the configured prefix policy.

If review requests changes, a human records the requirements in TAPD and moves
the Story back to `developing`. Maestro then resumes from the canonical workpad
and repeats implementation, validation, commit, push, SHA verification, and
handoff. It does not read hosting-platform review comments or pipeline state.
