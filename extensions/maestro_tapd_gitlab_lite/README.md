# Maestro TAPD + GitLab Lite

Independent OTP extension for the company TAPD AI policy and the temporary
GitLab Lite repository backend. Git writes use SSH. Code search uses the local
complete reference by default. `GITLAB_REMOTE_BLOB_SEARCH_ENABLED=false` makes
`repo_remote_search` synchronize the requested branch in that reference and
search its current commit locally, even when the reference worktree remains on
`master`. Optional GitLab HTTP blob search is used only when the switch is
`true`. Merge requests,
reviews, pipelines, approvals, and merges remain manual.

For TAPD Bugs and Tasks, execution is opt-in: the item must be in an active
state and have `AI特殊工作流=接受/处理`. Their normalized `AI模型等级`
controls repository materialization; `xhigh` uses the bundled workflow's
`SOURCE_REPO_LOCAL_REFERENCE` as a fast local shared clone and checks out the
requested branch only when that reference already has the remote SHA. It does
not fetch the branch inside the task workspace. Set `SOURCE_REPO_PULL_PATHS` to
a comma-separated list of Git sparse-checkout patterns. Positive patterns expand
selected paths recursively; patterns beginning with `!` exclude matching paths:

```bash
SOURCE_REPO_PULL_PATHS=Game/.agents,Game/.codex,Game/.cursor,Game/Assets/_Script/*.cs,Game/Assets/_Script/**/*.cs,Game/Docs,Game/AGENTS.md,Game/openspec
SOURCE_REPO_REQUIRED_PULL_PATHS=Game/.agents,Game/.codex,Game/.cursor,Game/Docs,Game/AGENTS.md,Game/openspec,Game/build_simple_ui
```

When `SOURCE_REPO_PULL_PATHS` is set, the task workspace uses sparse checkout
and only those paths are materialized. When it is empty, `xhigh` retains the
complete checkout behavior. `low`, `medium`, and `high` always retain the blobless
sparse-checkout path and expand `SOURCE_REPO_REQUIRED_PULL_PATHS` before the
agent starts. Repository-owned agent rules and skills below
`SOURCE_REPO_PROJECT_SUBDIR` are exposed before Codex starts.

The host loads the extension through `MaestroTapdGitlabLite.RegistrySource` and
selects the Lite Git backend through the normal repo-provider registry. Remove
those two assembly registrations to run Maestro Core without the extension.

The manifest requires Core contract version 1. The TAPD policy and repository
backend are deliberately separate so a future upstream GitLab provider can
replace the backend without changing company field semantics.

## Workpad formatting

The Lite Workpad contract keeps headings and prose in normal Markdown while
using Markdown inline code for important identifiers and values. TAPD renders
those inline-code spans as the red emphasis used by the established Workpad
style, including for paths, branches, SHAs, commands, field values, and tool
names. The formatting rule is defined in
`priv/workflow_templates/_partials/tracker/tapd_git_only_workpad_contract.md`.
