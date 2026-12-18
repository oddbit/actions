# Oddbit actions

Shared GitHub Actions workflows for Oddbit's projects. Today: the Claude agent that triages
issues, builds accepted ones, answers feedback on its pull requests and reviews pull requests.

The workflows and their scripts live here once. A project holds a thin caller file per
workflow (the triggers, the permissions, one `uses:` line), its own prompts, and two small
composite actions that say how the project is installed and started.

| Workflow | What it does | Caller's triggers |
|---|---|---|
| `triage.yml` | Says whether an agent could build an issue as written, until it is `ready` | `issues` [opened, edited, reopened, labeled], `issue_comment` [created], `schedule`, `workflow_dispatch` (`issue`, `sweep`) |
| `queue.yml` | Picks the next `accepted` and `ready` issue and builds it in a pull request. Starts feedback on agent PRs with a merge conflict | `schedule`, `workflow_dispatch` |
| `kick.yml` | Starts the queue when an issue became eligible, an agent PR closed or any PR was merged | `issues` [labeled, unlabeled], `pull_request` [closed] |
| `done.yml` | Takes `in-progress` off an issue when it closes | `issues` [closed] |
| `feedback.yml` | Answers reviews, comments, failed CI and merge conflicts on the agent's own pull requests | `pull_request_review` [submitted], `issue_comment` [created], `workflow_run` [completed] of the project's CI, `workflow_dispatch` (`pr`) |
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

Copy the callers from [`examples/workflows`](examples/workflows) and the two actions from
[`examples/agent`](examples/agent), and adjust them. The prompts are the project's own: they
say what the project is, what its rules are and what done means.

## Inputs

| Input | Workflows | |
|---|---|---|
| `tools` | queue, feedback, review | Required. The project's commands Claude may run, as one `--allowedTools` list: `"Bash(yarn lint),Bash(yarn build)"`. Git and gh commands are added by the workflow. |
| `default-assignee` | triage, queue | Required. Login of who is asked, or takes over, when an issue has no person on it. |
| `base-branch` | triage, queue | The branch work goes to, where that is not the default branch. See below. |
| `settings` | queue, feedback | Claude Code settings as JSON, for the env a build needs. |
| `timeout-minutes` | review | Default 40. |
| `public` | triage, feedback | For a public repository. See below. Default false. |
| `close-duplicates` | triage | Allows the verdict `duplicate <number>`. See below. Default false. |
| `close-non-issues` | triage | Allows the verdict `not-an-issue`. See below. Default false. |

Callers pass `secrets: inherit`.

## Secrets and variables

| Name | Kind | |
|---|---|---|
| `CLAUDE_CODE_OAUTH_TOKEN` | secret | Claude's sign-in. |
| `ATTACHMENTS_TOKEN` | secret | A classic personal access token with the `repo` scope, from an account that can read the project. GitHub serves a private repository's file attachments (a ZIP or HTML attached to a comment) only to a person's token, never to a workflow's. Without it screenshots still arrive and attached files are skipped with a warning. A file is fetched only when the repository's owner, a member or a collaborator attached it; from anyone else only images are taken. |
| `MAX_AGENT_PRS` | variable | How many agent pull requests may be open. Default 4. |
| `TRIAGE_NUDGE_DAYS` | variable | Days before triage reminds about unanswered questions. Default 7. |
| `TRIAGE_MAX_PER_DAY` | variable | Triage runs a day that issues and comments may start. Default 30 with `public`, otherwise no limit. |

Set both as organisation secrets, so a new project needs no secret of its own.

## Labels

A project sets no label up. Each of the workflows first makes the labels that are missing in
the repository it runs in (`scripts/labels.sh`), and leaves the ones that exist as they are.

People put these on by hand: `accepted`, `blocked`, `no-agent`, `priority`, `review` and
`no-review`. The workflows set the rest: `ready`, `needs-info`, `needs-decision`,
`in-progress`, `triage-pending`, `claude-pr`, `feedback-pending`, `feedback-resuming`,
`ci-fix-1`, `ci-fix-2`, `ci-fix-stopped`, `merge-conflict`, `triage-failed`, `review-failed`,
`feedback-failed`, `not-an-issue` and `duplicate`.

## A staging branch

Where pull requests go to a staging branch (`development`) and the default branch (`main`) is
production, pass `base-branch: development` to triage and queue. Claude then reads the code
from it, starts from it, and opens its pull requests against it. Feedback and review follow
the pull request's own base branch. The prompts and the two actions are read from that branch.

The six caller files must still be on the default branch: GitHub starts a workflow for an
issue, a comment or a schedule only from there.

