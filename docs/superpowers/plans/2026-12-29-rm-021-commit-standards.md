# RM-021 — Commit standards and enforcement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Require one explicit consumer-impact declaration on every new commit, with identical local and automated push decisions.

**Architecture:** A read-only Bash validator checks original message structure and reconciles it with Git's trailer parser. Pre-commit passes the proposed file; a push driver walks the event's commit graph and passes each stored message to the same validator. The existing `source` job runs the driver independently of file-check success.

**Tech Stack:** Bash, Git, pre-commit, BATS, jq, GitHub Actions, Make.

**Spec:** [Approved RM-021 design at `06522ed`](../specs/2026-12-29-rm-021-commit-standards-design.md). Read it and this plan before execution. Await separate owner approval of this plan.

## Global Constraints

- Phase 1 only. No version arithmetic, tags, registry or image changes, later projects or history rewrites.
- Last exempt commit **B** is `8decb626a8cf06bd7b9b1b84159ac0bc262ae687` and its ancestors are exempt. All later commits, including plans, need Conventional Commits 1.0.0 and exactly one `Release-Bump: patch`, `Release-Bump: minor` or `Release-Bump: major` in the final trailer block, separated from preceding text by a blank line.
- Assess the base and both OpenCode images together. No inferred values. Suggested commits below are internal maintenance; reassess if their scope changes.
- Push-scoped only. Preserve the intentional `main` dispatch override, read-only PR and other dispatch behavior, and every existing publication safeguard.
- Follow `AGENTS.md`: demonstrate failures first, BATS with offline disposable Git repositories, no repository-authored Python. Use existing suites; any new suite requires `tests/run-source-tests.sh` and `tests/test-source-runner-support.bats` coverage.
- No branches, pushes, publication or downstream edits without separate authority. Work in the approved checkout. Never bypass its hooks. Stage only task paths; inspect `git diff --cached --check` and `git diff --cached --stat` before each commit. Stop if unrelated changes would be included.

## Review Focus

1. Repository, user and inherited `trailer.separators` overrides must not change a verdict (Task 1).
2. Editor comments, quoted examples and a literal `#` inside a footer must not hide or manufacture a declaration (Tasks 1–2).
3. A legacy `commit-msg` hook must still run exactly once after two starts in a path with spaces (Task 2).
4. Partial output followed by a failing Git walk must fail the range, even if the emitted commit is valid (Task 3).
5. A push with both broken files and a bad middle message must expose both errors and block promotion (Task 4).

---

## File map and execution conventions

| Paths | Responsibility |
| --- | --- |
| `scripts/validate-commit-message.sh` (new) | Sole message policy, parsing and diagnostics |
| `.pre-commit-config.yaml` | Install both hook types; separate stages |
| `scripts/ci/validate-push.sh` (new) | Validate inputs and history, enumerate and read commits |
| `.github/workflows/image-build.yaml` | Source checkout depth and guarded push step |
| `tests/test-validation-hooks-support.bats` | Parser examples, installed hook, parity, graph and combined failures |
| `tests/test_helper/commit-hooks.bash` (new), `tests/test-container-startup-support.bats` | Shared offline config extraction and repeat installation |
| `tests/test_helper/native-workflow.jq`, `tests/test-native-ci-support.bats` | Exact workflow contract and negative mutations |
| `AGENTS.md`, `CONTRIBUTING.md`, `docs/wiki/` paths below | Author guidance, operations, verification and delivery evidence |

Use the focused commands below from the repository root. BATS snippets specify assertion contracts; define the named fixture helpers in the indicated suites. Record the failing assertion and exit status before changing behavior. A missing dependency or broken fixture is not the expected failure. Every green run requires exit 0 and no failing cases.

### Task 1: Validate a single proposed or stored message

**Files:** Create `scripts/validate-commit-message.sh`; test in `tests/test-validation-hooks-support.bats`.

