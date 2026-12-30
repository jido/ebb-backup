# Record

## Intended

- The user has defined what they want for the `ebb` backup tool in `README.md`
  (commands and flags spec) but the implementation is very much still to be
  done; they asked whether there is anything useful in the generated skeleton.
- Evaluation scope chosen by the user: the Ollama-generated skeleton only
  (`src/ollama-generated/`), not the hand-written `src/Files.jl` prototype.
  `Files.jl` was excluded from this pass and its verdict remains open.
- Implementation language: Julia, confirmed by the user.
- Storage model: undecided — to be surfaced and decided before building, not
  chosen in this pass.
- First build slice, chosen by the user: MVP of `ebb touch` plus
  `ebb ls` / `ebb restore` / `ebb log`, not the full README surface
  (17 commands and 9 flags, including freeze/merge/clone/push/pull).
- Next step chosen by the user: decide the open gaps, then build the MVP
  fresh, keeping only the skeleton's type names. Build starts only after
  the gaps are decided; no build was started in this pass.
- Recording: the user agreed to hand off to the `record` skill after
  `@think`.

### Intended — second `@think` pass (MVP storage planning)

- New goals the user wants added to the project (not yet edited into
  `README.md`; that edit belongs to a later build phase): the commands
  should be approachable without prior version-management experience, and
  the user experience should be cared for, e.g. flags have a predictable
  effect on the commands. Draft wording proposed in the pass:
  "The commands should be approachable without prior version management
  experience, and the user experience should be cared for (e.g. flags have
  a predictable effect on the commands)."
- Repository location decided (supersedes "storage model undecided" above):
  `.ebb/` at the effective root, discovered upward from the cwd; the
  prompted repository name is stored metadata inside it. A nested
  repository is stored together with the root repository, with an
  indirection from its effective root: a small `.ebb/` directory holding
  pointer config (relative path to its store subdir in the root repo).
  Parent commands stop at the nested boundary and report it.
- One `ebb touch …` invocation is one change. Change descriptions are
  auto-generated only in the MVP. The MVP is single-branch (`main`) with a
  branch-shaped format reserved for later branches.
- Nested-repo creation trigger decided: only with `ebb clone` (cloning
  into a subtree of an existing repository). Touch does not create nested
  repositories. This resolves the previously open creation-trigger gap;
  consequently the MVP has no in-product nested creation until `clone`
  (post-MVP), while the boundary/indirection format is implemented now.
- Format proposal accepted as proposed by the user: snapshot TOML change
  manifests, SHA-256 content-addressed blob store, per-repo object stores
  for nested repos, atomic write-once files, relative paths with `/`
  separators, branch-shaped head pointers. The proposed defaults in that
  proposal were accepted as assumptions: touching an unchanged file
  creates no change; touching an explicitly named missing file errors;
  empty directories are not backed up; the executable bit is stored;
  symlink entries store their target; inapplicable flags warn and
  continue; errors and `ls` statuses in plain words.
- `src/Files.jl` is superseded by the accepted format (to be discarded or
  retired at build time); only the `.ebb` name and random-id idea carry
  over from it.
- Next step chosen by the user: another `@listen` pass after recording.
  No build was started in this pass.
- Recording: the user again agreed to hand off to the `record` skill.

### Intended — third `@think` pass (Git-style change hash)

- Question raised by the user (via `@listen`, then `@think`): should ebb,
  following Git's lead, store an update to a branch as a Git-style hash,
  given that making changes to the history is not a goal in ebb? The user
  was also thinking of storing the current state of the tree to a file and
  versioning it. The user clarified "repo hash" meant a Git-style
  (change) hash.
- Hash scope decided: the change hash covers the snapshot entries and the
  parent change hash, excluding timestamp and description — so editing a
  description later (`ebb edit`) does not rewrite identity, and identical
  re-backups dedup. Timestamp, description, operation records and merge
  annotations are envelope/annotation, outside the hash.
- Hash role decided: the hash is the primary identity of a change,
  superseding the numbered-primary format accepted in the second pass
  (`changes/000001.toml` naming and `head current_change = N` are
  superseded). Sequential numbers remain as the derived, user-facing
  layer (absolute from genesis, by walking the parent chain), as required
  by the approachability goal and the numeric `--changes` /
  `branch@change` interface.
- Current-state file purpose as told by the user: mainly to track
  fs-like changes — renaming a file, adding or deleting it — and
  potentially to record per-file merge choices (keep left/right, auto
  merge). Role adopted: a derived `.ebb/current.toml`, rewritten
  atomically on each successful touch, carrying the head change hash and
  snapshot entries, validated against head and rebuilt from the head
  snapshot if stale or missing. The authoritative record of operations
  and merge provenance lives in the change envelope / resulting change,
  not only in the current-state file.
