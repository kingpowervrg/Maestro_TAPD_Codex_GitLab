---
workflow:
  profile:
    kind: coding_pr_delivery
    version: 1
    options:
      requirements:
        change_proposal: false
        typed_tracker_tools: true
        typed_repo_tools: false
tracker:
  kind: tapd
  auth:
    api_key: $TAPD_API_USER
    api_secret: $TAPD_API_PASSWORD
  provider:
    assignee: $TAPD_ASSIGNEE
    platform:
      workspace_id: $TAPD_WORKSPACE_ID
      comment_author: $TAPD_COMMENT_AUTHOR
      allow_state_updates: false
      bug_ai_workflow:
        field: $TAPD_BUG_AI_WORKFLOW_FIELD
        accepted_value: 接受/处理
        resolved_value: AI已解决
        exception_value: AI异常
        active_states: [new, reopened]
      bug_ai_model_level:
        field: $TAPD_BUG_AI_MODEL_LEVEL_FIELD
      task_ai_workflow:
        field: $TAPD_TASK_AI_WORKFLOW_FIELD
        accepted_value: 接受/处理
        active_states: [status_4, status_10]
      task_ai_model_level:
        field: $TAPD_TASK_AI_MODEL_LEVEL_FIELD
  lifecycle:
    active_states:
      - status_4
      - status_10
    terminal_states:
      - status_6
      - status_8
    state_phase_map:
      status_4: todo
      status_10: in_progress
      status_5: human_review
      merging: merging
      rework: rework
      status_6: done
      status_8: done
    raw_state_by_route_key:
      planning: status_4
      developing: status_10
      review: status_5
      merging: merging
      rework: rework
      resolved: status_6
    policy_by_route_key:
      planning:
        action: dispatch
      merging:
        action: wait
      rework:
        action: wait
      rejected:
        action: disabled
    workflows_by_type:
      "1154044737001000037": {}
      "1154044737001000148":
        terminal_states: [status_6]
      "1154044737001000150":
        terminal_states: [status_6]
      "1154044737001000151":
        terminal_states: [status_6]
      "1154044737001000153":
        terminal_states: [status_6]
polling:
  interval_ms: 30000
workspace:
  root: $SYMPHONY_WORKSPACE_ROOT
repo:
  path: repo
  base_branch: $SOURCE_REPO_BASE_BRANCH
  remote:
    name: origin
    url: $SOURCE_REPO_URL
  branch:
    work_prefix: $SOURCE_REPO_BRANCH_WORK_PREFIX
  provider:
    kind: git
    options:
      remote_code_search: gitlab
      remote_blob_search_enabled: $GITLAB_REMOTE_BLOB_SEARCH_ENABLED
      local_search_reference: $SOURCE_REPO_LOCAL_REFERENCE
      local_search_default_path: $SOURCE_REPO_LOCAL_SEARCH_PATH
      gitlab_api_base_url: $GITLAB_API_BASE_URL
      gitlab_project_id: $GITLAB_PROJECT_ID
