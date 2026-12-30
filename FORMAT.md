# ebb repository format (version 1)

This document specifies the on-disk format of an ebb repository. It is the
contract that future commands (`clone`, `push`, `merge`, …) and other
implementations must follow. `format_version` in `config.toml` is currently
`1`.

Everything is plain files: TOML for metadata, raw bytes for content. There is
no database and no binary serialisation, so a repository can be inspected,
copied and replicated with ordinary tools.

## Layout

A repository has an *effective root* (the folder the user works in) and a
*store* (where history actually lives). For a top-level repository they
coincide in the sense that the store is `<root>/.ebb/`. For a nested
repository the store lives inside the enclosing repository (see
"Nested repositories").

```
<root>/.ebb/                              # store of a top-level repository
  config.toml                             # repository identity
  current.toml                            # derived cache of the head snapshot
  path-index.toml                         # derived per-path history index
  branches/
    main/
      head.toml                           # branch head pointer
  changes/
    <change-hash>.toml                    # one file per change (snapshot)
    <change-hash>.touched.toml            # paths touched by that change
  objects/
    ab/
      cdef…                               # content blobs, SHA-256 named
  repos/
    <nested-id>/                          # store of a nested repository
      config.toml  current.toml  path-index.toml
      branches/  changes/  objects/
```

Paths stored anywhere in metadata are relative to the effective root and use
`/` separators on every platform. Absolute paths are never stored (except
implicitly via relative indirection), so a whole tree can be moved intact.

## config.toml

```toml
id = "3c65fd843c857942b7fbb2470a3c5a41"   # stable random hex identity
name = "my-project"                      # prompted at creation
format_version = 1
created = "2026-12-30T01:44:22Z"         # UTC, ISO 8601
```

## branches/<name>/head.toml

```toml
head = "9e79427b66ae6803ad1b6f4e2167a567419bb1db3a630f14fd64307b1789a0c4"
depth = 42        # number of changes on this branch (absolute numbering)
frozen = false    # reserved for `ebb freeze`; always false in the MVP
```

`head` is the change hash of the latest change, or 64 zeros (`000…0`, the
genesis sentinel) when the branch has no changes yet. `depth` and `head` are
written in one atomic rename, so an ancestor's absolute number is
`depth − distance walked back along parents`.

## changes/<change-hash>.toml

One file per change. The file name is the change hash (see "Change hash");
the same hash is stored inside as `hash` for convenience (it is not part of
its own hash input).

```toml
hash = "9e79427b…"
parent = "c0714b77…"     # previous change hash, or 64 zeros for genesis
timestamp = "2026-12-30T01:12:28Z"
description = "Backup: Report.doc, sub/Notes.txt"

[[operations]]           # annotation only, NOT part of the hash
kind = "rename"          # "add" | "modify" | "rename"
path = "sub/Notes.txt"
from = "Notes.txt"       # rename only

[[entries]]              # the snapshot: full backed-up state at this change
path = "Report.doc"
hash = "90d25f55…"       # blob SHA-256 (or SHA-256 of the link target)
size = 4812
kind = "file"            # "file" | "symlink"
executable = false
# target = "../elsewhere"  # symlink only: the link target string
# merge = { choice = "left", from = "<change-hash>" }
#   ^ reserved, optional: per-entry merge provenance written by a future
#     `ebb merge` (choice ∈ left | right | auto-merged). Parsers must
#     ignore unknown keys in entries and at every other level.
```

Entries are sorted by path. A snapshot lists every backed-up file at that
change; directories are implicit in paths (empty directories are not backed
up). The *touched* set of a change is spelled out in its sibling file and is
defined as: paths whose entry differs between this snapshot and the parent
snapshot (added, deleted, or changed hash/size/kind/executable/target). A
rename therefore touches both the old and the new path.

## changes/<change-hash>.touched.toml

```toml
touched = ["Report.doc", "sub/Notes.txt"]
```

Exact touched paths (sorted), computed from the parent diff at creation
time. Pure annotation: it is not part of the change hash and can always be
recomputed from the two snapshots.

## objects/<first-2>/<rest>

Raw file content addressed by SHA-256: a blob's name is the hash of its
bytes, which gives deduplication (identical content is stored once) and
integrity checking (recompute to verify) for free. For a symlink entry the
blob content is the link target's bytes.

Writes are write-once and atomic: write to a temporary file in the same
directory, then rename. The overall ordering for a new change is: new blobs,
then the change file and its `.touched` file, then `head.toml`, then the
derived files below. A crash therefore leaves at most orphan blobs or
unreferenced change objects, never a half-updated head.

## change hash

The change hash is the SHA-256 hex digest of a canonical byte stream —
never of the TOML file bytes (writers vary), and excluding everything
mutable or annotative (timestamp, description, operations, touched list),
so editing a description later does not change identity.

Canonical input, in order:

1. the parent change hash as 64 ASCII hex chars (64 zeros for genesis);
2. for each entry, sorted bytewise by its stored UTF-8 path, the fields
   `path`, blob `hash`, `size` (decimal ASCII), `kind`, `executable`
   (`"1"`/`"0"`), and `target` (`""` for regular files);

where every field is encoded as an unsigned 64-bit big-endian length
prefix followed by its raw bytes. Identical (parent, snapshot) pairs hash
identically on any machine and in any implementation, which is what lets
independently produced changes converge when repositories are replicated.

Note: a change whose snapshot equals its parent's snapshot still hashes
differently from the parent (the parent hash is an input), so no-op
detection compares entries, not hashes — `ebb touch` of unchanged files
creates no change rather than an empty one.

## Derived files (rebuildable, never authoritative)

Both files below carry the head hash they were built from ("stamp"). On any
mismatch or damage they are rebuilt from the change chain; deleting them is
always safe.

- `current.toml` — `head`, `depth`, and `entries` mirroring the head
  snapshot, so `ebb ls` can read the current backed-up state without
  loading history. Rewritten atomically after each successful `touch`
  (after `head.toml`, which is authoritative).
- `path-index.toml` — `stamp` (head hash) and `[[histories]]` records
  (`path`, `changes`: ordered hashes of changes involving that path).
  Lets per-path `--changes` counting from the latest ("the Nth change
  involving this path") be a direct lookup instead of a chain walk over
  snapshots. Rebuilt by replaying snapshot diffs along the chain.

## Nested repositories

A nested repository's effective root contains only an indirection:

```
<nested-root>/.ebb/config.toml
```

```toml
id = "<nested-id>"
name = "<nested-name>"
format_version = 1
store = "../../.ebb/repos/<nested-id>"   # relative to the nested root
root_id = "<root-repository-id>"
```

Its real store — with the full layout above — lives at
`<root-store>/repos/<nested-id>/`. Discovery walks upward from the working
directory and stops at the first `.ebb`; an indirection config is followed
via its relative `store` path, so the whole tree can be moved intact. No
registry is kept in the root repository: commands discover nested
repositories by scanning, and the indirection configs are the authority.
Parent-repository commands stop at a nested root and report it as a separate
repository rather than descending into it. In the MVP nested repositories
are created only by a future `ebb clone` into a subtree; no MVP command
creates one, and there is no locking (single sequential user assumed).
