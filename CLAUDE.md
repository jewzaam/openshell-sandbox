# Claude Agent Instructions

OpenShell sandbox configuration for running Claude Code in auto mode inside
rootless Podman containers. Shell scripts, YAML policies, and a Containerfile —
not a Python project. Profiles: `work`, `personal`, and `home`; there
is no default. `research` and `fetch-service` are policies only —
`--policy research` and `sandbox.sh --fetch-service`, never `--profile`.

> This file loads into every session in this repo. It holds only what costs real
> time to rediscover — external tool behavior, and places where the obvious
> change is silently wrong. Anything derivable from reading the code belongs in
> a comment at the code, not here.

## Not obvious from the file tree

- `config/site.env` — gitignored, per-machine (this repo is public; no tailnet
  hostnames in git). Deliberately **not** auto-created from
  `config/site.env.example`: silently adopting the template's collector address
  would point a sandbox at a host that may not exist here. Do not add a `cp`
  fallback. Supplies `OTEL_URL`, `PROMETHEUS_URL`, `LOKI_URL`, all required.
  It holds no default profile: that decides which credentials leave the host,
  so it is named per command or the command does not run.
  Host scripts run from a sandbox's synced copy of this repo
  (`~/sandboxes/<name>/openshell-sandbox/scripts/...`) read **that copy's**
  `config/site.env` (`sandbox.sh` reads it from beside itself). The file is
  gitignored and round-trips with repo transfers, so the copy can hold a stale
  or template one. Observed: values identical to `config/site.env.example` and
  no `PROVIDER_PROFILES_*` line, which built a sandbox whose policy blocked the
  Claude provider, Prometheus, Loki and the OTEL collector
  (`bin/validate-profile.sh` reported all four blocked), and whose recorded
  provider bindings then made `--refresh` refuse ("Provider profile bindings
  changed or were never recorded"). Run host scripts from the real checkout.
  Doing otherwise also runs sandbox-edited code on the host with the host's
  credentials.
- `policies/local.yaml` — gitignored, for local overrides.
- `docs/configuration-model.md` — a **draft** proposal, not implemented. Do not
  read it as current behavior.
- `tests/test-*.sh` — runnable self-checks, no framework. `make test-unit` runs
  them all; run one directly when iterating. They live outside `scripts/`
  because that directory is on `$PATH`. Each synthesises its own
  `config/site.env` when none exists, so they pass on a fresh clone and in CI.
  Each sources `tests/isolate.sh` right after `TMP=$(mktemp -d)`: fail-closed
  fakes for openshell/podman/gh/code/gws/fzf and a scratch `HOME`. A new test
  without it reaches the real gateway and `gws auth login` on the host, where
  those tools are installed and here they are not.

## Rules where the obvious change is wrong

1. **The sandbox is the security boundary.**
   `--dangerously-skip-permissions` is intentional, as are Codex's two
   `--dangerously-bypass-*` flags and OpenCode's `--auto` — all forced by the
   shims in `bin/`, not just the wrapper. Network policy (L4/L7), Landlock
   filesystem, and process isolation replace the agent's own permission
   system. Do not "fix" them.
2. **Never hand `policies/*.yaml` to `openshell` directly.** They are templates.
   An unsubstituted `${OTEL_HOST}` is valid YAML, and OpenShell accepts it as a
   literal hostname — the sandbox then silently denies all traffic.
   `render_policy()` substitutes from `site.env` and fails on any leftover
   placeholder.
3. **`render_policy()` renders to a temp file; only `install_policy()` writes
   `~/sandboxes/<name>/openshell-policy.yaml`, and only after the enforcer has
   accepted the policy.** That file *is* the record of what is in force, so a
   path that does not apply a policy cannot change it. Rendering straight into
   the sandbox dir looks harmless and makes the artifact lie — `--refresh` used
   to render the profile default over an applied `fetch-service` policy and
   upload it, dropping blocks the enforcer still allowed. `sandbox-claude.md`
   tells sessions to trust that file. `tests/test-policy-artifact.sh` fails
   if rendering ever writes into the sandbox dir again.
4. **Endpoint host/port derive from the `site.env` URLs** via `urllib.parse`.
   Do not add `*_HOST`/`*_PORT` keys — the same value in two places, free to
   drift, with nothing checking it.
5. **`--profile` applies at build time only** and the script rejects it
   elsewhere. It decides three things at once (credential uploads, rendered
   policy, which system-prompt fragment is appended) and only the create path
   writes all three; half-applied reads as applied. It does not decide env:
   that is the operator's `OPENSHELL_SANDBOX_` exports — except that a
   credential-less profile drops exports matching `ENV_EXCLUDE_PERSONAL`
   (site.env), the one knob that keeps a work shell's Jira exports out of a
   personal sandbox `validate-profile.sh` asserts is clean.
   `--recreate NAME --profile <name>` is the only complete way to switch an
   existing sandbox. It is **required** on `--create`, `--recreate`, and on
   every `scode` invocation — reopening an existing sandbox included. Do not
   add a fallback (site.env default, manifest read-back, "personal unless
   Vertex is set"): the two commands that upload wildly different credentials
   must not look identical at the prompt. `tests/test-profile-required.sh`.
6. **Host-owned files upload, never download.** `download_sandbox()` pulls only
   the repo directories named in the manifest, so a session cannot widen its own
   policy or rewrite its repo list by editing its copy.
7. **`strip_hooks()` drops every hook that does not ask to survive.** A hook
   opts in by ending its command with a `# KEEP: <reason>` shell comment. The
   hook declares this where it is defined, so a new hook that has to reach a
   sandbox means no change to this repo. Do not add per-hook names or patterns
   here; that is what the marker replaced.
   - **It has to be a comment on the command, not a JSON key.** A `_keep` key on
     the hook object was tried and silently does not work: Claude Code rewrites
     settings.json — persisting a plugin toggle, adding
     `skipDangerousModePermissionPrompt` — and drops unrecognised keys nested
     inside hook objects and inside rule entries. Unknown keys at the TOP level
     survive, which is why `_source` is still there and a nested marker is not.
     Measured: 19 marked hooks, `claude plugin disable`, 0 markers left.
     `claude doctor` will not show you this — it only reads, so it proves
     tolerance and never persistence.
   - **A comment and not a dummy argument.** Hook commands run through a shell,
     so the comment never reaches the program: a probe hook ending in `# KEEP:`
     reported `argc=0`. An argument would survive the rewrite just as well and
     then land in argv of a real hook, such as Codex's `observe-hook.py`.
   - **Matching is lenient on purpose.** `# KEEP` with no reason still retains
     the hook. A stricter rule would silently strip a hook someone meant to
     keep, and silence is the failure being designed out. The tests in
     `my-claude-stuff` and `my-codex-stuff` are what require the reason.
   - **Filtering is per hook, not per rule entry.** An entry is kept with only
     its surviving hooks. Keeping a whole entry because one hook in it
     qualified is how an unmarked hook used to reach a sandbox by sharing an
     entry with a marked one.
   - **Nothing is kept by name or by command.** The dummy OTEL hooks
     (`python3 -c ""`, in `my-claude-stuff`'s `hooks-noop.json`) are marked
     like anything else. They exist because Claude Code emits no OTEL events
     for a hook type with no registered hook, so those entries are what trigger
     telemetry at all — an unmarked one is dropped, and sandbox telemetry stops
     with it. `hooks.json` in `my-codex-stuff` goes through the same script and
     the same rule: its OTEL entries are marked, and the PreToolUse guards it
     also registers (`python3 -m harness_guards.block_commands`, and
     `.block_paths`) are deliberately unmarked, so host command and path
     restrictions stay on the host. Marking one would ship them into a sandbox
     that runs Codex with approvals bypassed on purpose (gotcha 1) — and the
     registration alone would not work anyway: `harness_guards` is a pip
     dependency on the host, installed nowhere in here.
   - **A hook's script still has to be in the sandbox.** The marker keeps the
     registration, not the file. Anything under `~/.claude/skills` or
     `my-claude-stuff/scripts` already rides in, and the host-home rewrite
     fixes the path; anything else needs its own upload.
   `tests/test-strip-settings.sh` covers all of it, including the entry-sharing
   leak and the comment-not-argument rule.
8. **`useradd -d /sandbox` in the Containerfile.** The default `/home/sandbox`
   breaks gitconfig and env sourcing across `sandbox exec` calls.
9. **`host.containers.internal` is unpoliced on every port.** OpenShell cannot
   selectively block ports on the container gateway host, regardless of policy.
   Keep anything that needs port-level policy on its own address, as the
   observability stack is on `172.30.0.10-12`.
10. **Personal profile telemetry is push-only by design.** Collector allowed,
    Prometheus and Loki blocked, so a personal sandbox cannot read work session
    data back. It looks like a missing rule; it is not.
    `validate-profile.sh` asserts the asymmetry. `home` is the variant that
    may read them back — otherwise identical to personal, and every
    credential, env, and prompt decision treats the two as one
    (`personal_profile()` in `lib.sh`). Reaching
    for `== "personal"` instead silently gives home a work sandbox's
    credentials.
11. **No repos are baked into the image.** `knowledgebase` and `standards` are
    cloned on the host and uploaded like any other repo.
12. **`.venv` is excluded in both directions, but by two different
    mechanisms** — host Python 3.14 vs sandbox 3.13, so an uploaded venv is not
    merely wasteful, it is unusable: `python -m pip` in it fails with `No module
    named pip` and it has to be deleted and rebuilt before anything runs.
    Download excludes at the source, in the `tar` inside the sandbox. Upload
    cannot: `openshell sandbox upload` takes a path and a destination and
    nothing else, and `upload_repo()` passes `--no-git-ignore`, so nothing
    filters the tree. `stage_repo_for_upload()` rsyncs a filtered copy to a temp
    dir first and uploads that — the same staging `upload_config()` does for
    `~/.claude`. It keeps symlinks as symlinks (`-a`, not `-rL`), which is what
    uploading the directory did before it existed.
    `tests/test-upload-venv.sh` fails if the exclusion goes away.
13. **`upload_repo()` pre-deletes the sandbox copy on its full path only,
    except a top-level `.venv`.** The delta path must not: the tree it sends is
    partial, so an empty-then-extract would delete everything it did not carry
    (gotcha 16). Without the delete on the full path, re-uploading a repo where
    a path flipped between symlink and directory fails with tar
    `Cannot open: File exists`.
    The venv is spared because it was built in here (gotcha 12 keeps the
    host's out) and the host has no copy to restore it from, so deleting it
    only forced a rebuild after every `--upload`, `--force` included. That
    relies on the upload merging into the surviving dir (gotcha 20). A nested
    `.venv` is still deleted: sparing its parent would bring the type conflict
    back. `tests/test-upload-venv.sh`.
14. **`manifest.json` is written before the sandbox is created, not after the
    repos are cloned.** `init_manifest()` (lib.sh) is called by scode before
    `code` opens the folder and by sandbox.sh before `openshell sandbox
    create`; the repo loop only fills in `.repos`. The file is an input, not
    bookkeeping — the host prompt reads `.profile` out of it, and moving the
    write back into the repo loop hides the profile behind create + clone +
    upload. `tests/test-manifest-timing.sh` fails if it slips.
15. **In `validate-profile.sh`, a missing URL is a FAIL, not a skip** — a
    skipped check reads identically to a passing one. `net_check` needs
    `--max-time`, not just `--connect-timeout`: the latter only bounds the hop
    to the L7 proxy, which always succeeds, so a stalled upstream hangs forever.
16. **Skipping an unchanged repo is the default. `--force`/`-f` always sends.**
    A repo that *does* need sending moves only the files that changed, in both
    directions: both measure from the latest of `last_upload`/`last_download`
    (`repo_sync_reference()` in lib.sh — the skip check and the transfer must
    measure from the same stamp). A download makes the host identical to the
    sandbox, so measuring upload from `last_upload` alone made the next
    `--upload` re-send everything the download had just delivered. A download
    that left host work behind (a conflict, or a host-only path) does **not**
    stamp, so the reference never advances past a divergence it never
    resolved. `tar --newer` at the
    source, not a file list: the bytes cross the wire only for changed paths,
    and an ordinary edit to a 2GB repo no longer re-sends 2GB. Deletions ride
    the same run: `repo_file_inventory()` lists relative paths of files and
    symlinks (NUL, sorted), and the receiving side removes what only it has —
    upload ships the host list as a file and runs `comm` in one exec; download
    packs the sandbox list into the same delta tar and the host diffs on
    arrival. Directories are absent from the inventory on purpose: an emptied
    parent is `rmdir`'d during the same walk, which is what lets a path flip
    between file and directory without `--force`. `.git` and `.venv` are
    excluded in **both** directions: git internals diverge legitimately
    (index, packed refs, logs) and a `.venv` is built per side (gotcha 12), so
    neither is ever a deletion — `--force` is how git storage and the venv are
    mirrored. That exclusion is for deletions only: the delta does ship `.git`,
    so the newer-side check covers git paths too; `.venv` is the one path no
    transfer carries. An empty delta never stamps — the reference must not move
    past sandbox work it did not send. The list travels as a file rather than an exec pipe because
    `sandbox exec` buffers stdin to EOF (knowledgebase:
    `containers/openshell.md`). `--force` is still the full tree. Both walks
    stay mtime-based; a file whose mtime is older than the stamp is missed, and
    `--force` sends it.
    **A file the receiving side changed more recently is skipped, not
    overwritten**, and the run ends with one line per affected repo:
    `⚠ Sandbox changes not reconciled in <repo> (--download brings them to the
    host)` after `--upload`, `⚠ Host changes not reconciled in <repo>
    (--upload sends them to the sandbox)` after `--download`. No file list.
    Upload sends the staged paths and their mtimes to the sandbox, has it
    report the ones it holds a newer copy of, and strips those from the stage
    before the tar; a failed check aborts that repo's upload rather than
    sending a delta it could not check. Download compares the extracted delta
    against the host and drops the newer-on-host paths before the rsync (which
    runs without `--delete`, so the host copy stays).
    The warning is not the same check: upload also names a repo it skipped as
    unchanged (host-side walk found nothing) when the *sandbox* has newer
    paths, which is why upload pays one batched exec for every repo with a
    stamp and subtracts the paths it just sent. Download walks the host
    locally and subtracts the delta tree, and runs the same host walk for a
    repo the sandbox reports unchanged — that skip is exactly when a host-only
    edit would otherwise go unmentioned. Whole seconds in both directions —
    tar stores no nanoseconds, so a finer comparison reads every file the host
    wrote in the same second as newer (knowledgebase: `common/tar-mtime.md`,
    including why `--newer` also matches on ctime). The stamps still advance,
    so the divergence is frozen until `--force`, which mirrors the full tree and
    reports nothing. `tests/test-delta-transfer.sh` covers both directions and
    the skipped-repo case.
    `upload_repo()` rm -rf's the sandbox copy first on the full path, so
    `--upload --force` is how edits a session made *inside* the sandbox get
    wiped back to host state. The delta path must not pre-delete: the tree it
    sends is partial, so an empty-then-extract would remove everything it did
    not carry. Skipping on "the host has not changed" assumes
    host and sandbox agree — the one thing `--force` exists to fix, which is
    why `--recreate` passes it to both its `--download` and its `--upload`,
    and why `--create`/`--add-repo` set it internally (a freshly cloned repo
    has no context generated yet). The default takes the other bargain: no
    gh/Jira calls, and skip any repo untouched since
    `.repos[<name>].last_upload`, because even a delta upload regenerates
    context and the reference repos dominate the payload. That mtime walk must
    keep excluding `.git`, `.git/index` and `.git/index.lock`: `git status`
    rewrites exactly those three and nothing else, so any editor or shell
    prompt polling status makes every repo look modified on every run. Same
    for `.git/objects` (the directory only), `.git/FETCH_HEAD`, and
    directories under `.git/refs/remotes/`: a `git fetch` that brings nothing
    touches exactly those (the last only on newer git — 2.56 yes, 2.47 no). The
    rest of `.git` is still walked, which is what keeps staging, commits and
    branch switches detected. Relatedly, do not add
    write-only-if-changed logic to the context writers to keep repos "clean":
    the open-prs debounce reads `open-prs.json`'s mtime and would stop
    advancing. `tests/test-upload-skip.sh`, `tests/test-delta-transfer.sh`, and
    `tests/test-open-prs.sh` fail if any of this returns.
    `--download` is the mirror image, and asymmetric on purpose.
    Nothing on the host can see the sandbox, so the walk runs there, over
    `openshell sandbox exec` — one exec for every repo, because the walk is
    cheap and the round trip is not. It compares against the LATEST of
    `last_upload`/`last_download`, both of which mark a moment the two copies
    agreed. A repo counts as clean only on a positive empty walk: the `WALKED`
    sentinel is what separates "found nothing" from "the exec never ran", and
    without it a dead gateway reads as "nothing changed". The fail-safe runs
    the other way from the upload side — a wrongly skipped upload costs one
    redundant tar, a wrongly skipped download loses whatever the session did.
    `download_sandbox()` is the other half of the same rule: on the full path
    it rsyncs `--no-times --checksum`, so a downloaded file the sandbox never
    changed keeps its host mtime. `openshell sandbox download` does not
    preserve mtimes, so a plain `rsync -a` rewrote every file and left the repo
    newer than `last_upload` — and edit-in-sandbox, download, upload is the
    usual pattern, so the upload had nothing left to skip. `--checksum` alone
    is not enough: for matching content rsync still does an attribute-only
    mtime update. Measured with rsync 3.4.1: `-a --delete` touches every path
    of an identical tree, `-a --checksum --delete` touches every path,
    `-a --no-times --checksum --delete` touches none. The delta extract runs a
    plain `rsync -a` with no `--delete`, for the reason above: the tree it
    reads is partial.
17. **Profile name, policy filename, and system-prompt fragment are one
    word.** `--profile home` renders `policies/home.yaml` and appends
    `config/sandbox-claude.d/home.md` if it exists. Adding a profile means
    adding a policy of the same name, and nothing maps between them. The
    prompt fragments are additive: a section that only some profiles should
    see goes in `sandbox-claude.d/<profile>.md`, never in the base with a
    subtractive `sed`. The base is what every profile receives verbatim, so
    two things stay out of it: `## Jira` (work tooling in a personal sandbox)
    and reading telemetry back (personal is push-only, and a prompt that says
    to query Prometheus produces a session arguing with a 403). The base
    mentions OTEL egress and says outright that silence here means no
    read access, so a session does not infer capability from the gap.
    `work.md` and `home.md` therefore carry an identical
    `## Reading telemetry back` section — two copies of fifteen lines of
    prose, cheaper than a second include mechanism in `upload_config()`. It is
    last in both files, because the test compares them by tailing from the
    heading; `work.md`'s own Codex section goes before it for that reason.
    `tests/test-profile-required.sh` fails if either section returns to the
    base, and diffs the fragments so they cannot drift apart.

18. **No signing key goes into a sandbox, and no `ssh-keygen` to use one.**
    Nothing commits in a sandbox. `upload_config()` ships `.gitconfig` and not
    `user.signingkey`'s target — on this host that path is the unencrypted
    PRIVATE key, and it was landing in every sandbox on every profile. The
    uploaded gitconfig keeps `commit.gpgsign=true` pointing at a path that no
    longer resolves, so a commit fails loudly rather than landing unsigned.
    A sandbox commit erroring on a missing key or a missing `ssh-keygen` is
    the design working. The two attractive "fixes" — restoring the key upload,
    or adding `openssh-client` to the Containerfile — both re-open it.
    `tests/test-scode-naming.sh` needs `GIT_CONFIG_GLOBAL=/dev/null` for the
    same reason every other committing test does.

19. **Codex and OpenCode run on `work`, and there is no `codex` or `opencode`
    profile.** There was one — `home.yaml` with `anthropic-api` swapped for
    `openai-api` — and it was removed because it split "which agent" across
    two mechanisms. `--harness` (gotcha 22) is now the only one. A profile
    decides which credentials leave the host; the harness decides which agent
    spends them. Do not reintroduce a profile per agent: `work` already
    carries `openai-api` alongside `vertex-ai-inference` precisely so one
    sandbox runs all of them.
    Three things the Codex path deliberately does **not** do, all of which look
    like oversights:
    - **`auth.json` is uploaded but never preserved.** `upload_config()` ships
      the host's copy; `download_codex_state()` (gotcha 23) deliberately does
      not carry it back, because a preserved copy would let a stale key beat a
      rotated one. Claude's OAuth survives only because
      `download_claude_state()` explicitly carries it. On a host that has never
      signed in, the sandbox is signed out and `validate-profile.sh` reports it
      as such; the browser flow binds `127.0.0.1:1455`, so `codex login
      --device-auth` is not a preference but the only flow that completes in
      here.
    - **No login detection in the wrapper.** Codex already does it: `run_main`
      (`tui/src/lib.rs`) calls `should_show_onboarding()`, which returns true
      on `LoginStatus::NotAuthenticated`, and the auth step it then shows
      offers "Sign in with Device Code" for exactly this case. That check runs
      *before* resume selection, so the `codex resume --last` branch is covered
      too. A probe in the wrapper would duplicate a state machine that changes
      upstream. Note there is no `/login` slash command to fall back on —
      `tui/src/slash_command.rs` has `Logout` and no login variant — so the
      onboarding screen is the only way in, which is why it must not be
      bypassed.
    - **No second copy of the system prompt.** `upload_static()` writes
      `/sandbox/source/CLAUDE.md`, which Codex does not read.
      `harness-wrapper.sh` symlinks `$CODEX_HOME/AGENTS.md` at it on every
      launch — that path is loaded unconditionally regardless of cwd
      (`codex-home/src/instructions/mod.rs`), and relinking each time is what
      keeps it correct across `--refresh`. A `.codex/` directory upload is safe
      (gotcha 20); the mechanism here is the symlink because the target is repo
      content, not host config.

20. **`openshell sandbox upload` merges; it does not clobber.** The pre-delete
    that gotcha 16 describes belongs to `upload_repo()`, which `rm -rf`s the
    destination itself. The bare `openshell sandbox upload` calls in
    `upload_config()` do not: OpenShell streams a tar and runs
    `tar xf - -C <dest>` (`crates/openshell-cli/src/ssh.rs`), which overwrites
    the entries in the archive and leaves everything else alone. That is why
    `.config/git/ignore` and `.config/gws` coexist despite both uploading a
    `.config` directory, and it is what makes the Codex upload below safe.

21. **Codex config uploads on `work` only: three named files plus a generated
    `config.toml`.** `upload_config()` ships `hooks.json`, `observe-hook.py`
    and `auth.json` together, all under one `! personal_profile` gate —
    `personal` and `home` reach no OpenAI host at all (gotcha 19), so Codex
    cannot run there and the files would be dead weight.
    Never a mirror of `~/.codex/`: `sessions/`, `history.jsonl` and the
    `*_N.sqlite` files are transcripts of every Codex conversation on the host
    across every project, and shipping those into a work sandbox pushes
    personal content in exactly the direction the profile split exists to
    stop. The sandbox's own `state_*.sqlite` and rollouts are also what
    `claude-dashboard` reads to discover local Codex sessions in there, so a
    host copy would be actively wrong. `download_codex_state()` carries the
    sandbox's own session databases, WAL files, rollouts, history and config
    into the host-side sandbox directory for `--recreate`; by gotcha 20 they
    are merged back after generated config upload. `auth.json` remains
    excluded.
    - **`auth.json` ships on work only.** It holds
      `OPENAI_API_KEY`. Work sandboxes already carry work credentials (gws,
      Vertex, Jira), so one more is not a new class of thing, and signing in by
      hand in every sandbox is friction. The credential-less profiles get
      nothing here and could not run Codex signed out anyway.
    - **`hooks.json` and `observe-hook.py` come from `$HOME/.codex/`, not
      vendored here.** They are source-controlled in claude-otel-stack and the
      user already copies them there, so reading them keeps one source of truth
      and in-progress changes in another checkout cannot unexpectedly alter a
      sandbox. `hooks.json` is stripped on the way through by
      `strip-settings.py` (gotcha 7); `observe-hook.py` is the file that hook
      keeps pointing at, so it is copied as-is. `CODEX_OTEL_SOURCE_DIR` can
      point elsewhere; the selected hook is accepted only when it contains the
      current timestamp/resource-identity fields, which stops a stale host copy from silently producing token data
      with no session-state data. A host without them ships no hooks, and the
      sandbox reports no Codex state to the dashboard. They sit under the same
      `! personal_profile` gate as `auth.json`: hooks for an agent that cannot
      reach its provider report nothing.
    - **`config.toml` is generated, never the host's file.** The sandbox's
      model and reasoning-effort defaults override the host's values. It carries
      the host's other top-level choices:
      `model_context_window`, `model_auto_compact_token_limit`,
      `model_auto_compact_token_limit_scope`, `status_line`, and
      `status_line_use_colors`, plus `[tui]`, `[features]`, and `[agents]`.
      The host's own file can carry MCP server commands and `sandbox_permissions` entries
      built around host paths, meaningless in here, and its `[otel]` table (if
      any) points at the host's own collector — typically `localhost`,
      unreachable from in here. So `upload_config()` writes a fresh one
      instead: the sandbox's fixed `model = "gpt-6-luna"` and
      `model_reasoning_effort = "high"`, the host's top-level
      `model_context_window =`, `model_auto_compact_token_limit =`,
      `model_auto_compact_token_limit_scope =`, `status_line =` and
      `status_line_use_colors =` lines plus its `[tui]`,
      `[features]`, and `[agents]` tables, if it has them (Codex has no per-profile
      default the way `harness-wrapper.sh` hardcodes one for Claude on
      personal/home, so leaving these off drops the host's choices
      silently). The three window keys are on that list because Codex reads
      them from config only — a host that opted its model up to the catalog's
      `max_context_window` drops back to the catalog default in here if the
      lines do not travel, and the auto-compact threshold goes with it: the
      catalog pins `auto_compact_token_limit = null` on every shipped model
      and derives the threshold from whatever window is in effect. Plus a
      freshly-generated `[otel.exporter.otlp-http]` table
      pointed at `$OTEL_URL` (the same sandbox-correct address used for
      `OTEL_EXPORTER_OTLP_ENDPOINT`, gotcha 13) with `protocol = "binary"`
      (OTLP-over-HTTP-protobuf; `codex logout` rejects anything but `"binary"`
      or `"json"` here). Unlike the `hooks.json` pipeline above, Codex's own
      OTLP client does not read `OTEL_EXPORTER_OTLP_ENDPOINT` from the
      environment — confirmed empirically: an `[otel.exporter.otlp-http]`
      table with no `endpoint` key fails config load with `missing field
      "endpoint"` rather than falling back to the env var. This enables
      Codex's own native cost/token-usage telemetry; the hooks.json /
      observe-hook.py pipeline above is unrelated and unaffected. One awk
      pass carries both allowlists: before the first table header the
      top-level keys are filtered by name, so a `model =` under a
      `[profiles.x]` table is not hoisted to the top level; from the first
      header on, a table is copied whole or dropped whole, which is what makes
      a `[tui]` statusline config and `[agents]` defaults/roles survive intact.
      The header match is on the
      bare name, so a quoted `["tui"]` would read as a dropped table, and the
      top-level filter is per line, so a multi-line array up there would
      arrive truncated — Codex writes neither form. The host's `[otel]` table
      is the exception to copy-whole-or-drop-whole: dropped as a table, with
      `environment` and `log_user_prompt` lifted out into the generated one.
      `config.toml` is deliberately absent from `CODEX_STATE_KEEP`. During
      `--recreate`, the generated host config is uploaded before sandbox state;
      the state upload no longer overwrites it. Current host model/agent
      settings and the newly computed `$OTEL_URL` therefore win, matching
      `--refresh`. Sandbox-only edits to `config.toml` do not survive recreate.
    - **`[features] default_mode_request_user_input = true` is set here, and
      the prompt says so.** Upstream, `request_user_input` is granted only in
      Plan mode — and Plan mode cannot run anything, so a skill can ask a
      structured question or do the work it asked about, never both. The flag
      is what makes the tool usable at all, and it is written rather than
      copied from the host so a machine that never enabled it still produces
      sandboxes that behave identically. It is `Stage::UnderDevelopment`
      upstream: settable only because Codex's `Features::apply_toml` resolves
      any key without consulting `Stage`, and removable without notice. The
      failure mode if it goes is mild — Codex logs `unknown feature key in
      config` and continues, with questions reverting to Plan-only — which is
      exactly why nothing will announce it. `config/sandbox-claude.d/work.md`
      tells the session the tool is available, because a Codex session will
      otherwise assume Plan-only and never call it; a session cannot infer the
      grant from the flag. The two must move together, and
      `tests/test-profile-required.sh` fails if the prompt stops saying it
      while `tests/test-render-codex-config.sh` asserts the rendered table.
      That test also pins `model =` above every `[table]` header: a bare key
      after one belongs to that table, so the wrong order silently drops the
      model *and* poisons `[features]`. The flag is injected into the host's
      own `[features]` table when the copy-whole pass brought one across, and
      only opens a header of its own when it did not: two `[features]` headers
      in one file is a duplicate table, which fails config load outright rather
      than degrading. Any host `default_mode_request_user_input` is dropped on
      the way through for the same reason — one key, defined once, ours.
    - **`policies/work.yaml` carries `openai-api` alongside
      `vertex-ai-inference`**, not instead of it: a work sandbox runs both
      agents. `bin/validate-profile.sh`'s `openai_profile()` plus
      `tests/test-profile-required.sh` assert the membership for work, home
      and personal in both directions.

22. **`--harness claude|codex|opencode` picks the agent, one dtach socket
    each.** Valid with `--create`, `--connect` and `--recreate`, and on
    `scode`. `connect_sandbox()` passes the harness to
    `/sandbox/bin/harness-wrapper.sh` as `$1`; the wrapper derives
    `SOCKET=/sandbox/.dtach-${HARNESS}`, so all three can be live in one
    sandbox and each `--connect` reattaches to its own.
    - **`--connect` uploads `bin/` unconditionally.** `connect_sandbox()` execs
      the wrapper by absolute path, so a sandbox whose copy is older than the
      script either fails with a bare `No such file or directory` or ignores an
      argument it does not know and silently starts the wrong agent. Two small
      files; do not make it conditional.
    - **With no harness named, the wrapper asks.** The prompt is bounded by
      `HARNESS_PROMPT_TIMEOUT` (5s) and falls back to a computed default.
      `read -t` returns non-zero and leaves the variable **empty** on timeout —
      the `-i` prefill is not retained — so `${answer:-$default}` is load
      bearing, not defensive: trust `-i` and a timed-out prompt launches
      nothing. The same path covers a non-tty stdin, which hits EOF at once.
    - **`manifest.json` `.harness` is the only store, and it is host-side.**
      `--recreate` deletes the remote sandbox, never `~/sandboxes/<name>`, so
      the remembered harness survives a rebuild with no preservation path and
      no round trip — host tooling can also read it without entering the
      container. Nothing is written inside the sandbox. **A session cannot
      write it back** (gotcha 6), which is the deliberate cost: a harness
      picked at the wrapper's prompt applies to that launch only, and
      `--harness` is what changes the memory. Do not add a container-side
      last-used file to "fix" that — two stores drift, and the prompt is the
      deviation path by design.
    - **Unlike `--profile`, `--harness` IS defaulted from the manifest.**
      Gotcha 5 requires the profile every time because it decides which
      credentials leave the host; the harness decides nothing of the sort, so
      the same argument does not carry over.
    - **Two channels into the wrapper, meaning different things.** An explicit
      `--harness` goes as argv and skips the prompt — the decision is already
      made. The manifest's value goes as `$HARNESS_DEFAULT` and only
      preselects. Collapsing them into one would either stall an explicit
      choice for the timeout or make the remembered value unoverridable.
    - **The profile is not an input to the default at all.** In precedence:
      exactly one live dtach socket (reattaching to the running session is the
      reason to ask at all), then `$HARNESS_DEFAULT`, then `HARNESS_FALLBACK`
      (claude). More than one live socket is not a signal — several agents are
      up and none is the better guess. `work` used to answer "codex" as a third
      branch; it was removed once Claude reached a provider from in here and
      the profile's own rule — it decides credentials and policy, not the
      agent (gotcha 19) — was the simpler description. A work sandbox with
      nothing running and nothing remembered now offers claude, the same as
      every other profile. `tests/test-connect-harness.sh` drives the whole
      precedence against real AF_UNIX sockets.
    - **`default_harness` emits `"<harness> <reason>"` from one set of
      branches**, and the prompt shows the reason (`[codex - remembered]`).
      Recomputing the reason in a second function drifts from the chooser and
      reports a value the chooser rejected. Keep them together.
    - **The harness is a flag, not a positional.** A positional would collide
      with sandboxes actually named "claude" or "codex", including through
      `--recreate`, which re-execs `--connect "$SANDBOX_NAME"`. A flag also
      works on `--create` and `--recreate`, which have no positional to spare.
    - **Codex launches `codex resume` unconditionally**, with no check for
      existing sessions. Its picker starts a new session as readily as it
      resumes one and works with none recorded, so testing for
      `/sandbox/.codex/sessions` first buys nothing. The danger flags —
      `--dangerously-bypass-approvals-and-sandbox` and
      `--dangerously-bypass-hook-trust` — live in `bin/codex`, not here, so a
      bare `codex` in a shell gets them too. Every hook in the sandbox was
      uploaded from the host by `upload_config()`, so the trust gate has no
      untrusted hook to catch and only costs a prompt on the observe-hook that
      reports state to claude-dashboard. `bin/codex` also folds in the old
      `codex-error-wrapper.sh`: when `CODEX_ERROR_LOG` is exported it tees
      stderr to that file and preserves the exit status, which is what lets
      `harness-wrapper.sh` report a revoked refresh token after dtach exits.
      There is **no `--yolo`** in codex 0.152.0 — the long flags are the flags,
      and both tests assert it has not crept in.
    - **OpenCode launches plain `opencode`.** `--auto` lives in
      `bin/opencode`, so a bare `opencode` in a shell gets it too. `--auto` is
      the documented "auto-approve permissions that are not explicitly denied"
      flag: the OpenShell policy is the boundary, the same bargain as Claude's
      `--dangerously-skip-permissions` and Codex's bypass. Explicit denies
      still apply, which is why `upload_config()` drops the host's
      `permissions` and `policies` on the way in — those encode host
      boundaries, not this container's. `--continue` is deliberately absent:
      its behavior with no resumable session in a fresh database is
      unverified, and the TUI can resume without it.
    - **The `AGENTS.md` symlink is keyed on the harness, not the profile.**
      There is no profile that means "Codex" or "OpenCode" (gotcha 19), so any
      profile test here is the wrong question and leaves a work sandbox's agent
      without the system prompt. Codex reads `$CODEX_HOME/AGENTS.md`; OpenCode
      reads `<XDG_CONFIG_HOME>/opencode/AGENTS.md`, which is
      `/sandbox/.config/opencode/AGENTS.md` here. OpenCode does not read
      `CLAUDE.md` at any scope, so without the symlink it gets no sandbox
      prompt at all.

23. **Codex conversation history survives `--recreate`.**
    `download_codex_state()` / `upload_codex_state()` mirror the Claude pair.
    `codex resume` needs *both* halves — the `threads` table in the state
    database to list sessions, and the rollout jsonl each row's `rollout_path`
    points at — so preserving one without the other restores nothing.
    `rollout_path` is stored absolute (`/sandbox/.codex/sessions/...`) and that
    path is identical in the rebuilt container, so nothing is rewritten.
    - **One download of the whole `~/.codex`, filtered on the host.** The state
      databases are schema-versioned (`state_5.sqlite`, and a machine can carry
      several), so there is no static name to ask for. Filtering where a glob
      works beats guessing names over the wire.
    - **A database travels with its `-wal`, never with its `-shm`.** A
      `state_5.sqlite` moved without the write-ahead log is nearly empty —
      measured in a live sandbox at 4KB of database against 2.1MB of log. The
      `-shm` is a rebuildable index SQLite regenerates from the `-wal`, and
      SQLite says not to move it between machines: a stale one is worse than
      none. `tests/test-codex-state.sh` asserts both directions.
    - **`CODEX_STATE_KEEP` is an allowlist.** `sessions/`, `history.jsonl`,
      `session_index.jsonl`, plus the databases. `auth.json` and `config.toml`
      stay behind because the host supplies fresh copies during recreation.
      Everything else — `thread-writer-locks/`, `shell_snapshots/`, `tmp/`,
      `installation_id` — stays behind. Note this is the *opposite*
      shape from the `~/.claude` upload in `upload_config()`, which is a
      denylist of `rsync --exclude`s: what a sandbox produces is open-ended, so
      naming what to rescue is safer than naming what to drop.
    - **The filter reports failure on an empty source.** Otherwise an empty
      `~/.codex` stages an empty upload over the real one on the next create.
    - **`codex_state_filter()` is split out of the download** purely so
      `tests/test-codex-state.sh` can drive it against a fake tree; the
      download needs a live sandbox, the filtering does not.

24. **Gitignored files: repos keep them, config drops them.** Two opposite
    rules, and copying either onto the other path is the regression.
    - **Repos (`--upload --force`, `--download --force`, context files on
      `--refresh`) move everything but `.venv`.** A repo is a working copy:
      untracked build output, local notes, and host-gitignored
      `pr-context.md`/`open-prs.json` must round-trip. The default
      upload/download move only changed paths (gotcha 16), under the same rule. That is why every repo/context upload passes
      `--no-git-ignore` (without it openshell filters through
      `git ls-files --exclude-standard`), and why neither the staging rsync,
      the in-sandbox `tar`, nor the host rsync on download may learn a
      gitignore filter. `tests/test-repo-gitignored-transfer.sh` breaks each
      of those four ways.
    - **Config (`~/.claude`, Codex `plugins`/`skills`, via `upload_config()`)
      drops what git ignores.** Those rsyncs run `-L` (policy gotcha 8), which
      follows a skill symlinked to its own checkout, and that checkout's
      gitignored `.tmp-worktrees` (hundreds of MB) rode into every sandbox on
      every create and `--refresh --all`. `git_ignored_excludes()` asks git per
      work tree for untracked ignored paths. Rsync's own
      `--filter=':- .gitignore'` is the attractive wrong fix, tried and
      measured: `~/.claude/skills/.gitignore` (written by `link-skills.sh`)
      lists every linked skill, so it dropped all of them, and it has no
      `!negation`, so a plugin clone's committed `.claude/agents/` went too.
      Hence two rules in `git_ignored_excludes()`: tracked files always ship,
      and an ignored path that is a symlink still ships.
      `tests/test-refresh-staging.sh` carries both traps in its fixture.

25. **OpenCode uploads the host's live config, minus the boundaries, on
    `work` only.** The rest of the file travels because it is the only source
    for the host's model, provider, agents, and instructions choices; the
    dropped keys are host boundaries that would be wrong in here.
    **The theme and the selected model are not in `opencode.json`**, which is
    why a sandbox used to launch on the default theme and default model:
    V2 keeps theme and keybinds in `<config>/cli.json` and the selected model,
    its variants and its recents in `<state>/model.json`. Both are staged from
    the same function and uploaded with the config, the model through a second
    `.local` upload (gotcha 20 makes it a merge). Pre-V2 hosts have `tui.json`
    plus `kv.json` instead, and those ship only when `cli.json` is absent — the
    sandbox's own migration rewrites `cli.json` from them, so shipping both
    would let the older file win. A preferences or model file that cannot be
    parsed is exit 2 like the config, never "nothing to ship".
    The `harness-guards.js` plugin is not uploaded: it shells out to
    `harness_guards`, a host pip dependency installed nowhere in the image, and
    fails closed when it cannot run. The `plugins` array is dropped with it
    because those entries fetch packages, and a scoped npm install cannot
    complete in a sandbox (Containerfile). `AGENTS.md` is not uploaded;
    `harness-wrapper.sh` symlinks the sandbox system prompt over it.
    **No credential file is uploaded, and env-injecting keys are dropped.** The
    filter removes the host's permissions, policies, plugins, top-level `env`,
    and inline provider keys (`providers[].settings.apiKey`); a config cannot
    patch env in beside the operator's `OPENSHELL_SANDBOX_` exports.
    `providers[].env` stays — it names the env var a provider reads. Provider
    keys are expected from the environment, as prefixed exports. Session
    credentials and history stored in OpenCode's database survive `--recreate`
    through `download_opencode_state()` / `upload_opencode_state()`. GitLab
    `auth.json` does not: V2 keeps `opencode auth login` credentials in the
    database, but `@opencode/cli-linux-x64@2.3.0` also reads and refreshes
    GitLab credentials from `~/.local/share/opencode/auth.json`, and the state
    filter drops that file, so an in-sandbox GitLab login is lost on recreate.
    `tests/test-opencode-config.sh` covers the config filter;
    `tests/test-opencode-state.sh` covers the state filter.

## Settled, do not re-evaluate

- **screen and tmux were tested and rejected** for session persistence — both
  mangle Claude Code's TUI through their terminal emulation layers. `dtach`
  only, one socket per harness at `/sandbox/.dtach-<harness>`, requires
  `/dev/pts` in policy `read_write`. See
  `knowledgebase/containers/terminal-multiplexers-in-sandboxes.md`.
- **rsync over `sandbox exec` was tested and rejected** as a delta transport —
  `openshell sandbox exec` buffers stdin until EOF rather than streaming it, so
  rsync's bidirectional protocol deadlocks in both directions. On push the file
  list and changed bytes go out on the rsh stdin, and the remote command is not
  launched until that stdin closes; on pull the local receiver holds stdin open
  for the remote's checksums. Measured on a live sandbox: two bytes written 2s
  apart arrived 1.2ms apart at the far end, and `rsync -avn -e <wrapper>`
  hung past a 15s timeout. The documented 4MB stdin cap (policy gotcha 9) is
  the same buffering. Transfers stay tar-based — `tar --newer` for the delta,
  `--force` for the full mirror (gotcha 16). Do not build an rsync transport,
  add an `-e` wrapper, or treat exec as a pipe for any protocol.
- **`.claude.json` and `.credentials.json` are both required** to preserve
  OAuth across `--recreate`. See
  [knowledgebase: oauth-tokens](https://github.com/jewzaam/knowledgebase/blob/main/claude-code/oauth-tokens.md).
- **OpenShell names are `sb-<12 hex>`, random, stored in `manifest.json`**,
  because OpenShell enforces a 19-char limit (DNS label: 19+2+19+2+19=61 < 63).
  Minted by `init_manifest()` / `mint_openshell_name()` (scripts/lib.sh), which
  asks the gateway what is taken — so creating a sandbox, scode included,
  needs the gateway up (`--dryrun` does not ask). Tests that create opt into
  `fake_openshell_list` (`tests/isolate.sh`). The manifest's
  `.openshell_name` is the only source: no manifest, or no field, is an
  error everywhere (`resolve_openshell_name()`), never a fallback.
  **Do not derive it from the sandbox name or any other key:** `--rename` keeps the
  container's name, so a derived one made create foo → rename to bar →
  create foo resolve to bar's container (`--ensure` connected into it,
  `--delete foo` deleted it). `tests/test-rename.sh`,
  `tests/test-manifest-timing.sh`.
- **`--ref pr/N` checks out through `gh pr checkout`**, so the branch is the
  PR's own head ref with a real upstream — a `git fetch pull/N/head:pr-N`
  branch has none, and reads as local-only to anything watching the checkout.
  The sandbox is still named `<repo>-pr-N`; only the branch changed. The
  refs/pull fetch remains as the no-gh/no-network fallback.
- **Context generation detects PRs from git, not manifest.** `generate_repo_context()`
  runs `gh pr view <arg>` on the host, where `<arg>` is the branch name, or the
  number when the branch is a fallback `pr-N` or its upstream is
  `refs/pull/N/head` (how `gh` records a fork PR — the head ref lives in the
  fork, so the name means nothing in the base repo). Manifest ref is updated to
  match, not the other way around. Switching branches locally and re-uploading
  regenerates context automatically.
- **Context files are separate, and discussion is separated from
  requirements.** `pr-context.md` (PR metadata + description),
  `jira-context.md` (linked Jira issues: description + Acceptance Criteria),
  `open-prs.json` (all open PRs, structured). Never combined.
  Comments live in their own files — `pr-comments.md` (conversation comments,
  review summaries, inline review comments) and `jira-comments.md` — so the
  uploaded prompt can say "do not read unless handling feedback", keeping them
  out of a working session's context entirely. Mixing them into the
  authoritative files would make that gate impossible. Both carry a banner
  saying they are discussion, not requirements; bodies are copied verbatim.
  All three PR comment sources are paginated `gh api` calls (issue comments,
  reviews, inline comments) — never `gh pr view --json`, whose internal paging
  is unverified and could silently cap a busy PR — and a failed fetch is
  written into the file as unavailable rather than left empty. Inline comments
  are grouped under the review they belong to (`pull_request_review_id`): on a
  normal PR every review with an empty body holds its text there, so listing
  the two separately produced a wall of empty review entries. A comment no
  review claims still gets its own section rather than being dropped.
  Each inline comment is tagged `— resolved` / `— unresolved` from one
  GraphQL `reviewThreads` call; REST has no such field. A failed GraphQL call
  costs the tags, not the comments.
  `tests/test-pr-context-comments.sh` and `tests/test-jira-flag.sh` cover it.
  `open-prs.json` is generated by
  `scripts/format-open-prs.py <org/repo>` — bot PRs are one-line entries,
  human PRs include files changed, base branch, merge state.
- **A gh failure is not evidence about the PR.** `gh pr view` exits 1 both for
  "no such PR" and for a 502, and the "no such PR" branch deletes
  `pr-context.md` and `jira-context.md`. `gh_pr_view_json()` returns 2 only
  when gh actually answered (`no pull requests found` / `Could not resolve`);
  anything else is 1 and the existing files are kept.
- **Only `gh pr checkout` retries** (`GH_RETRY_ATTEMPTS`, default 3, delay
  doubling from `GH_RETRY_DELAY`, default 2s). It decides what code is in the
  sandbox and runs once per repo at create time. Context generation runs on
  every upload for every repo, so a backoff there multiplies: with GitHub
  down, retrying `gh pr list` alone made a multi-repo upload take 3x as long
  for data that is optional. `tests/test-gh-retry.sh` asserts the one-call
  ceiling during an outage.
- **`open-prs.json` is always written for a GitHub repo, and is debounced.**
  No open PRs is `{"prs": []}`, not a missing file — absence used to mean
  "none", "gh failed", and "not GitHub" at once. `gh pr list --json files` is
  the slowest call in an upload and runs per repo, so a file younger than
  `OPEN_PRS_TTL_MINUTES` (default 60) is reused; set it to 0 to force. The
  debounce reads the file's own mtime, so the file must be written on every
  fetch. A failed fetch writes `fetch_error` + `fetch_error_at` into the file
  (keeping any real `prs` already there) so the failure is debounced like a
  success — these failures are repo-pinned, and a repo gh cannot read would
  otherwise burn a doomed call on every upload forever.
- **`scode` accepts Jira URLs.** `scode https://...atlassian.net/browse/KEY-123`
  fetches issue context into `jira-context.md`, creates a no-repo sandbox named
  `key-123` (lowercased).
- **`scode` accepts multiple PR URLs.** `scode PR_URL1 PR_URL2` for multi-repo
  review. Each becomes a `--repo`/`--ref` pair; sandbox named after first PR.
- **The whole `settings.json` `env` block is stripped for every profile**, by
  `scripts/strip-settings.py`. The only env path into a sandbox is the
  operator's `OPENSHELL_SANDBOX_` exports (`docs/environment-variables.md`); a
  settings file that patched its own env would be a second, unlisted one.
  `tests/test-strip-settings.sh`.
- **Credentials and provider settings are operator-supplied, not captured.**
  `ANTHROPIC_BASE_URL`, `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY`,
  `ANTHROPIC_API_KEY`, the Jira names, bound-provider keys and every tool
  setting arrive only as exported `OPENSHELL_SANDBOX_<NAME>`. There is no
  per-profile capture list; the profile decides policy and file uploads, not
  env. The one exception is `ENV_EXCLUDE_PERSONAL` in `site.env`: on
  personal/home, exports whose unprefixed name matches that ERE are dropped,
  so a shell exporting work credentials for every create does not leak them
  into a sandbox `validate-profile.sh` asserts is clean.
  `tests/test-claude-provider.sh`, `tests/test-sandbox-env.sh`.
  The provider URL still has to be reachable: it works through the bound
  provider profile (`PROVIDER_PROFILES_WORK`), so a host that unbinds that
  provider from Codex loses Claude's path to it as well —
  `validate-profile.sh` probes `ANTHROPIC_BASE_URL` and fails loudly rather
  than letting Claude fall back to the blocked api.anthropic.com.
  **`CLAUDE_CODE_USE_VERTEX=0` is required alongside the URL** and must be
  exported prefixed with it. Claude Code treats the variable's *presence* as
  "use Vertex": unset, the TUI ignores `ANTHROPIC_BASE_URL` and dials the
  blocked api.anthropic.com (`Failed to connect ... ECONNREFUSED`, exit 1)
  while `claude -p` succeeds — measured on the host and in a sandbox.
  `validate-profile.sh` asserts the value in both directions (`0` with a
  provider URL, `1` without) instead of just checking that it is set.
  **`.claude.json` is seeded, because the TUI checks Anthropic reachability
  before it reads the provider URL.** A provider sandbox with no
  `~/.claude.json` dies in the TUI (`Failed to connect to api.anthropic.com:
  ECONNREFUSED`, exit 1) while `claude -p` in the same shell works — the
  headless path skips that gate. The CLI skips it too once onboarding is
  complete and the key is approved; `seed_claude_json()` (called from
  `upload_config()`, so create and refresh both) reads
  `OPENSHELL_SANDBOX_ANTHROPIC_BASE_URL`/`_ANTHROPIC_API_KEY` — the prefixed
  pair the sandbox will actually see — and writes exactly those two fields:
  `hasCompletedOnboarding: true` and
  `customApiKeyResponses.approved: [<last 20 chars of the key>]`,
  which is the CLI's own format on the host. It is **merged** with
  `jq -s '.[0] * .[1]'`, never written over: the file carries `projects`,
  `numStartups` and session state, and `--recreate` restores a copy through
  `upload_claude_state()` — a sandbox restored from a broken file is repaired
  rather than left failing. `validate-profile.sh` asserts
  `hasCompletedOnboarding` on the provider path; `tests/test-claude-seed.sh`
  pins the contents, the 20-character tail, and the merge.
- **Personal and home set `--model opus[1m]`** in the sandbox
  `harness-wrapper.sh`, off `$SANDBOX_PROFILE` from `/sandbox/.env`. Not off
  manifest.json — that is uploaded by `upload_static()` and used to lose the
  race on a first create, silently starting personal sessions on the default
  model. `.env` carries `SANDBOX_PROFILE` for every profile, not just the
  credential-less ones: `validate-profile.sh` cannot tell home from personal
  without it, and `sandbox.sh` folds it into `OTEL_RESOURCE_ATTRIBUTES` as
  `sandbox.profile`.
- **`advisorModel` is derived in `harness-wrapper.sh`; do not move it into
  `strip-settings.py`.** That file is the attractive wrong place because it
  already drops `ANTHROPIC_DEFAULT_*`, but the host knows the profile and not
  the model — the wrapper picks that — so deriving there puts the mapping in
  two files with nothing checking them (gotcha 4). Nor is inheriting the
  host's value enough: it can be *weaker*, not just stale, since a host on
  haiku sets an advisor of sonnet and a sandbox pinned to opus would then
  review itself with a smaller model. There is no `--advisor` flag (checked
  against claude 2.1.269), so settings.json is the only way in.
  `tests/test-advisor-model.sh`.
- **`/sandbox/.env` has two sources; `config/bashrc` is container policy.**
  `.env` carries the operator's exported `OPENSHELL_SANDBOX_<NAME>` values
  (written as `<NAME>`) plus the OTEL identity block — collector address,
  which machine and sandbox this is, and the `OTEL_RESOURCE_ATTRIBUTES`
  assembled from them. Nothing is captured from the host env by name; a
  credential or setting arrives only through the prefix. How the agent behaves
  in here — telemetry toggles, exporters, intervals, log detail — lives in
  `config/bashrc` and is never captured from the host env, so a host preference
  cannot silently change a sandbox. Both halves have to be inherited, not sourced by a
  launcher: `bin/claude.env` held the policy and only `harness-wrapper.sh` read
  it, so a bare `claude` came up with an endpoint and telemetry off; the
  attributes were assembled there too, so every review-orchestrator sub-agent
  reported with no identity at all. The `/sandbox/bin/claude`, `codex` and
  `opencode` PATH shims are owned by this repo (`bin/`), not staged from
  claude-otel-stack: in here they set no telemetry, only tag headless runs,
  fill a missing codex `project`, and force each harness's danger flag
  (`--dangerously-skip-permissions`, both Codex bypass flags, `--auto`).
  Renaming or moving `/sandbox/.env` breaks the codex `project` inheritance. `docs/environment-variables.md` has the full
  chain and the evidence that Claude Code strips `OTEL_*` from the env it hands
  to tool subprocesses.

## OpenShell Policy Gotchas

Hard-won, and referenced by number from `sandbox.sh` and
`docs/configuration-model.md` — do not renumber, simplify, or remove:

1. `binaries: [{ path: "*" }]` does NOT match all paths. Use `{ path: "/**" }`.
2. `access: write` is not valid. Valid: `read-only`, `read-write`, `full`. Invalid values silently deny.
3. `*.example.com` matches one subdomain level. Use `**.example.com` for multi-level.
4. `/sys` must be in `filesystem_policy.read_only` or `getifaddrs` fails (Node.js).
5. `sandbox connect` does not accept `-- COMMAND`. Use `sandbox exec --tty`.
6. `sandbox create` with `-- COMMAND` hangs on podman driver. Create in background, poll, use `exec`.
7. `--upload` on `sandbox create` is unreliable. Use `sandbox upload` after creation.
8. `sandbox upload` preserves symlinks as-is. Resolve with `rsync -rL` before uploading.
9. `sandbox exec` stdin pipe is limited to 4MB.
10. OpenShell overwrites `/sandbox/.bashrc` during `sandbox create`. Re-upload after creation.
11. `sandbox upload` treats destination as parent directory. Uploading `foo` to `/sandbox/` creates `/sandbox/foo/`.
12. `sandbox upload` of a single file to a directory replaces the directory contents. Upload the parent directory instead (e.g. `upload bin/ /sandbox/` not `upload bin/file /sandbox/bin/`).
13. All traffic goes through OpenShell's HTTP/1.1 CONNECT proxy. gRPC (HTTP/2) cannot traverse it. Use OTLP HTTP (`http/protobuf` on port 4318) instead of gRPC (port 4317) for telemetry.
14. Policies can be hot-updated on running sandboxes: `openshell policy set --policy <file> <name>`.
15. `host: "**"` rejected by L7 validation — "host wildcard matches all hosts; use specific patterns like `*.example.com`". No match-all host wildcard supported.
16. TLD wildcards (`*.com`, `*.org`) rejected — "TLD wildcard not allowed; use subdomain wildcards like `*.example.com` instead".
17. `openshell policy set` returns exit 0 even when L7 validation fails. Policy application is async. Check `openshell policy list <name>` for `Failed`/`Loaded`/`Effective` status. `sandbox.sh --policy` handles this automatically.
18. OpenShell injects `ALL_PROXY=http://10.200.0.1:3128` and lowercase `http_proxy`/`https_proxy`/`no_proxy` into sandbox processes. `ALL_PROXY` overrides user-set `HTTPS_PROXY`. Must unset `ALL_PROXY` and set lowercase variants to override.
19. `host.containers.internal` resolves to `169.254.1.2` but is NOT directly reachable from sandbox. All traffic forced through L7 proxy at `10.200.0.1:3128`. Cannot bypass the proxy for direct host access.
20. `sandbox exec` connections drop during idle. No gRPC keepalive configuration exposed. Workaround: background ENQ keepalive in the exec bash command.
21. `openshell sandbox exec` requires `--name` flag. The sandbox name is not positional for exec. Pattern: `openshell sandbox exec --name "$name" "${GW_FLAG[@]}" -- command`.
22. A policy endpoint needs both `protocol: rest` and `enforcement: enforce` for CONNECT to work. Omitting them (e.g. for intended L4-only passthrough) forwards an absolute-URI `GET` to that host:port but returns 403 on `CONNECT` to the same host:port. Match every working endpoint in `policies/` — both fields are always present together.
23. The proxy resets any request whose path contains `%2f` or `%2F`, so **no scoped npm package can be installed from inside a sandbox**. Measured against `registry.npmjs.org` with the `npm-readonly` block in force: `/express` → 200, `/@openai/codex` → 200, `/@openai%2fcodex` → connection reset (curl exit 56, `%{http_code}` 000). npm always encodes the scope separator, so `npm install @scope/pkg` fails with `ECONNRESET ... socket hang up` and reads as a flaky network. Every scoped tool has to be baked into the Containerfile. The image build runs on the host and is not subject to this.

24. **Go resolves modules through the public proxy only.** The `golang-readonly` block reaches `proxy.golang.org` and `sum.golang.org`, nothing else, so a `go.mod` that needs a private module or a run with `GOPROXY=direct` fails on the VCS fetch — GitHub is not in any policy. Vendor the dependency on the host, or add the host it fetches from. The toolchain itself is baked (`COPY --from=golang`), with no C compiler beside it: cgo is off, and a package importing `"C"` cannot build in here.

25. `openshell sandbox exec` rejects any single command argument longer than 32768 bytes: `× code: 'Client specified an invalid argument', message: "command argument 4 exceeds 32768 byte limit"` (N is the 0-based index of the argument after `--`). Observed with a ~36 KB script passed as an argument to `bash -c`. Put large content in a file with `openshell sandbox upload` (upload a directory, gotchas 11 and 12) and pass only the path. `scripts/pr-autoreview.py` `upload_recipe()` does this.

26. Killing the local `openshell sandbox exec` client (SIGTERM/SIGKILL of the host process) does not stop the command running inside the sandbox; it runs to completion. Observed: a recipe started over exec kept running after the host runner was stopped. Anything that must survive or be stopped has to be managed inside the sandbox — `scripts/pr-autoreview.py` runs recipes detached with `setsid` and polls an exit-code file; stopping the sandbox is what kills them.

27. Inside a sandbox, killing a process group (`os.killpg`, `kill -- -PGID`) fails with EPERM ("Operation not permitted"), while `os.kill` on a single pid works. Kill a tree by walking `/proc` parent links (`scripts/pr-autoreview.py` `_kill_tree`). Measured in-sandbox.

## Other gotchas

- **`render_codex_config()` copies top-level keys line by line.** A multi-line
  string is therefore special-cased: `developer_instructions` is printed with
  its whole body, not just the first line. Adding another multi-line top-level
  key without the same branch silently truncates it. `tests/test-render-codex-config.sh`
  asserts the instruction slot survives and the result is valid TOML.
- **`yq` in the image is the kislyuk build (pip), not mikefarah/yq (Go).**
  Filters are jq syntax. The two share a name; the expression language differs.
- **Bash `$()` strips trailing newlines.** Building `.env` content with
  `printf '%s=%q\n'` inside `$()` loses the final newline — append `$'\n'`
  outside the substitution.
- **Debian apt is reachable but cannot install system-wide.** No `sudo`, `/usr`
  is read-only, `/var` is in neither filesystem list. Download-and-extract to
  `/tmp` works; the recipe is in `config/sandbox-claude.md`. The point is
  discovery — find a package, prove it, then add it to the Containerfile.

## Reboot Recovery

Two things break after a host reboot:

1. **Rootless-netns is stale.** Pasta's rootless network namespace references
   interfaces from the previous boot. Run `scripts/reset-rootless-netns.sh`
   before starting the gateway.
2. **Sandbox JWTs may be expired.** The gateway now mints `exp=0` tokens, so new
   sandboxes need nothing. For older ones, `scripts/mint-sandbox-tokens.sh`
   re-mints every errored sandbox.

## Development Workflow

- **Discover the entry points before writing a command.** `make help` lists the
  build/test targets; `scripts/sandbox.sh --help` lists the sandbox modes. Use
  those before reading `lib.sh` or reconstructing a mode in a new command.
1. Edit files
2. `make check` — shellcheck (warnings and up) + the `tests/` self-checks. Same
   two targets CI runs, so a green local run is a green PR.
3. `make build` if Containerfile, `bin/`, or `config/` changed
4. Test with `scripts/sandbox.sh --create test`
5. No rebuild needed for policy-only or env var changes
6. `scripts/sandbox.sh --refresh` pushes config changes without rebuilding

## Standards

- **Docs state behavior; every behavioral claim names the test that proves it.**
  A behavior change updates code, test, and doc together. A claim with no test
  is marked unverified, not stated as fact.
- Shell scripts: `set -euo pipefail`, no semicolons for chaining (use `&&`)
- CLI output: `~/source/standards/cli/conventions.md` § Output — sentence case,
  status at column 0, detail lines indented 4, `⊘` for skipped. openshell prints
  its own `Uploading ...` / `✓ Upload complete` around every transfer, so this
  repo announces only what openshell cannot: why a transfer was skipped.
- Makefile: follows `~/source/standards/build/makefile.md` — `check` is the
  default goal; `test-*` targets are the gate. The standard's Python targets
  (`test-format`, `test-typecheck`, `test-coverage`, `install-dev`) have no
  meaning in a shell repo and are deliberately absent.
- Workflows: `~/source/standards/build/github-workflows.md` — `test` runs
  `make test-unit`, `quality` runs `make test-lint`. Both call Make, never
  duplicate the commands.
- Naming: `~/source/standards/common/naming.md`
- Local config: `~/source/standards/common/local-config-split.md`
- Container tool: podman (not docker). `CONTAINER_TOOL ?= podman` in Makefile
- License: Apache 2.0