hooks:
  timeout_ms: $SYMPHONY_WORKSPACE_HOOK_TIMEOUT_MS
  after_create: |
    if [ -z "${SOURCE_REPO_URL:-}" ]; then
      echo "SOURCE_REPO_URL is required" >&2
      exit 1
    fi
    task_base_branch="${SYMPHONY_ISSUE_BRANCH_NAME:-${SOURCE_REPO_BASE_BRANCH:-}}"
    repo_materialization_file="${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode"
    repo_materialization_paths_file="${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-paths"
    case "${SYMPHONY_AGENT_REASONING_EFFORT:-medium}" in
      xhigh)
        full_reference="$("${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" validate-reference "${SOURCE_REPO_LOCAL_REFERENCE:-}" "$SOURCE_REPO_URL")"
        if [ -z "$task_base_branch" ]; then
          echo "A target branch is required for complete repository materialization" >&2
          exit 64
        fi
        "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" require-current \
          "$full_reference" "$SOURCE_REPO_URL" "$task_base_branch"
        pull_paths="${SOURCE_REPO_PULL_PATHS:-}"
        if [ -n "$(printf '%s' "$pull_paths" | tr -d '[:space:]')" ]; then
          printf '%s\n' partial-initializing > "$repo_materialization_file"
          printf '%s\n' "$pull_paths" > "$repo_materialization_paths_file"
          "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" materialize \
            "$full_reference" "$SOURCE_REPO_URL" repo "$task_base_branch" "$pull_paths"
          printf '%s\n' partial > "$repo_materialization_file"
        else
          rm -f -- "$repo_materialization_paths_file"
          printf '%s\n' full-initializing > "$repo_materialization_file"
          "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" materialize \
            "$full_reference" "$SOURCE_REPO_URL" repo "$task_base_branch"
          printf '%s\n' full > "$repo_materialization_file"
        fi
        project_subdir="${SOURCE_REPO_PROJECT_SUBDIR:-}"
        if [ -z "$project_subdir" ] || [ "$project_subdir" = "." ]; then
          project_root="$PWD/repo"
        else
          case "$project_subdir" in
            /*|../*|*/../*|*/..) echo "SOURCE_REPO_PROJECT_SUBDIR must be a relative path below repo/" >&2; exit 64 ;;
          esac
          project_root="$PWD/repo/$project_subdir"
        fi
        "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" install-agent-context "$project_root" "$PWD"
        ;;
      *)
        git_object_cache_root="${SYMPHONY_GIT_OBJECT_CACHE_ROOT:-${SYMPHONY_WORKSPACE_ROOT}/.git-object-cache}"
        git_object_cache="$("${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-object-cache" prepare "$SOURCE_REPO_URL" "$git_object_cache_root")"
        if [ -n "$task_base_branch" ]; then
          GIT_LFS_SKIP_SMUDGE=1 "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo" clone "$SOURCE_REPO_URL" repo --depth 1 --filter blob:none --sparse --reference-if-able "$git_object_cache" --branch "$task_base_branch"
        else
          GIT_LFS_SKIP_SMUDGE=1 "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo" clone "$SOURCE_REPO_URL" repo --depth 1 --filter blob:none --sparse --reference-if-able "$git_object_cache"
        fi
        required_pull_paths="${SOURCE_REPO_REQUIRED_PULL_PATHS:-}"
        if [ -n "$(printf '%s' "$required_pull_paths" | tr -d '[:space:]')" ]; then
          IFS=',' read -r -a required_paths <<<"$required_pull_paths"
          git -C repo sparse-checkout set --no-cone -- "${required_paths[@]}"
        fi
        git -C repo sparse-checkout reapply --sparse-index
        printf '%s\n' sparse > "$repo_materialization_file"
        ;;
    esac
  before_run: |
    task_base_branch="${SYMPHONY_ISSUE_BRANCH_NAME:-${SOURCE_REPO_BASE_BRANCH:-}}"
    case "${SYMPHONY_AGENT_REASONING_EFFORT:-medium}" in
      xhigh)
        configured_pull_paths="${SOURCE_REPO_PULL_PATHS:-}"
        if [ -n "$(printf '%s' "$configured_pull_paths" | tr -d '[:space:]')" ]; then
          expected_repo_materialization_mode=partial
        else
          expected_repo_materialization_mode=full
        fi
        ;;
      *) expected_repo_materialization_mode=sparse ;;
    esac
    handoff_recovery=false
    if [ -f .symphony-tapd-workpad.md ] &&
      grep -Eq '^[[:space:]-]*published_head_sha:[[:space:]]*[[:xdigit:]]{40}([[:space:]]|$)' .symphony-tapd-workpad.md &&
      grep -Eq '^[[:space:]-]*suggested_mr_title:[[:space:]]*[^[:space:]]' .symphony-tapd-workpad.md &&
      ! grep -Eq '^[[:space:]-]*suggested_mr_title:[[:space:]]*pending[[:space:]]*$' .symphony-tapd-workpad.md; then
      handoff_recovery=true
      echo "Existing published workpad found; running completion recovery without baseline checkout" >&2
    fi
    repo_materialization_mode="$(cat "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode" 2>/dev/null || printf '%s' missing)"
    if [ "$repo_materialization_mode" = "full-initializing" ] || [ "$repo_materialization_mode" = "partial-initializing" ]; then
      echo "Complete repository materialization did not finish; remove the incomplete workspace and retry" >&2
      exit 75
    fi
    if { [ "$expected_repo_materialization_mode" = "full" ] || [ "$expected_repo_materialization_mode" = "partial" ]; } && [ "$handoff_recovery" != true ]; then
      "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" require-current \
        "${SOURCE_REPO_LOCAL_REFERENCE:-}" "$SOURCE_REPO_URL" "$task_base_branch"
    fi
    if [ "$handoff_recovery" != true ] && [ "$repo_materialization_mode" != "$expected_repo_materialization_mode" ]; then
      if [ "$expected_repo_materialization_mode" != "sparse" ] && [ "$repo_materialization_mode" = "sparse" ]; then
        if [ ! -d repo/.git ] || ! sparse_status="$(git -C repo status --porcelain --untracked-files=all)"; then
          echo "Cannot rematerialize an invalid sparse workspace" >&2
          exit 74
        fi
        if [ -n "$sparse_status" ]; then
          echo "Cannot rematerialize a dirty sparse workspace as xhigh checkout" >&2
          exit 74
        fi
        if [ -n "$(git -C repo rev-list --max-count=1 HEAD --branches --not --remotes=origin)" ]; then
          echo "Cannot rematerialize a sparse workspace with local commits as xhigh checkout" >&2
          exit 74
        fi
        echo "Reasoning effort changed to xhigh; rematerializing the clean sparse workspace from the complete checkout reference" >&2
        full_reference="$("${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" validate-reference "${SOURCE_REPO_LOCAL_REFERENCE:-}" "$SOURCE_REPO_URL")"
        "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" require-current \
          "$full_reference" "$SOURCE_REPO_URL" "$task_base_branch"
        sparse_backup="${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-sparse-before-xhigh"
        if [ -e "$sparse_backup" ]; then
          echo "Sparse workspace backup already exists; inspect it before retrying" >&2
          exit 74
        fi
        mv -- repo "$sparse_backup"
        rm -f -- "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode" \
          "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-paths"
        configured_pull_paths="${SOURCE_REPO_PULL_PATHS:-}"
        if [ -n "$(printf '%s' "$configured_pull_paths" | tr -d '[:space:]')" ]; then
          printf '%s\n' partial-initializing > "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode"
          printf '%s\n' "$configured_pull_paths" > "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-paths"
          "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" materialize \
            "$full_reference" "$SOURCE_REPO_URL" repo "$task_base_branch" "$configured_pull_paths"
          printf '%s\n' partial > "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode"
        else
          printf '%s\n' full-initializing > "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode"
          "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" materialize \
            "$full_reference" "$SOURCE_REPO_URL" repo "$task_base_branch"
          printf '%s\n' full > "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode"
        fi
        repo_materialization_mode="$(cat "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-mode")"
        project_subdir="${SOURCE_REPO_PROJECT_SUBDIR:-}"
        if [ -z "$project_subdir" ] || [ "$project_subdir" = "." ]; then
          project_root="$PWD/repo"
        else
          case "$project_subdir" in
            /*|../*|*/../*|*/..) echo "SOURCE_REPO_PROJECT_SUBDIR must be a relative path below repo/" >&2; exit 64 ;;
          esac
          project_root="$PWD/repo/$project_subdir"
        fi
        "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" install-agent-context "$project_root" "$PWD"
      else
        if [ "$expected_repo_materialization_mode" != "sparse" ] && [ "$repo_materialization_mode" = "missing" ]; then
          echo "xhigh workspace was not materialized from the complete checkout reference. Remove this workspace and retry." >&2
        else
          echo "Existing workspace repository materialization does not match the current reasoning effort" >&2
        fi
        exit 74
      fi
    fi
    if [ "$handoff_recovery" != true ] && [ "$repo_materialization_mode" = "partial" ]; then
      configured_pull_paths="${SOURCE_REPO_PULL_PATHS:-}"
      materialized_pull_paths="$(cat "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/repo-materialization-paths" 2>/dev/null || true)"
      if [ "$materialized_pull_paths" != "$configured_pull_paths" ]; then
        echo "Existing partial repository materialization does not match SOURCE_REPO_PULL_PATHS. Remove this workspace through the normal cleanup path and retry." >&2
        exit 74
      fi
    fi
    if [ "$handoff_recovery" = true ]; then
      :
    elif [ -n "$task_base_branch" ] && [ -d repo/.git ]; then
      if [ "$repo_materialization_mode" = "full" ] || [ "$repo_materialization_mode" = "partial" ]; then
        "${SYMPHONY_WORKSPACE_AUTOMATION_DIR}/bin/repo-full-checkout" refresh-task-ref \
          "${SOURCE_REPO_LOCAL_REFERENCE:-}" "$SOURCE_REPO_URL" repo "$task_base_branch"
      else
        local_base_sha="$(git -C repo rev-parse "refs/remotes/origin/$task_base_branch" 2>/dev/null || true)"
        remote_base_sha="$(GIT_TERMINAL_PROMPT=0 git -C repo ls-remote --exit-code origin "refs/heads/$task_base_branch" | awk 'NR == 1 {print $1}')"
        if [ -z "$remote_base_sha" ]; then
          echo "Unable to resolve origin/$task_base_branch" >&2
          exit 1
        fi
        if [ "$local_base_sha" != "$remote_base_sha" ]; then
          GIT_LFS_SKIP_SMUDGE=1 GIT_TERMINAL_PROMPT=0 git -C repo fetch --no-tags --depth 1 --filter=blob:none origin "+$task_base_branch:refs/remotes/origin/$task_base_branch"
        fi
      fi
    fi
  before_remove: |
    # Optional target-repository cleanup belongs here.