- Assumptions accepted with the design: SHA-256 throughout; genesis
  parent is the empty/zero hash; entries sorted bytewise by stored
  `/`-separated path; one TOML file per change named by its hash
  (`changes/<hash>.toml`) with the hash redundantly stored inside (not
  part of its own input); the exact canonical hash-input encoding is to
  be specified in the format documentation at build time and must never
  be the TOML file bytes.
- No build was started in this pass.
- Recording: the user again agreed to hand off to the `record` skill.

### Intended — fourth `@think` pass (counting from the latest)

- The user stated the opinion that changes should be counted from the
  latest, and asked whether versioning `current.toml` can speed up that
  count, since versioned current-state snapshots can tell which files
  were touched in each change.
- Counting semantics clarified and decided: `--changes` counts back from
  the latest (the speed-up target is the per-path count — only changes
  involving the given path count); absolute change numbers from genesis
  stay as the stable identity layer for `log` and `branch@change`.
- Versioned-`current.toml` role was left undecided by the user and
  compared in the pass. Decision adopted: touched lists plus a derived
  per-path index. Each change records its exact `touched_paths` as a
  small separate list (annotation outside the change hash, computed from
  the parent snapshot diff at touch time), and a derived, head-stamped
  per-path index (path → ordered change hashes involving it) provides
  O(1) nth-from-latest per-path counting. No duplicate versioned
  `current.toml` archive is kept: the hash-named change objects already
  are the versioned snapshots, and the single derived `current.toml`
  stays as adopted previously.
- Optimisation adopted with the semantics: `branches/main/head.toml`
  stores the branch depth alongside the head hash (same atomic rename),
  so an ancestor's absolute number is `depth − distance walked back`,
  with no walk to genesis needed.
- Next step chosen by the user: pause here after recording. No build,
  `@listen`, or further `@think` pass was started.
- Recording: the user again agreed to hand off to the `record` skill.

### Intended — fifth `@think` pass (revisiting `@look` gaps)

- `log` default decided by the user: if `--changes` is not passed, prompt
  asking whether to log everything (the default) or just a few changes.
  Refinements added by the user when adopting the fix scope:
  `ebb --show log` should calculate the number of changes it would
  display and report that count instead of listing the changes; and the
  `--auto` flag is the suitable mechanism for non-interactive use — the
  earlier proposed different behaviour based on stdin being a tty is
  cancelled. Resulting `log` behaviour: `--changes N` limits to the
  latest N matching changes; `--auto` logs everything without prompting;
  `--show` reports only the would-display count; otherwise prompt
  (empty/EOF/`all` = everything, a number = that many), with `--auto`
  accepting the default answer as everywhere else.
- Initial directory touch decided: strict uniform rule (a plain directory
  argument only ever affects already-backed-up files), with the
  refinement that an initial `ebb touch .` creates the repository and
  backs up nothing else. The build's initial-repo direct-files special
  case is to be removed.
- Restore untracked-deletion scope confirmed: untracked working files are
  deleted only when the scope is widened with `--files`/`--all`; tracked
  files absent from the target snapshot are deleted within scope.
- Per-path `--changes` target state confirmed: the entry as of the Nth
  change involving the path, counting back from the latest (N=1 is the
  current backed-up content). This resolves the previously unconfirmed
  off-by-one interpretation.