**Interfaces:** `bash scripts/validate-commit-message.sh FILE [SHA]` → 0 valid, 1 policy rejection, 2 usage/read/parser failure. `SHA` only labels diagnostics. Test helper `check_message TEXT EXPECTED_STATUS [REASON]` writes exact bytes outside the fixture repository, calls the script with a known full fixture SHA, checks status, reason, SHA and byte preservation. For policy failures require a labeled complete compliant example and consumer guidance.

- [ ] **1. Pin structure and diagnostic precedence.** Start with a real Git probe: compare `git interpret-trailers --parse` for the spec's spaced breaking and `Refs #123` cases with/without sign-off and their adapted equivalents. Record raw results without requiring future Git to reproduce 2.43.0's omissions. Add these BATS assertions:

```bash
@test "only one original final declaration counts" {
    check_message $'docs: edit\n\nRelease-Bump: patch\n' 0
    check_message $'feat: internal\n\nRefs #123\nRelease-Bump: patch\nRefs: #456\n' 0
    check_message $'docs: edit\n\nRelease-Bump: \nRelease-Bump: BAD\n' 1 'duplicate'
    check_message $'docs: edit\n\nRelease-Bump #patch\nRelease-Bump: patch\n' 1 'duplicate'
    check_message $'docs: edit\n\nRelease-Bump: patch\n\nMore prose\n' 1 'misplaced'
    check_message $'docs: edit\n\n> Release-Bump: patch\n' 1 'missing'
}
```

- [ ] **2. Add focused configuration probes and the remaining shared corpus.** Give each BATS case its own disposable repository. Initialize `parser_env=()` in `setup`. For the probes and `check_message`'s validator invocation, use `in_fixture "$env_bin" "${parser_env[@]}" COMMAND ...`, resolving `env_bin=$(fixture_tool_path env)` before entering the restricted `PATH`. This applies the test settings **after** `in_fixture` clears the environment and sets `GIT_CONFIG_GLOBAL=/dev/null`. Keep the fixture's private `HOME`, disabled system config and offline restrictions.

  In each case, confirm the raw parser's baseline, activate just that case's override and repeat from the fixture repository. Use the same environment for raw Git and the validator; only the validator should isolate its parser.

```bash
check_raw_parser() {
    run in_fixture "$env_bin" "${parser_env[@]}" git interpret-trailers --parse <<< "$1"
    assert_success
    assert_output "$2"
}
check_parser_baseline() {
    valid=$'docs: edit\n\nRelease-Bump: patch\n'
    invalid=$'docs: edit\n\nRelease-Bump=patch\n'
    check_raw_parser "$valid" 'Release-Bump: patch'
    check_raw_parser "$invalid" ''
}
check_parser_isolation() {
    check_raw_parser "$valid" ''
    check_raw_parser "$invalid" 'Release-Bump= patch'
    check_message "$valid" 0
    check_message "$invalid" 1
}

@test "repository trailer settings cannot change message decisions" {
    check_parser_baseline
    in_fixture git config --local trailer.separators '='
    check_parser_isolation
}
@test "user trailer settings cannot change message decisions" {
    check_parser_baseline
    in_fixture git config --file "$fixture/global.gitconfig" trailer.separators '='
    parser_env=(GIT_CONFIG_GLOBAL="$fixture/global.gitconfig")
    check_parser_isolation
}
@test "injected trailer settings cannot change message decisions" {
    check_parser_baseline
    parser_env=(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=trailer.separators GIT_CONFIG_VALUE_0='=')
    check_parser_isolation
}
```

  Never read or write the developer's Git configuration. Run `message_cases check_message` once in a separate clean case. Define `message_cases CALLBACK` to invoke `CALLBACK TEXT STATUS [REASON]` for each example, including Step 1's cases. Reuse the table unchanged for Tasks 2–3; keep the configuration probes limited to the two messages above.

  - Accept all three spec examples, `major` without a marker, punctuation `!` in descriptions, a body, indented unrelated continuations, `Refs #123` before/after the bump with/without sign-off, repeated reference tokens with both separators, and trailing editor comments.
  - Reject invalid subjects, absent blank lines, body-only, quoted, indented and fenced substitutes, extra standalone declarations in earlier paragraphs, folded values, empty, unknown, wrong-case key/value, malformed spacing/separators, extra text, identical and conflicting duplicates. Test `Release-Bump #patch` alone. Pair `release-bump #patch` with a valid declaration and require `duplicate` before syntax errors.
  - For `feat!:`, `feat(image)!:`, `BREAKING CHANGE:` and `BREAKING-CHANGE:` require `major` success and both lower values to fail with `Release-Bump: major` in the example. Vary footer order with references and sign-offs, include separate breaking paragraphs, and accept `patch` when markers occur only in quotes, fences or ordinary prose.
  - Assert `assert_failure 2` on missing file and a failing parser stub; verify a message containing `::error::untrusted` is never echoed. Run without SHA too: same decision, no invented identifier.