GitHub closes an issue, and links it to its pull request, only when the pull request reaches
the default branch. So an issue built on a staging branch stays open and `in-progress` until
it is released or someone closes it, and the workflows read the issue from `Closes #N` in the
pull request's text.

## Public repositories

In a public repository anyone can open an issue and comment, so two workflows take a switch.

**Triage, `public: true`.** Triage runs for every new issue and comment, whoever wrote it.
Claude then works with the workflow's own token, and can only read the repository and
GitHub and write its two result files: the labels, the comment and the closing are done by
plain shell afterwards. Once `TRIAGE_MAX_PER_DAY` runs were made in a day, issues and
comments start no more; the daily sweep takes what was left.

**Triage, `close-non-issues: true`.** Adds the verdict `not-an-issue`, for a report that is
not a defect or a task: it works as intended, or it is a mistake in use. The triage comment
explains why, politely and concretely, and the issue is closed as not planned with the label
`not-an-issue`. Reopening the issue has it triaged again. The project's triage prompt says
when the verdict applies; without the input the verdict is refused.

**Triage, `close-duplicates: true`.** Adds the verdict `duplicate <number>`, for a report
that another issue already covers, open or closed. The issue gets the label `duplicate` and a
comment that says what the two have in common and links the original, and is closed as a
duplicate. The number is checked before anything is closed: it must be another issue of the
same repository. It works in a private repository too. The project's triage prompt says when
two reports are the same.

**Feedback, `public: true`.** Only a review or comment by the owner, a member or a
collaborator starts Claude on its pull request.

Nothing is built without a person: the queue takes an issue only when it has the label
`accepted`, and only people with triage access can set labels. The review skips pull
requests from forks.

## When a run fails

A run that fails says so where people wait for it, and is not started over and over.

- **Triage and review** try once more within the same run when Claude ended without a verdict
  or a review. Not after a usage limit, which has its own way back. Each try has a time limit
  of its own (8 minutes in triage, 15 in review), so a try that hangs counts as failed.
- **If the run still failed**, or failed anywhere else, the issue or pull request gets a comment
  with the run and the label `triage-failed`, `review-failed` or `feedback-failed`. From
  then on a person starts it again: a comment or an edit on the issue for triage, the label
  `review` for a review, a reply on the pull request for feedback. The daily triage sweep
  leaves an issue with `triage-failed` alone.
- **Feedback** is not repeated by itself: it may have pushed or answered before it failed.
- **A cause outside the issue** (an expired token, an outage) marks every issue it hit. Once
  it is fixed, a triage sweep of `all` from the Actions tab takes them again.
- **The next run that works** takes the label off.

The run's summary shows the last thing Claude said, which is where a run that ended without
its result says why.

## Merge conflicts

When a pull request is merged, the queue looks for agent pull requests that now conflict with
their base branch, and starts feedback on each. It looks on every other run too, so one that
was in conflict from the start is also found. A queue run waits for the build that is busy.
After a usage limit, the queue hands all postponed pull requests back to feedback at once.

| Conflict | What happens |
|---|---|
| Trivial: both sides only add something and clearly do not contradict each other, or a lockfile | Claude merges the base branch, runs the checks, pushes, and comments on how it resolved each file. |
| Anything else, or any doubt | Claude pushes nothing. It explains the conflict on the pull request, suggests a resolution and mentions the assignees. |

One conflict of the second kind makes the whole pull request wait. Reply "go ahead", or say
what should be different, and Claude does the merge that way. A comment, a review or a reply
on a line all count; in a public repository only from an owner, a member or a collaborator.
Until someone writes after Claude's explanation, Claude is not started on that conflict again.
The label `merge-conflict` shows that a conflict is not resolved, and comes off by itself.

A lockfile is regenerated, never edited, so that needs the project's command in feedback's
`tools`, for example `Bash(pnpm install --lockfile-only)`. Without it a person decides.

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

Callers use `@main`, and so do the workflows for their own scripts
(`oddbit/actions/scripts@main`). A change pushed to `main` is live in every project at its next
run, so test a risky change on a branch first: point one project's caller at the branch.

## Attribution

`oddbit/actions` is developed and maintained by **[Oddbit](https://oddbit.id)**.

- Source repository: [github.com/oddbit/actions](https://github.com/oddbit/actions)
- License: [Apache License 2.0](LICENSE)
- Attribution notices: [NOTICE](NOTICE)
- Name and logo usage: [Trademark Policy](TRADEMARK_POLICY.md)

If you fork or reuse these workflows, keep the `LICENSE` and `NOTICE` files and the copyright
line at the top of each file, and say that your version is derived from this one.