agent:
  execution:
    max_concurrent_agents: 3
    max_turns: 20
    max_retry_attempts: $SYMPHONY_MAX_RETRY_ATTEMPTS
agent_provider:
  kind: codex
  options:
    command: codex --config shell_environment_policy.inherit=all --config 'shell_environment_policy.exclude=["GITLAB_API_TOKEN"]' --config model_reasoning_effort=medium --config 'project_root_markers=[]' --model gpt-5.3-codex app-server
    approval_policy: never
    read_timeout_ms: 30000
    thread_sandbox: danger-full-access
    turn_sandbox_policy:
      type: dangerFullAccess
---

You are working on a TAPD {% if issue.entity_type == "bug" %}Bug{% else %}story{% endif %} `{{ issue.identifier }}` in a Git-only delivery workflow.

<!-- symphony-include: _partials/runtime/retry_continuation_context.md -->

Story context:
Identifier: {{ issue.identifier }}
Title: {{ issue.title }}
Current status: {{ issue.state }}
Entity type: {% if issue.entity_type %}{{ issue.entity_type }}{% else %}story{% endif %}
Workitem type: {% if issue.workitem_type_id %}{{ issue.workitem_type_id }}{% else %}unknown{% endif %}
AI特殊工作流: {{ issue.custom_fields.ai_special_workflow }}
AI模型等级: {{ issue.custom_fields.ai_model_level }}
Labels: {{ issue.labels }}
URL: {{ issue.url }}