- [ ] **3. Run red:** `bash tests/run-bats.sh tests/test-validation-hooks-support.bats`. Record the missing validator and the raw Git omissions. Confirm all three overrides change raw Git's output. Before adding parser isolation in Step 5, show the valid message fails with each override active. As each rule is introduced, confirm its negative case fails for the intended reason before implementing that rule.
- [ ] **4. Implement the validator.** In Bash, read the original lines without word splitting or trimming values. Ignore normal column-one `#` editor comments and trailing blank lines consistently; preserve embedded hashes. Track fenced and quoted examples. Validate `type(scope)!: description` with optional nonempty scope and optional bang, no type allowlist. Find the final paragraph and collect original headers, continuations, misplaced declarations and breaking indicators across paragraphs. Count all bump candidates case-insensitively before individual syntax/value errors; apply exact case and separator checks to the single raw line. Follow the spec's error precedence and correction examples.
- [ ] **5. Reconcile Git parsing.** Feed a neutral subject, blank line and private adapted block to `git interpret-trailers --parse`. Map only unrelated `Token #value` to `Token: #value` and exact `BREAKING CHANGE:` to `BREAKING-CHANGE:`. Compare header sequence including repetitions and reject loss or folded bumps. Run Git outside the repository with a discovery ceiling, cleared Git selectors/config injection and disabled global/system config. Check subprocess status separately from output. Use private temporary storage with cleanup on exit. Never modify `FILE`.
- [ ] **6. Run green:** repeat Step 3's focused command and run `bash -n scripts/validate-commit-message.sh`. Expect all cases green and no syntax diagnostics. Each override must still change raw Git's output while the validator accepts the colon-space form and rejects the equals form.
- [ ] **7. Commit:**

```bash
git add -- scripts/validate-commit-message.sh tests/test-validation-hooks-support.bats
git commit -m "feat(validation): check explicit release impact in commit messages" -m "Release-Bump: patch"
```

### Task 2: Install and exercise both local stages

**Files:** Modify `.pre-commit-config.yaml`, `tests/test-validation-hooks-support.bats`, `tests/test-container-startup-support.bats`; create `tests/test_helper/commit-hooks.bash`.

**Interfaces:** `copy_local_hooks ROOT DEST` copies production installation/stage defaults, the local system hooks and Task 1 script into `DEST`, excluding all remote repositories. `check_hook TEXT STATUS [REASON]` consumes Task 1's corpus using real Git. Both fixtures retain their own `in_fixture` signatures.

- [ ] **1. Expose today's missing hook.** Before changing config, replace `copy_source_hook` with the shared offline extraction. Initially tolerate the current single local hook so the red test reaches installation. Retain the `env -i` isolation and add only commands required by validator and hooks to both restricted paths. Record the exact incoming file with a fixture `prepare-commit-msg` copy before `commit-msg`. Use `git commit --allow-empty --cleanup=verbatim -F` for exact messages. Check every rejection against the captured bytes and original HEAD; verify the expected validator diagnostic to exclude unrelated failures.