- Remaining `@look` recommendations adopted by the user ("other
  recommendations are ok"): wire the derived `current.toml` cache up
  (validated against head, rebuilt on mismatch) rather than removing it;
  warn-and-continue for inapplicable flags per command (`--from` on
  `touch`, `--tree`/`--files`/`--all` on `log`); write `FORMAT.md`
  documenting layout, canonical hash encoding and index realisation,
  with an optional reserved per-entry `merge` field documented rather
  than populated; delete `src/Files.jl` and `src/ollama-generated/` in
  the fix build; drop the unused nested-repo registry writes from root
  `config.toml`; guidance message when a touch expands to nothing; tests
  pinning all of the above decisions.
- Next step chosen by the user: pause here after recording. No fix
  build was started.
- Recording: the user again agreed to hand off to the `record` skill.

### Intended — sixth `@think` pass (multiline messages, piped edit, object fan-out)

- Multiline messages decided: editor- and stdin-entered messages may span
  multiple lines. Line breaks are preserved (only outer whitespace/blank
  lines stripped; CRLF normalised), not collapsed; storage encodes them
  safely (TOML string) so display can reproduce multiple lines. `ebb log`
  shows user-message changes as spaced, indented multi-line blocks, while
  no-message (auto-generated) changes remain one-liners.
- Piped message for tools decided: the existing positional pattern
  argument to `edit` must not conflict, so the message instead arrives on
  stdin. `ebb -u edit` (`--auto`) reads stdin to EOF as a multiline
  message and does not treat it as an `--auto` prompt; batch editing is
  disabled in that mode (single target: selected change, or newest
  pattern match), and a stop logs how many further matches remain. This
  supersedes the built `--auto` edit behaviour of keeping every
  description.
- Batch continue prompt decided: in editor/inline pattern batch editing,
  after each edit a continue prompt defaults to no; `--auto` selects that
  default and stops after the first edit. When stopping, the command logs
  that more changes matched the filter.
- Object fan-out decided: move from 2-hex to 2×2 nested directories
  (`objects/<2>/<2>/<rest>`, 4 hex digits total, lazy creation), keeping
  per-repository object stores (root and nested stores are not combined)
  and a legacy 2-digit read fallback in blob lookup; writes always use
  the new layout.
- The user then chose: record this pass and build this increment now.

### Intended — seventh `@think` pass (code robustness review)

- The user looked at the code and criticised four points: `GENESIS = repeat("0", 64)`
  is a plausible SHA-256 value (suggested empty or `"*"`); literal `"/"` path
  separators raise portability doubts; `atomic_write` is not atomic against
  concurrent executions because its temp name is fixed, so a separate temp
  location with a deterministic name does not help; `disk_label` is not
  locale-aware, to be improved later.
- My views: agree genesis should not look like a hash (the code already
  tolerates `""` as a second spelling, so collapse to one); the `/` literals
  operate on canonical `/`-normalised stored paths as mandated by FORMAT.md
  and are intentional, while real portability gaps are Windows rename
  semantics, symlinks/chmod and `absnorm`; the atomicity complaint is valid
  at file level (unique same-directory temp names fix it), while
  transaction-level locking remains out of scope under the single-user
  assumption; `disk_label` locale scraping is deferrable, and its Linux
  `findmnt -no LABEL` branch has a bare-label bug (no marker matches).
- Choices made by the user: genesis sentinel is the empty string `""`;
  unique temp names only (no locking); keep `/`-separated stored paths;
  build these fixes plus the Linux bare-label fix in this pass.
- Recording: the user agreed to hand off to the `record` skill.

## Think

Verdict: almost nothing executable in the Ollama-generated skeleton is
useful. It is a vocabulary sketch, not a codebase; realistically under 10%
of its lines would survive verbatim (names and the touch/restore flow
shape). The directory contains two divergent skeletons sharing almost no
code: `ebb.jl` plus five struct files (in-memory; `touch`/`cp`/`restore`
sketches) versus `commands.md` (filesystem-ish outline; `touch`/`ls`/`cp`
only, `.ebb_repo`, ArgParse/FileIO). At most one outline's shape can be kept.

Salvageable residue:

- Type names as starting vocabulary: `Repository`, `Branch`, `Commit`,
  `Directory`, `File`.
- The `ebb.jl` flow shape: touch = find-or-create + push a revision;
  restore = find latest commit touching the file. Shape only — no
  filesystem, path, or content handling exists.
- `backup_status` flags gesture at what `ebb ls` must show, but a single
  `Bool` cannot express backed-up / modified-since-backup / not-backed-up /
  deleted.
- `commands.md`'s per-command file split (`commands/touch.jl`, `ls.jl`,
  `cp.jl`) as a layout idea; the files themselves do not exist.

Gaps — unresolved, parked for decision before building:

- Storage/persistence model (explicitly undecided): where revisions live
  (`.ebb/` vs `.ebb_repo`), on-disk layout, metadata format, current-change
  pointer, copy vs symlink vs content-addressed. Ollama structs keep
  `File.content::String` in memory only; nothing persists between runs.
  The hand-written `src/Files.jl` prototype embodies the opposite (disk)
  model and must be explicitly reconciled or superseded before a build, or
  the tree will carry two competing models.
- Repository discovery and naming: README prompts for a repository *name*;
  `commands.md` asks y/n and ignores names; `get_repo_dir()` is broken.
  Upward search from cwd, nested repos, what the name is for, and
  `--opt-out`/`--auto` behaviour are unspecified.
- Change model: README implies numbered changes per branch
  (`--from <branch@change>`, per-path `--changes` counting) with editable
  descriptions (`ebb edit`). The skeleton's `Commit{hash,author,message}`
  has no number, timestamp, parent, or branch pointer; `Branch` has no
  frozen flag, parent, or current-change index. Whether `touch` prompts
  for a description, and whether touching an unchanged file creates a
  revision, is unspecified.
- CLI definition: examples put global flags before the command
  (`ebb --all touch .`, `ebb --from main --sync update`); neither skeleton
  parses anything. Directory-argument semantics (`--tree`/`--files`/`--all`;
  directory arg to `touch` only affects already-backed-up files) have no
  implementation sketch.
- MVP command semantics: `ls` output format/statuses undefined; `restore`
  sketch never writes content back, lists modifications, asks confirmation,
  or deletes files added since the revision; `log` exists nowhere in the
  skeleton.
- Acceptance criteria/tests: no `Project.toml`, tests, or entry point. The
  MVP round-trip (touch → modify → ls shows modified → restore → log shows
  the change) is not written down anywhere.

Assumptions:

- Confirmed by the user: Julia; Ollama-only evaluation; MVP scope
  `touch` + `ls`/`restore`/`log`.
- Unvalidated: "change" ≈ `Commit` (README never uses that word); an
  `author` field is needed (README never mentions one — likely YAGNI);
  the repository marker is a directory inside the working tree; MVP is
  single-user/local (clone/push/pull/merge deferred); no
  atomicity/durability requirement for a crash mid-`touch`.

Obstacles (verified by including a temp copy under Julia 1.12.3; the
repository itself was left untouched):

- Circular types: `Commit.files_changed::Vector{File}` vs
  `File.revision_history::Vector{Commit}` — neither file can be included
  first; both orders fail with `UndefVarError`.
- Missing constructors: only `Commit(hash,author,message)` exists, but
  `Branch` and `ebb.jl` call `Commit()` and `Commit(commit.hash)`.
- Phantom fields/functions: `repository.commit_history` and
  `root_directory.commit_history` exist on neither struct;
  `find_file`/`find_commit` are never defined; `root_directory` is local
  to `main()` but global in `touch`/`cp`/`restore`; `main()` is never
  called; no `module`/`include` in the `.jl` files.
- `commands.md` separately broken: undeclared ArgParse/FileIO,
  `include("commands/...")` files that don't exist, broken
  `get_repo_dir()`, `add_to_repo` skips already-backed-up files (the
  opposite of `touch` updating them), `copy` with no `mkpath`.
- `cp` ignores its target argument: deepcopies the struct into root, never
  touches disk, never does the prompt-at-target behaviour.
- `File.content::String` excludes binary files and loads whole files into
  memory.
- No package scaffolding: no `Project.toml`/`Manifest.toml`, tests, or
  `bin/ebb` entry point; `src/` is not a Julia package layout. Untracked
  `src/Arcdown.adoc` is unrelated worktree noise.

Readiness: not ready to build on this skeleton. Ready to build the MVP
fresh in Julia once storage model, repository discovery/naming, CLI flag
placement, and the change/description model are decided.

### Think — second pass (MVP storage plan)

Information ebb must store (MVP):

- Repository: `format_version`, stable random `id`, prompted `name`,
  created timestamp, nested-repo registry (id → relative path, name).
- Branch (reserved): name, head change number, `frozen` flag, parent
  branch. MVP uses only `main` with `frozen=false`.
- Change: sequential number per branch, UTC timestamp, auto-generated
  description, computed snapshot of entries.
- Change entry: path relative to the effective root, SHA-256 content
  hash, size, kind (`file`/`symlink`), executable bit. Each change is a
  snapshot manifest of the full backed-up set, so restore, `--changes`,
  and per-path counting resolve directly from snapshots (per-path history
  is derived by diffing consecutive snapshots).
- Blob: raw bytes stored content-addressed by SHA-256 under
  `objects/<first-2>/<rest>`, immutable; deduplication and integrity
  checking come from the name itself.
- Nested indirection: nested root holds only `.ebb/config.toml`
  (id, name, root repo id, relative path to its store). Its real store
  lives at `<root>/.ebb/repos/<nested-id>/` with the same layout as a
  root store. Upward discovery: first `.ebb` wins; indirection config is
  followed relative to the nested root so the whole tree can move intact.
- Derived, not stored: working-tree hashes (computed by `ls`/`touch`);
  mtimes are never authoritative.

Format verdict: plain files only — TOML config/manifests (Julia stdlib,
human-readable/editable, no external dependencies), SHA-256 blobs,
write-once with atomic temp-file-plus-rename ordering (blobs, then
manifest, then head pointer; crashes leave only orphan blobs). Rejected
alternatives: Julia `Serialization` (opaque, version-fragile), a database
(opaque, poor replication), JSON (external dependency in Julia, less
human-editable). Snapshot manifests were recommended over delta manifests
for predictable restore/`--changes` behaviour, and the snapshot proposal
was accepted.

Predictable-flag / UX rules proposed and accepted with the format:
global flags always precede the command and mean the same thing wherever
they apply (`--show` preview-only, `--auto` default answers, `--opt-out`
never prompt to create, `--tree`/`--files`/`--all` directory widening
with the nested-boundary stop overriding even `--all`); inapplicable
flags warn rather than silently ignored; auto-generated descriptions are
deterministic and human-readable (e.g. `Backup: Report.doc,
sub/Notes.txt`); `ls` statuses in words (backed up / changed since
backup / not backed up / separate repository); broken nested indirection
produces a plain-language error, never a stack trace.

Remaining gaps and obstacles after this pass:

- The new goals wording is recorded but not yet written into `README.md`;
  that edit happens in a build phase.
- Nested repositories cannot be created inside the MVP (`clone` is
  post-MVP); the format and boundary behaviour are implemented now so
  `clone` can create them later, and a standalone-cloned nested repo
  remains post-MVP work.