Current workflow contract:
- profile: `{{ workflow.profile.kind }}` v{{ workflow.profile.version }}
- current route: {% if workflow.route.key %}`{{ workflow.route.key }}`{% else %}`unresolved`{% endif %}; action `{{ workflow.route.action }}`; gate `{{ workflow.gate.status }}/{{ workflow.gate.gate }}`
- gate reason: {{ workflow.gate.reason }}
- review handoff raw state: `{{ issue.workflow.raw_state_by_route_key.review }}`
- {% if issue.entity_type == "bug" %}Bug{% else %}Story{% endif %} development base: {% if issue.branch_name %}`{{ issue.branch_name }}` (from the TAPD `代码分支` field){% else %}`{{ repo.base_branch }}` (default because the work item has no `代码分支` field){% endif %}
- final integration branch: `{{ repo.base_branch }}` (human-owned after acceptance)

Description:
{% if issue.description %}
{{ issue.description }}
{% else %}
No description provided.
{% endif %}

Instructions:

1. This is an unattended session. Follow the resolved route policy and stop for
   a true blocker instead of asking for interactive setup.
2. The automation boundary ends after a working-branch push, remote SHA
   verification, TAPD workpad handoff, and changing `AI特殊工作流` to `AI已解决`.
   Base the working branch on the work item development base above. Treat that
   explicit work item branch as authoritative for implementation; it is not a
   conflict with the final integration branch.
3. The only allowed hosting API action is the inventory-listed, read-only
   `repo_remote_search` tool. Do not call GitLab directly or create, update,
   review, approve, check, land, close, or merge a change proposal.
4. Work only in `repo/`. The sole normal workspace-root artifact you may update
   is `.symphony-tapd-workpad.md`.
5. Final output must report completed actions and blockers only.
   Completion includes typed-tool read-back (`read the Bug back` or the Story equivalent).

## TAPD Access And Tools

<!-- symphony-include: _partials/tracker/tapd_git_only_access_and_tools.md -->

## TAPD Workpad Contract

<!-- symphony-include: _partials/tracker/tapd_git_only_workpad_contract.md -->

## Git-Only Execution Lifecycle

<!-- symphony-include: _partials/tracker/tapd_git_only_execution_lifecycle.md -->