```bash
@test "installed hook enforces the message corpus without editing it" {
    [[ -x .git/hooks/pre-commit && -x .git/hooks/commit-msg ]]
    message_cases check_hook
}
@test "docs-only commits still need an explicit declaration" {
    mkdir -p docs
    touch docs/example.md
    in_fixture git add -- docs/example.md
    check_hook $'docs: edit\n' 1 missing
    check_hook $'docs: edit\n\nRelease-Bump: patch\n' 0
    [[ ! -e "$fixture/make-calls" ]]
}
```

- [ ] **2. Extend the startup case.** Use the shared extraction in `install_fixture_files`; keep its recording `fixture-check` appended to the local list. Commit only docs in the startup probe so `source-tests` cannot recurse; stage the fixture configuration in a baseline before installation. Distinguish legacy hooks by name. After two successful starts and a compliant commit assert:

```bash
[[ -x "$repo/.git/hooks/pre-commit" && -x "$repo/.git/hooks/commit-msg" ]]
run sort -- "$fixture/hooks"
assert_output $'installed\nlegacy-commit-msg\nlegacy-pre-commit'
```

  Then reject an incomplete message and compare tip and message bytes. Extend parser/setup failure, parent checkout, inherited Git selectors and conflicting `core.hooksPath` assertions to both hook names. Preserve prior file bytes, permissions and expected Make stage arguments.
- [ ] **3. Run red:** `bash tests/run-bats.sh tests/test-validation-hooks-support.bats tests/test-container-startup-support.bats`. Expect absent `commit-msg` or an accepted invalid docs commit.
- [ ] **4. Configure pre-commit.** Set `default_install_hook_types: [pre-commit, commit-msg]` and `default_stages: [pre-commit]`. Add local `id: commit-message`, `name: commit-message`, `language: system`, `entry: bash scripts/validate-commit-message.sh`, `stages: [commit-msg]`, `always_run: true`, default filename passing and no file filters. Keep `^docs/` only on `source-tests`. Inspect pinned manifests; constrain individual file hooks to `[pre-commit]` if needed. Leave Make's install commands and migration mode intact.
- [ ] **5. Tighten fixtures.** Require exactly `source-tests` and `commit-message` as local system hooks before fixture additions. Make existing post-install success and file-failure commit messages compliant so they still isolate staged-file behavior. Retain symlink, gitlink, mixed, missing-tool and unstaged-repair checks. In the all-files fixture assert `assert_one_source_call` and `refute_output --partial 'commit-message'` using a stable hook display name; assert file hooks do not execute at message stage. Exercise a normal editor cleanup commit as well as verbatim input.
- [ ] **6. Run green:** repeat Step 3, then `pre-commit validate-config` and `pre-commit install --install-hooks` in the intended checkout after verifying its root and hook path. Expect both installed stages, no overwrites. Do not invoke `make pre-commit` for verification: it updates pins.
- [ ] **7. Commit:**

```bash
git add -- .pre-commit-config.yaml tests/test_helper/commit-hooks.bash tests/test-validation-hooks-support.bats tests/test-container-startup-support.bats
git commit -m "feat(hooks): enforce release declarations at commit-msg" -m "Release-Bump: patch"
```

### Task 3: Validate the complete introduced graph with local parity

**Files:** Create `scripts/ci/validate-push.sh`; extend `tests/test-validation-hooks-support.bats`.

**Interfaces:** `bash scripts/ci/validate-push.sh BEFORE AFTER [CREATED]` from the checkout root. Two arguments mean ordinary push; an explicit third argument must be `true` or `false`. Exit 0 for a valid range, 1 for invalid messages, 2 for input/history/tool errors. Calls Task 1 with the full SHA. In BATS `run_range BEFORE AFTER [CREATED]` captures this command with `run in_fixture`; `check_range TEXT STATUS [REASON]` applies Task 1's corpus to single-commit pushes.