- Renaming/moving a nested repo within the tree must update indirection
  and root registry together (commands can re-derive the registry by
  scanning); case-insensitive filesystem collisions on restore must warn,
  not silently overwrite.
- No locking in the MVP: single sequential user assumed; hashing contents
  on every `ls`/`touch` assumed acceptable at MVP scale.
- `src/Files.jl` layout (random-named copies, `<branch>/current/` symlink
  tree, unused digest) is incompatible with the accepted format and is to
  be retired at build time.

Readiness: the MVP storage format is decided and accepted. Building the
MVP (`touch` + `ls`/`restore`/`log`, fresh Julia code) can start when the
user prompts it; in this pass the user chose an `@listen` pass next, so
no build was started.

### Think — third pass (Git-style hash trade-offs, adopted)

Designs compared: (A) numbered snapshot manifests as primary identity
(previously accepted), (B) Git-style change hash as primary identity
with hash-named change objects and head pointing to a hash, (C) numbered
manifests with the Git-style hash kept only as an integrity field.

Trade-offs found: B makes the whole history chain-verifiable
(recompute each change hash from parent + entries), lets identical
(parent, snapshot) changes produced independently converge to the same
identity across repositories (ready-made for later clone/push/pull and
multi-parent merges), and avoids numbering collisions between replicas,
at the cost of a canonical-encoding specification (hash a defined byte
layout of sorted entries — path, blob hash, size, kind, executable bit,
length-prefixed — never TOML writer output, which varies), opaque
hash-named files for novices, and O(history) chain walks to derive
user-facing numbers. C keeps the simple numbered UX but gains no
convergence and only opportunistic integrity. A's manifest identity was
unchecked. B was adopted with safeguards: numbers retained as the
derived user-facing layer (`log` shows number + short hash,
`--changes N` and `--from branch@change` resolve by absolute chain
position from genesis — stable because history is append-only), and
description/timestamp/ops/merge annotations excluded from the hash so
`ebb edit` of a description does not rewrite identity. No-change
detection still compares snapshot entries against the parent snapshot
(a candidate hash with unchanged entries differs from the parent hash).

Current-state file: snapshot diffs alone cannot reliably distinguish
rename from delete+add (both paths present = copy; rename-and-modify
looks like delete+add), so explicit operation records
(`{op:"rename", from, to}` etc.) captured at touch/`mv` time are stored
as envelope annotation outside the hash; for plain `touch` this inference
is heuristic since the rename already happened in the filesystem.
Per-file merge choices (keep left/right/auto) are post-MVP features, but
their authoritative record must be per-entry provenance in the change
resulting from a merge, because a mutable current-state file overwritten
by the next touch would erase the audit trail; a derived current file
may mirror the latest choices for display. Making the current-state file
primary storage ("versioned current file") was rejected: it merely
renames snapshots to versions-of-a-file while losing envelope/parent
structure. Adopted instead: derived `.ebb/current.toml` rewritten
atomically per successful touch (after blobs, change object and head),
carrying the head change hash for validation, rebuilt from the head
snapshot when stale or missing — which also keeps `ls` at O(tree) rather
than O(history).

Remaining gaps:

- The exact canonical hash-input encoding is to be specified in the
  format documentation at build time (proposal in the pass: entries
  sorted bytewise by stored path, length-prefixed fields, SHA-256).
- Counting rule for renames under per-path `--changes` (README: when a
  command is applied to a path, only changes involving that path count)
  — proposed: a rename counts as involving both paths; unconfirmed.
- MVP populates rename/add/delete operation inference at `touch`;
  merge-choice fields are reserved now and populated only with post-MVP
  `merge`/`mv`.
- Orphan change objects (crash after writing the object, before head
  advances) accumulate until a later `--purge`; reachability is defined
  as the parent chain from branch heads.

Obstacles noted: Unicode path normalization (e.g. macOS decomposed
forms) and bytewise sorting must be specified or the same tree hashes
differently across machines, breaking cross-repository convergence;
chain-derived numbering is O(history) per resolution (mitigated for
`ls` by the derived current-state file); nested repositories keep their
change hashes in their own stores, unaffected; case-insensitive restore
collisions must warn rather than overwrite.

Readiness: the MVP format is updated — Git-style change hash primary,
numbers derived, derived `current.toml` — and is implementable without
later migration. Building the MVP can start when the user prompts it; no
build was started in this pass.

### Think — fourth pass (counting from the latest; versioned `current.toml`)

