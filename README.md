# Oddbit workflows

Shared GitHub Actions workflows for Oddbit's projects. Today: the Claude agent that triages
issues, builds accepted ones, answers feedback on its pull requests and reviews pull requests.

The workflows and their scripts live here once. A project holds a thin caller file per
workflow (the triggers, the permissions, one `uses:` line), its own prompts, and two small
composite actions that say how the project is installed and started.

| Workflow | What it does | Caller's triggers |
|---|---|---|
| `triage.yml` | Says whether an agent could build an issue as written, until it is `ready` | `issues` [opened, edited, reopened, labeled], `issue_comment` [created], `schedule`, `workflow_dispatch` (`issue`, `sweep`) |
| `queue.yml` | Picks the next `accepted` and `ready` issue and builds it in a pull request | `schedule`, `workflow_dispatch` |
| `kick.yml` | Starts the queue when an issue became eligible or an agent PR closed | `issues` [labeled, unlabeled], `pull_request` [closed] |
| `done.yml` | Takes `in-progress` off an issue when it closes | `issues` [closed] |
| `feedback.yml` | Answers reviews, comments and failed CI on the agent's own pull requests | `pull_request_review` [submitted], `issue_comment` [created], `workflow_run` [completed] of the project's CI, `workflow_dispatch` (`pr`) |
| `review.yml` | Reviews a pull request in code and in the browser | `pull_request` [opened, ready_for_review, labeled], `workflow_dispatch` (`pr`) |

Each workflow file starts with a comment that explains it in full.

## What a project holds

```
.github/workflows/agent-triage.yml     callers. The file names matter: the workflows start
.github/workflows/agent-queue.yml      each other by these names.
.github/workflows/agent-kick.yml
.github/workflows/agent-done.yml
.github/workflows/agent-feedback.yml
.github/workflows/agent-review.yml
.github/agent/triage-prompt.md         the prompts, read from main
.github/agent/implement-prompt.md
.github/agent/feedback-prompt.md
.github/agent/review-prompt.md
.github/agent/setup/action.yml         composite action: install, and whatever the tests need
.github/agent/site/action.yml          composite action: install, build and start the app.
                                       Output `site`: "running at <url>" or "not running (<why>)"
```

Copy the callers and the two actions from `oddbit/cuti` or `oddbit/oddbit-website` and adjust.

## Inputs

| Input | Workflows | |
|---|---|---|
| `tools` | queue, feedback, review | Required. The project's commands Claude may run, as one `--allowedTools` list: `"Bash(yarn lint),Bash(yarn build)"`. Git and gh commands are added by the workflow. |
| `settings` | queue, feedback | Claude Code settings as JSON, for the env a build needs. |
| `timeout-minutes` | review | Default 40. |
| `default-assignee` | triage, queue | Who is asked or takes over when an issue has no person on it. Default `DennisAlund`. |

Callers pass `secrets: inherit`.

## Secrets and variables

| Name | Kind | |
|---|---|---|
| `CLAUDE_CODE_OAUTH_TOKEN` | secret | Claude's sign-in. |
| `ATTACHMENTS_TOKEN` | secret | A classic personal access token with the `repo` scope, from an account that can read the project. GitHub serves a private repository's file attachments (a ZIP or HTML attached to a comment) only to a person's token, never to a workflow's. Without it screenshots still arrive and attached files are skipped with a warning. |
| `MAX_AGENT_PRS` | variable | How many agent pull requests may be open. Default 4. |
| `TRIAGE_NUDGE_DAYS` | variable | Days before triage reminds about unanswered questions. Default 7. |

Both secrets are organisation secrets with the visibility "selected repositories". Add a new
project to both.

## Labels a project needs

`accepted`, `ready`, `needs-info`, `needs-decision`, `blocked`, `no-agent`, `in-progress`,
`priority`, `triage-pending`, `claude-pr`, `feedback-pending`, `ci-fix-1`, `ci-fix-2`,
`ci-fix-stopped`, `review`, `no-review`.

## When the review runs

Not on every push: a review takes about four runner minutes. It runs when

- a pull request is opened and is not a draft,
- a draft is marked ready,
- someone adds the label `review` (the workflow takes it off again, so it can be added again),
- the queue finished a pull request: it marks it ready and starts the review itself.

## Superpowers skills

Every Claude run installs the `superpowers` plugin from `claude-plugins-official`. The runs
are headless, so each workflow's prompt names the skills it uses and rules out the rest:

| Workflow | Skills |
|---|---|
| triage | `brainstorming`, only for how it finds what a request leaves open. Its questions go into the triage comment; nothing is asked interactively. |
| queue | `test-driven-development`, `systematic-debugging`, `verification-before-completion` |
| feedback | `receiving-code-review`, `systematic-debugging`, `verification-before-completion` |
| review | `requesting-code-review`: one reviewer subagent with the skill's code-reviewer template, whose findings Claude checks before they go into the review |

The project's prompt wins where it and a skill disagree.

## Versions

Callers use `@v1`. The tag `v1` moves with every compatible change:

```sh
git tag -f v1 && git push -f origin v1
```

The workflows use their own scripts as `oddbit/workflows/scripts@v1`, so a change to a script
reaches the projects when the tag moves. A change that breaks callers gets `v2`.

This repository is private. Settings, Actions, General, Access is set to "Accessible from
repositories in the oddbit organization".

## Attribution

`oddbit/workflows` is developed and maintained by **[Oddbit](https://oddbit.id)**.

- Source repository: [github.com/oddbit/workflows](https://github.com/oddbit/workflows)
- License: [Apache License 2.0](LICENSE)
- Attribution notices: [NOTICE](NOTICE)
- Name and logo usage: [Trademark Policy](TRADEMARK_POLICY.md)

If you fork or reuse these workflows, keep the `LICENSE` and `NOTICE` files and the copyright
line at the top of each file, and say that your version is derived from this one.