- [ ] **1. Build disposable histories.** Insert an empty historical root before the fixture's existing baseline, both without trailers and before installation. Pin that baseline as B in a test-only driver copy by replacing the one literal production assignment; assert exactly one substitution. No production boundary override. Use real installed hooks for valid commits and deliberate `--no-verify` only inside disposable fixtures for rejected examples. Store exact messages with verbatim cleanup. For parity, compare `check_hook` and `check_range` against the same corpus, including reason and SHA on CI failure. Compare each stored message from `git cat-file commit` after its header separator with the input using `cmp`. Create divergent side commits with `git commit-tree` and merge by SHA with `git merge --no-ff`; exercise rejection and completion of a pending merge. No project refs change.

```bash
@test "range matches installed message decisions" {
    message_cases check_range
}
@test "invalid middle blocks its push but not a compliant follow-up" {
    make_mixed_push
    run_range "$before" "$tip" false
    assert_failure 1
    assert_output --partial "$bad"
    check_range $'docs: record correction\n\nRelease-Bump: patch\n' 0
}
```

  `make_mixed_push` creates a valid commit, a bypassed missing-bump commit and a valid tip; exports shell variables `before`, `bad`, `tip` as full SHAs for Tasks 3–4. Include two bad commits in another push and assert both identifiers. Ensure a bypassed merge with a bad declaration fails even with valid parents, and a valid merge cannot mask an invalid side commit.
- [ ] **2. Cover history and input failures.** Assert `assert_success` for valid batches, a mixed old/new push with `before` the parent of B, valid merges and true creation with 40 zeroes. Require failure for the first invalid child of B. Assert `assert_failure 2` for omitted/empty or abbreviated IDs, noncommits, missing objects, zero `after`, inconsistent creation flags, wrong HEAD, unreachable B and a shallow fixture. Use a delegating Git shim to emit a valid SHA then exit nonzero from `rev-list`, and separately fail a commit read. Assert an actionable history error and no temporary leftovers.
- [ ] **3. Run red:** `bash tests/run-bats.sh tests/test-validation-hooks-support.bats`. Expect missing range driver, then demonstrate that a tip-only walk would miss the bypassed SHA using the fixture's valid tip.
- [ ] **4. Implement the range driver.** Use `readonly boundary=8decb626a8cf06bd7b9b1b84159ac0bc262ae687` once. Validate full SHA strings and commit object types, creation consistency, non-shallow history, HEAD equality and `git merge-base --is-ancestor "$boundary" "$after"`. Materialize and check the full `git rev-list "$after" "^$before" "^$boundary"` result before reading it; omit only `^$before` for creation. Never use first-parent, event commit arrays or a persistent scan of rejected ranges.
- [ ] **5. Validate stored bytes.** Check `git cat-file commit "$sha"` before stripping object headers through the first empty line. Preserve the message bytes without shell command substitution. Run the shared validator once per SHA; accumulate all policy failures and propagate tool failures distinctly. Clean up on exit. Use only checkout files, Bash, Git and standard runner utilities.
- [ ] **6. Run green:** repeat Step 3; run `bash scripts/ci/validate-push.sh 8decb626a8cf06bd7b9b1b84159ac0bc262ae687 "$(git rev-parse HEAD)"`. Expect successful validation of all governed local commits.
- [ ] **7. Commit:**

```bash
git add -- scripts/ci/validate-push.sh tests/test-validation-hooks-support.bats
git commit -m "feat(ci): validate every governed commit introduced by a push" -m "Release-Bump: patch"
```

### Task 4: Require message validation after independent file checks

**Files:** Modify `.github/workflows/image-build.yaml`, `tests/test_helper/native-workflow.jq`, `tests/test-native-ci-support.bats`, `tests/test-validation-hooks-support.bats`.

**Interfaces:** `source.steps[0]` supplies checkout ID/history. Step 5 remains RM-020. Step 6 passes `BEFORE`, `AFTER`, `CREATED` from `github.event.before`, `.after`, `.created` to Task 3 as quoted positional arguments. Preserve `workflow_check` and `action_fixture` in `tests/test_helper/native-ci.bash`.