Answer to the user's question: versioning `current.toml` by itself does
not speed up counting from the latest. The hash-named change objects
already are versioned snapshots of the tree state, and diffing
consecutive snapshots is exactly how "which files were touched in each
change" is obtained — archiving separate `current.toml` versions would
duplicate that metadata (blobs remain deduped) for no gain, while a
single overwritten derived `current.toml` cannot answer historical
questions at all. The genuine speed-up comes from representing the
touched information compactly: (A) diffing consecutive full snapshots
while walking back costs O(changes scanned × tracked files); (B) a
`touched_paths` list inside the change TOML does not help in practice
because TOML parsers read the whole file; (C) a separate small
touched-list per change (`changes/<hash>.touched`) reduces the walk to
O(changes scanned × avg touched per change); (D) a derived per-path
index stamped with the head hash reduces per-path counting to a direct
lookup of the nth-from-last involving change, and also serves per-path
`log`. C+D were adopted.

Counting semantics applied: `--changes N` counts back from the latest;
for a path-targeted command only changes involving that path count.
"Involving" is defined exactly by snapshot-entry difference versus the
parent (path present/absent, blob hash, size, kind, executable bit), so
a rename automatically counts as involving both the old and new paths —
independently of the heuristic rename operation annotation. The
interpretation presented and carried with the mechanism decision is
that the target state for `--changes N restore <path>` is the path's
entry as of the Nth involving change counting back (N=1 is its current
backed-up entry), the per-path analogue of whole-tree "second to last
change" snapshots. Absolute numbers are kept cheap under from-latest
counting by storing branch depth in `head.toml` next to the head hash
(same atomic rename; ancestor number = depth − distance), re-derivable
by one chain walk if inconsistent.

Remaining gaps:

- Index realisation to be specified at build time: one whole index file
  (simple, but loaded/rewritten per touch) vs per-path files named by
  path hash (touch rewrites only touched paths; needs a path-key
  encoding, hitting the same Unicode-normalisation specification need
  as the canonical hash encoding).
- The per-path `--changes` target-state reading above was presented in
  the report and the mechanism adopted without a separate explicit
  confirmation of the off-by-one interpretation; flagged here rather
  than silently assumed.
- Index rebuild on head-stamp mismatch (crash, deleted index) is a
  one-off O(history × tracked files) worst case; no locking is needed
  under the single-sequential-user assumption.

Readiness: counting semantics and mechanism are decided and
implementable. Per the user's choice the work pauses here after
recording; building the MVP can start when the user prompts it.

### Think — fifth pass (revisiting `@look` gaps, adopted)

Semantic gaps resolved: `log` without `--changes` prompts (default:
everything; a number limits), with `--auto` as the non-interactive
default-answer path and no stdin-tty behaviour distinction (the tty
idea was explicitly cancelled by the user); `--show log` reports only
the count of changes it would display (after `--changes`, path-filter
and `--from` resolution) instead of listing them. Initial `ebb touch .`
creates the repository (name prompt/auto default) and backs up nothing,
under the strict uniform directory rule; the fix build must also give a
guidance message for empty expansions (e.g. pointing at `--all`).
Restore untracked deletion only under widened scope, and per-path
`--changes` as-of-Nth-involving-change, both confirm the built
behaviour and are now recorded decisions rather than build-time
assumptions; pinning tests are part of the adopted fix scope.

Mechanical gaps adopted as recommendations: wire `current.toml` into
`ls`/`touch`/`restore` reads with stamp validation and rebuild on
mismatch (except under `--show`); per-command inapplicable-flag warning
matrix; `FORMAT.md` as the format specification (layout, canonical
length-prefixed hash encoding with genesis zeros, touched/index/current
semantics, nested indirection, reserved optional per-entry `merge`
field documented for post-MVP merge, parser tolerance for unknown keys);
retire `src/Files.jl` and `src/ollama-generated/` by deletion in the fix
build; remove nested registry writes (scanning + indirection configs
are authoritative). Skeleton type-name deviation accepted as superseded
by later format decisions; no renames.

Remaining minor items for the fix build: exact `log` prompt wording and
invalid-answer handling (plain-language error), and amending the
README/usage `--changes` default wording to document the `log`
exception (prompt with default/all, `--auto` for non-interactive use).

Readiness: all `@look` gaps are decided and scoped for a fix build.
Per the user's choice the work pauses here after recording; the fix
build can start when the user prompts it.

### Think — readiness check (post-fifth-pass)

Verdict: ready to build the fixes. Evidence at check time: recorded
fifth-pass decisions cover every `@look` gap; baseline re-verified
(`julia --project=. test/runtests.jl` → 35/35); `FORMAT.md` and
prototype retirement are scoped fix-build work, not blockers. The only
remaining details are explicitly build-time items from the fifth pass
(exact `log` prompt wording/invalid-answer handling, README `--changes`
default exception wording). Assumption noted: no pre-existing `.ebb`
repositories need migration (MVP is uncommitted working-tree files), so
format v1 can incorporate the fixes from the start. Process note: the
baseline is uncommitted; committing it first is the user's call. The
user then chose: record this verdict (this subsection) and build the
fixes now.

### Think — sixth pass (multiline, piped edit, object fan-out; adopted)