- [ ] **1. Tighten the jq contract before editing YAML.** Require exactly seven source steps, the checkout ID and depth below, and the exact step 6 guard, environment and command. Scope `strict`'s sole conditional exception to this step; retain its type checks and reject step/job `continue-on-error`. Retain exact all-files command, checkout SHA, credential isolation, job independence, permissions, trusted/read-only selection, aggregate, queue and release rules.
- [ ] **2. Extend the native mutation loop.** For each edit below expect `assert_failure 5` and `assert_output --partial 'jq: error'` from `run action_fixture workflow_check "$edit"`:

```bash
'del(.jobs.source.steps[6])'
'del(.jobs.source.steps[0].id)'
'.jobs.source.steps[0].with["fetch-depth"]=1'
'del(.jobs.source.steps[6].env.CREATED)'
'.jobs.source.steps[6].if="success()"'
'.jobs.source.steps[6].if="always()"'
'.jobs.source.steps[6]["continue-on-error"]=true'
'.jobs.source.steps[6].run="true"'
```

  Also mutate each event binding, skip checkout, swap checks, duplicate the message step, remove each clause of the exact guard, substitute a push-only guard with implicit success, and add explicit `success()`. Tie each guard clause to the case it protects: run after successful checkout even on earlier failure, skip failed checkout/cancellation, and skip PRs and both dispatch lanes. Confirm the unchanged aggregate fixture rejects failed/cancelled/skipped source with successful trusted builds.
- [ ] **3. Exercise both failures together.** In the hook suite use `make_mixed_push` with the existing all-files fixture's failing tracked file (commit the bad file in the disposable tip with a compliant message, bypassing only fixture file checks). Run both commands separately so the first failure cannot abort the test:

```bash
run_all_files
assert_failure 1
assert_output --partial 'configuration invalid'
run_range "$before" "$tip" false
assert_failure 1
assert_output --partial "$bad"
run bash "$REPO_ROOT/scripts/ci/aggregate.sh" push refs/heads/main failure skipped success
assert_failure
```

  Repeat for valid messages with failing files: range succeeds, source still fails. Check release requires source and aggregate success in the jq contract. These tests prove command behavior and wiring; hosted scheduling requires separate evidence.
- [ ] **4. Run red:** `bash tests/run-bats.sh tests/test-native-ci-support.bats tests/test-validation-hooks-support.bats`. Expect the existing workflow to fail the revised contract while the command-level combined case passes.
- [ ] **5. Edit only `source`.** Set `id: checkout` and `fetch-depth: ${{ github.event_name == 'push' && '0' || '1' }}` on its checkout (quoted strings keep `'0'` truthy). Append after `env -u SKIP pre-commit run --all-files`:

```yaml
- name: Validate pushed commit messages
  if: >-
    ${{ !cancelled() && github.event_name == 'push' &&
    steps.checkout.outcome == 'success' }}
  env:
    BEFORE: ${{ github.event.before }}
    AFTER: ${{ github.event.after }}
    CREATED: ${{ github.event.created }}
  run: bash scripts/ci/validate-push.sh "$BEFORE" "$AFTER" "$CREATED"
```

  No prior setup dependency or success condition. Missing inputs reach the driver as errors. A failed checkout or cancellation prevents promotion. PRs and dispatches skip this step; trusted `main` dispatch retains manual publication authority.
- [ ] **6. Run green:** repeat Step 4. Expect baseline success, every mutation rejected and diagnostics from both failing commands. Require the jq contract to compare the parsed `if` exactly to `${{ !cancelled() && github.event_name == 'push' && steps.checkout.outcome == 'success' }}`. The `>-` scalar folds the line break to one space and strips the trailing newline. Verify the all-files invocation and native job dependencies remain unchanged in `git diff -- .github/workflows/image-build.yaml`.

  Before committing, run both pinned hooks against the edited workflow:

```bash
env -u SKIP pre-commit run yamllint --files .github/workflows/image-build.yaml
env -u SKIP pre-commit run actionlint --files .github/workflows/image-build.yaml
```

  Require `Passed` and exit 0 from each hook, with no skips. Retain strict yamllint, the 80-character limit and all existing rules and exceptions.
- [ ] **7. Commit:**