Multiline storage/display: preserve real line breaks in descriptions
(outer whitespace stripped, CRLF→LF, internal blank lines kept); the
TOML writer encodes them safely, the parsed value stays multiline, and
the change hash is unaffected (descriptions are outside it). `ebb log`
prints each preserved line indented for user-message changes; pattern
search runs over the preserved text. This replaces the built
collapse-all-whitespace normalisation.

Piped `edit`: `-u/--auto edit` reads stdin to EOF as the message
(precedence over `$EDITOR`/inline prompt), applies it to a single
target (selected change by default, otherwise latest; with a pattern,
the newest match), and disables batch editing; empty stdin message
keeps the existing description. In editor/inline pattern batch mode,
after each processed match a continue prompt (`[y/N]`, default no)
guards the rest; stopping logs how many matching changes remain
un-edited. `--auto` in batch selects that default (stop after first),
which the stdin mode makes concrete. Replaces built `--auto`-keeps-all
edit semantics.

Object stores: fan-out moves from `objects/<2>/<rest>` to
`objects/<2>/<2>/<rest>` (4 hex digits, lazily created; flat 64k dirs
rejected as mostly-empty). Per-repository stores are kept (root and
nested do not share one objects directory): sharing would dedup across
repos but would couple nested history to the root store, breaking
standalone clone/extraction and complicating future purge reachability;
per-repo stores remain self-contained. Blob lookup gains a legacy
2-digit read fallback; writes use the new layout only. No released
repositories exist, so this is a format-v1 refinement to be documented
in FORMAT.md.

Readiness: all points decided and adopted; the user chose to build
this increment immediately after recording.

### Think — seventh pass (robustness views, adopted)

Genesis sentinel becomes the empty string `""` (no 64-zero hash-shaped
marker anywhere, including the canonical hash input: genesis parent is a
zero-length field). The previously tolerated `""` spellings are now the
single canonical form, removing dual-sentinel checks and the `parent == "" ?
GENESIS : parent` conversion; this is a format-v1 change with no released
repositories to migrate, invalidating earlier change hashes. Stored `/`
separators are kept: all five literal `/` operations act on canonical
`/`-normalised relative paths per FORMAT.md, while filesystem paths use
`joinpath`; Windows rename, symlink/chmod and `absnorm` remain known
portability gaps outside this pass. `atomic_write`, `write_blob` and restore
now use unique same-directory temporary files (`mktemp(dirname(path))`) with
cleanup on error; blob writes avoid forcing over a winning concurrent write
of identical content. This gives single-writer reader-atomicity and removes
predictable temp-name collisions, but not transaction-level isolation
(single sequential user remains assumed). `disk_label` locale-aware
improvement is deferred; the Linux branch's bare-label bug (`findmnt -no
LABEL` output has no marker prefix) is fixed now. FORMAT.md and pinning
tests are updated accordingly.

Readiness: all decisions made; the user chose to build these fixes plus the
Linux bare-label fix immediately after recording.

## Look

### Look — MVP build verification

Done: the MVP was built in Julia (stdlib only) — `src/Ebb.jl`,
`bin/ebb`, `Project.toml`/`Manifest.toml`, `test/runtests.jl` — with
`touch`/`ls`/`restore`/`log`, global flags, the accepted `.ebb` format
(Git-style hash-primary changes, SHA-256 blobs, touched lists, derived
per-path index, head depth, nested indirection/boundaries), and the new
goals sentence added to `README.md`. Verified at `@look` time:
`julia --project=. test/runtests.jl` → 35 passed, 0 failed, plus an
interactive `bin/ebb` smoke run. Nothing was committed.

Matches: MVP scope and Julia (Intended pass 1); upward `.ebb` discovery
with prompted name as stored metadata; nested stop-and-report with no
CLI creation path; one touch = one change with auto-generated
descriptions; single `main` branch with reserved branch shape; snapshot
TOML + atomic write-once format; Git-style change hash over parent +
entries excluding timestamp/description with derived absolute numbers
and head depth; touched lists + head-stamped per-path index with
per-path counting from the latest; accepted defaults (unchanged touch
creates no change, missing explicit touch errors, exec bit and symlink
targets stored, plain-word statuses/errors); rename operation inference
in the envelope; case-collision abort on restore; round-trip tests.

Mismatches and gaps found (verdict: mismatches — core matches, these
deviate):

- `src/Files.jl` (and `src/ollama-generated/`) not retired, despite the
  recorded discard/retire-at-build-time decision.
- Derived `current.toml` is written on touch but never read
  (`current_map` has no call sites): stale-cache rebuild/validation and
  the intended cache benefit are unrealised; `ls` reads the head
  snapshot directly.
- `--from` is silently ignored by `touch` (no warning), departing from
  the recorded warn-on-inapplicable-flags rule; minor silent-ignorance
  also for `--tree`/`--files`/`--all` on `log`.
- Canonical hash encoding exists only in code (`lp_update!`), not in
  format documentation as required at build time.
- No reserved merge-choice/per-entry merge-provenance field (grep:
  zero `merge` in `src/Ebb.jl`); generic operations envelope could carry
  it later.
- `log` defaults to all changes, against the literal `--changes`
  default of one (README.md:234); flagged as a build assumption, never
  decided in a `@think` pass.
- Plain directory `touch` in a brand-new repository special-cases
  direct files (`initial_repo && !recursive`), departing from the
  recorded already-backed-only directory rule; a build-time assumption.
- Restore deletes untracked working files only when scope is widened
  (`--files`/`--all`); narrower than a broad reading of README.md:133.
  Build-time interpretation, never decided in a `@think` pass.
- Per-path `--changes` target state implemented as entry-as-of-Nth-
  involving-change; the interpretation remains explicitly unconfirmed
  (see fourth `@think` pass gaps).
- Nested-repo registry in root `config.toml` is written at creation but
  never read/re-derived; boundary behaviour works by scanning, so the
  stored registry path can go stale after a rename.
- Skeleton type names not literally kept (`Repo`/`Entry`/`Opts` instead
  of `Repository`/`Branch`/`Commit`/`File`); superseded in substance by
  later format decisions, no functional impact.
- Index realisation chose a single whole `path-index.toml`, loaded and
  rewritten per touch — a build-time choice within the recorded
  build-time-spec gap.

Verification result: 35/35 tests pass; verdict mismatches (partial).
The user then chose: record this `@look` outcome (this section), then
revisit the gaps with another `@think` pass. No fixes were made during
`@look`.

### Look — fix build (other issues)

After the fifth `@think` pass the adopted fixes were built: wired
`current.toml` cache (validated/rebuilt except under `--show`), `log`
prompt with `--auto` = all and `--show` = count-only, strict initial
`touch .` (creates repo, backs up nothing, guidance message),
per-command inapplicable-flag warnings, widened-only untracked deletion
on restore and as-of-Nth-involving per-path `--changes` confirmed,
`FORMAT.md` written (layout, canonical hash encoding, derived files,
nested indirection, reserved optional per-entry `merge` field),
`src/Files.jl` and `src/ollama-generated/` deleted, nested registry
writes removed, and pinning tests added (65/65 passing at verification,
including a `./bin/ebb` smoke run through the working tree).

A focused `@look` on the fix build (other issues) then verified:
cache repair semantics under `--show` vs plain `ls`, `--show`/`--auto`
`log` counts from a `--from` start, warning matrix, prototype deletion,
registry removal, and FORMAT.md accuracy against the code. Verdict:
matches. Two minor documentation precisions were noted (index file is
rebuilt in memory on reads and rewritten on touch, contrary to a broad
reading of FORMAT.md's rebuild sentence; the nested `store` example is
depth-specific), plus the previously noted open items (README/FORMAT
still to document the folder-name default — the user's own task — and
clone-time naming undecided for when `clone` is built). The user chose
to record this look and then stop; the two FORMAT.md precisions were
not fixed in this pass.

### Look — multiline/stdin edit & object fan-out increment

The sixth-pass increment was built and verified at `@look` time:
multiline descriptions preserved (outer strip only, CRLF→LF, TOML-encoded
on disk, indented multi-line blocks in `log`), `-u edit` reading stdin
to EOF as a single-target message with remaining-match logging, batch
continue prompt defaulting to no, 2×2 object fan-out with legacy
2-digit read fallback and per-repo stores kept, FORMAT.md updated.
Verification: 134/134 tests plus probes (stdin winning over a set
`$EDITOR`, blank-line preservation in log output and in the manifest's
raw TOML). Verdict: matches, with three minor issues noted — editor
failure mid-batch logs no remaining count; the inline prompt prints a
multiline current description awkwardly inside the bracket; blank lines
inside a displayed message are visually indistinguishable from block
separators. The user chose to record this look and then build fixes for
those three minor issues.

### Look — seventh-pass robustness fixes + `absnorm` constant

Built and verified: `GENESIS = ""` throughout storage and canonical hash
input (no 64-zero hash-shaped sentinel), unique same-directory `mktemp`
temporaries with error cleanup in `atomic_write`/`write_blob`/restore and
non-forcing blob publish (no locking), `absnorm` using
`Base.Filesystem.path_separator` with `splitdrive` root guarding, Linux
`disk_label` reading bare `findmnt -no LABEL` output, FORMAT.md updates
and pinning tests. Verification: 177/177 tests plus a `bin/ebb` smoke run.
Verdict: matches, with one minor unintended side effect noted — `mktemp`
gives newly written `.ebb` metadata and blobs mode `0600` instead of the
previous umask-default `0644` (restored working files are unaffected
because `cmd_restore` explicitly chmods them). The Linux `disk_label`
branch was verified via a `Sys.islinux()`-guarded stub test, not natively
on macOS. The user chose to record this look and then stop; the
permission side effect was not fixed in this pass.