```bash
git add -- .github/workflows/image-build.yaml tests/test_helper/native-workflow.jq tests/test-native-ci-support.bats tests/test-validation-hooks-support.bats
git commit -m "ci: require push message checks even after file check failures" -m "Release-Bump: patch"
```

### Task 5: Document, verify and hand off the rollout

**Files:** Modify `AGENTS.md`, `CONTRIBUTING.md`, `docs/wiki/{README,repo-map,architecture,operations,testing,roadmap}.md`. Update only affected content and source maps. No new suite or wiki page.

**Interfaces:** Use the approved examples, Task 1's file interface, Task 2's installation paths, Task 3's two-SHA check and Task 4's event matrix. Follow `repo-wiki-superpowers` and `personal-repo-wiki` for edits and delivery.

- [ ] **1. Establish the documentation gap.** Run `git grep -n -E 'Release-Bump|validate-push|commit-msg' -- AGENTS.md CONTRIBUTING.md`. Expect missing operational instructions. Compare current wiki claims about stages and `source` to the integrated changes.
- [ ] **2. Write author and recovery guidance.** Include exact subject/footer rules, three consumer examples, internal `feat`, real merge, `Refs #123`, diagnostics and a retry using the preserved file. Document automatic startup, `pre-commit install --install-hooks`, plain install and the `make pre-commit` autoupdate warning. Explain push preflight, fixed exemption, failed push versus rerun versus compliant follow-up, immutable history, residual bad ancestors and intentional manual override. Never recommend force-pushing. Keep local `--all-files` distinct from message validation.
- [ ] **3. Update wiki navigation, architecture, operation and testing facts.** Link actual files with relative paths, refresh source maps and dates, preserve historical evidence and RM-020. Record the approved design and plan under RM-021, implementation progress only when present, and separate fields for integration SHA, effective boundary, local checks, hosted evidence and gaps. Keep delivery pending. Use `TODO:` for concrete outstanding work per `AGENTS.md`.
- [ ] **4. Verify before committing documentation.** Check affected links and examples against the validator. Run:

```bash
bash tests/run-bats.sh tests/test-validation-hooks-support.bats tests/test-container-startup-support.bats tests/test-native-ci-support.bats
make test_source
env -u SKIP pre-commit run --all-files
git diff --check
```

  Expect every selected BATS case and all applicable file checks to pass, no whitespace errors and no message hook in all-files output. Inspect any automatic file changes. Record exact counts, tested revision and any working-tree differences; report blockers instead of asserting success.
- [ ] **5. Commit local guidance and evidence:**

```bash
git add -- AGENTS.md CONTRIBUTING.md docs/wiki/{README,repo-map,architecture,operations,testing,roadmap}.md
git commit -m "docs: explain release declarations and push recovery" -m "Release-Bump: patch"
```

- [ ] **6. Verify the actual rollout range.** Check `git status -sb`, `git log --format='%H %B' 8decb626a8cf06bd7b9b1b84159ac0bc262ae687..HEAD` and `git ls-remote --symref https://github.com/cwimmer/devcontainer.git HEAD refs/heads/main`. Use the freshly verified full `main` SHA as `before` for `bash scripts/ci/validate-push.sh "$before" "$(git rev-parse HEAD)"`. Require exit 0. Reconcile any drift or unreadable history before rollout. Keep all governed commits together for the first push with enforcement. Stop for separate push authorization.
- [ ] **7. After authorized integration only, verify delivery.** Inspect the exact default-branch SHA and matching hosted push run: checkout, message step, RM-020, both trusted architectures, aggregate and promotion outcome. Record run link, SHA, observed results and gaps separately from local tests and any independent registry evidence. Do not create a bad public push. If hosted failure evidence is unavailable, state that limitation; never substitute offline tests for observed scheduling. Apply the roadmap delivery gate before marking delivered. Commit verified evidence by path with `git commit -m "docs(wiki): record RM-021 verification evidence" -m "Release-Bump: patch" -- docs/wiki/roadmap.md docs/wiki/testing.md` after staging those paths. Identify RM-022 as next and stop.
