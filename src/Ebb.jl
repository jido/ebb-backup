module Ebb

using SHA
using TOML
using Dates
using Random

export main

const FORMAT_VERSION = 1
const GENESIS = repeat("0", 64)
const DEFAULT_BRANCH = "main"

struct EbbError <: Exception
    msg::String
end

struct UsageError <: Exception
    msg::String
end

Base.showerror(io::IO, e::EbbError) = print(io, e.msg)
Base.showerror(io::IO, e::UsageError) = print(io, e.msg)

struct Entry
    path::String
    hash::String
    size::Int64
    kind::String          # "file" or "symlink"
    executable::Bool
    target::String        # symlink target, "" for regular files
end

entry_tuple(e::Entry) = (e.hash, e.size, e.kind, e.executable, e.target)

struct Repo
    root::String          # absolute effective root (where .ebb lives or points from)
    store::String         # absolute actual store directory
    id::String
    name::String
end

mutable struct Opts
    show::Bool
    auto::Bool
    optout::Bool
    tree::Bool
    files::Bool
    all::Bool
    purge::Bool
    sync::Bool
    changes::Union{Nothing,Int}
    from_branch::Union{Nothing,String}
    from_change::Union{Nothing,String}
    command::String
    args::Vector{String}
end

const USAGE = """
Usage: ebb [flags] <command> [arguments]

Commands:
  touch <file...>     Back up file(s) into the repository (creates one if needed)
  ls [path...]        List files with their backup status
  restore [path...]   Restore files to a backed-up revision
  log [path...]       Show the history of changes

Flags (same meaning on every command):
  --show              Show what would happen, change nothing
  --auto              Accept the default answer to prompts
  --opt-out           Never prompt to create a repository
  --tree              Apply to all subdirectories of a directory argument
  --files             Apply to files inside a directory argument (including
                      files that are not backed up yet)
  --all               Equivalent to --tree --files
  --changes <number>  Count changes back from the latest (default 1;
                      'log' without it asks, defaulting to all changes —
                      use --auto to log everything without asking,
                      --show log only reports how many would be shown)
  --from <branch@change>  Select the source branch and/or change
"""

# ---------------------------------------------------------------- utilities

timestamp_now() = Dates.format(Dates.unix2datetime(time()), dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"

new_id() = bytes2hex(rand(UInt8, 16))

function atomic_write(path::AbstractString, produce::Function)
    mkpath(dirname(path))
    tmp = path * ".tmp"
    open(tmp, "w") do io
        produce(io)
    end
    mv(tmp, path, force = true)
    return path
end

atomic_write_toml(path, data) = atomic_write(path, io -> TOML.print(io, data))

function read_toml_file(path)
    isfile(path) || throw(EbbError("Missing ebb data file: $path"))
    return TOML.parsefile(path)
end

getstr(d, key, default = "") = haskey(d, key) ? String(d[key]) : default

function absnorm(p, base = pwd())
    r = normpath(isabspath(p) ? p : joinpath(base, p))
    return length(r) > 1 ? rstrip(r, '/') : r
end

function rel_or_error(path, root)
    r = relpath(path, root)
    if r == ".." || startswith(r, ".." * "/") || startswith(r, ".." * "\\")
        throw(EbbError("'$path' is outside the repository at '$root'."))
    end
    return r == "." ? "" : replace(r, "\\" => "/")
end

store_path(repo::Repo, parts...) = joinpath(repo.store, parts...)

function blob_path(repo::Repo, hash)
    length(hash) == 64 || throw(EbbError("Corrupt repository: bad content hash '$hash'."))
    return joinpath(repo.store, "objects", hash[1:2], hash[3:end])
end

function hash_stream(io::IO)
    ctx = SHA2_256_CTX()
    total = Int64(0)
    buf = Vector{UInt8}(undef, 65536)
    while !eof(io)
        n = readbytes!(io, buf)
        n == 0 && break
        total += n
        SHA.update!(ctx, view(buf, 1:n))
    end
    return bytes2hex(SHA.digest!(ctx)), total
end

function hash_file(path)
    open(path, "r") do io
        return hash_stream(io)
    end
end

is_executable(path) = try
    (stat(path).mode & 0o100) != 0
catch
    false
end

function make_entry(abs_path, rel_path)
    if islink(abs_path)
        target = readlink(abs_path)
        return Entry(rel_path, bytes2hex(sha256(codeunits(target))), Int64(sizeof(target)),
                     "symlink", false, target)
    else
        h, sz = hash_file(abs_path)
        return Entry(rel_path, h, sz, "file", is_executable(abs_path), "")
    end
end

# ---------------------------------------------------------------- repo finding / creation

function read_config(store_dir)
    cfgpath = joinpath(store_dir, "config.toml")
    isfile(cfgpath) ||
        throw(EbbError("Repository metadata is missing or damaged (expected $cfgpath)."))
    return read_toml_file(cfgpath)
end

function find_repo(start_dir)
    dir = normpath(start_dir)
    while true
        ebb = joinpath(dir, ".ebb")
        if isdir(ebb)
            cfg = read_config(ebb)
            if haskey(cfg, "store")
                store_dir = normpath(joinpath(dir, String(cfg["store"])))
                isdir(store_dir) ||
                    throw(EbbError("This repository's stored history is missing (expected at $store_dir). " *
                                   "It may have been moved separately from the repository folder '$dir'."))
                scfg = read_config(store_dir)
                return Repo(dir, store_dir, getstr(scfg, "id"), getstr(scfg, "name", basename(dir)))
            else
                return Repo(dir, ebb, getstr(cfg, "id"), getstr(cfg, "name", basename(dir)))
            end
        end
        parent = dirname(dir)
        parent == dir && return nothing
        dir = parent
    end
end

function require_repo(start_dir = pwd())
    repo = find_repo(start_dir)
    repo === nothing &&
        throw(EbbError("No ebb repository found here. Run 'ebb touch <file>' to create one."))
    return repo
end

function create_store(store_dir, name, id = new_id())
    for sub in (joinpath("branches", DEFAULT_BRANCH), "changes", "objects")
        mkpath(joinpath(store_dir, sub))
    end
    cfg = Dict{String,Any}(
        "id" => id,
        "name" => name,
        "format_version" => FORMAT_VERSION,
        "created" => timestamp_now(),
    )
    atomic_write_toml(joinpath(store_dir, "config.toml"), cfg)
    atomic_write_toml(joinpath(store_dir, "branches", DEFAULT_BRANCH, "head.toml"),
                      Dict{String,Any}("head" => GENESIS, "depth" => 0, "frozen" => false))
    atomic_write_toml(joinpath(store_dir, "current.toml"),
                      Dict{String,Any}("head" => GENESIS, "depth" => 0, "entries" => Any[]))
    atomic_write_toml(joinpath(store_dir, "path-index.toml"),
                      Dict{String,Any}("stamp" => GENESIS, "histories" => Any[]))
    return id
end

# Creates a repository whose effective root is `root`. With `nested_in`, the
# real store lives inside that (root) repository and only an indirection
# .ebb/ is left at `root`; this is how a future `ebb clone` creates nested
# repositories. MVP commands never create nested repositories.
function create_repository(root, name; nested_in::Union{Nothing,Repo} = nothing)
    root = normpath(root)
    if nested_in === nothing
        id = create_store(joinpath(root, ".ebb"), name)
        return Repo(root, joinpath(root, ".ebb"), id, name)
    else
        id = new_id()
        store_dir = joinpath(nested_in.store, "repos", id)
        create_store(store_dir, name, id)
        rel_store = replace(relpath(store_dir, root), "\\" => "/")
        mkpath(joinpath(root, ".ebb"))
        atomic_write_toml(joinpath(root, ".ebb", "config.toml"), Dict{String,Any}(
            "id" => id, "name" => name, "format_version" => FORMAT_VERSION,
            "store" => rel_store, "root_id" => nested_in.id))
        # No registry is kept in the root config: commands discover nested
        # repositories by scanning, and the indirection configs are the
        # authority (a stored registry could only go stale on renames).
        return Repo(root, store_dir, id, name)
    end
end

# ---------------------------------------------------------------- snapshots / changes

function load_head(repo::Repo)
    d = read_toml_file(store_path(repo, "branches", DEFAULT_BRANCH, "head.toml"))
    return (getstr(d, "head", GENESIS), Int(get(d, "depth", 0)))
end

entry_dict(e::Entry) = begin
    d = Dict{String,Any}("path" => e.path, "hash" => e.hash, "size" => e.size,
                         "kind" => e.kind, "executable" => e.executable)
    e.kind == "symlink" && (d["target"] = e.target)
    d
end

function parse_entries(list)
    out = Entry[]
    for e in list
        push!(out, Entry(String(e["path"]), String(e["hash"]), Int64(e["size"]),
                         String(get(e, "kind", "file")), Bool(get(e, "executable", false)),
                         String(get(e, "target", ""))))
    end
    return out
end

entries_map(entries) = Dict(e.path => e for e in entries)

function snapshot_of(repo::Repo, hash)
    (hash == GENESIS || hash == "") && return Entry[]
    path = store_path(repo, "changes", hash * ".toml")
    isfile(path) || throw(EbbError("Backed-up history is damaged: change $hash is missing."))
    d = read_toml_file(path)
    return parse_entries(get(d, "entries", Any[]))
end

function parent_of(repo::Repo, hash)
    (hash == GENESIS || hash == "") && return GENESIS
    path = store_path(repo, "changes", hash * ".toml")
    isfile(path) || throw(EbbError("Backed-up history is damaged: change $hash is missing."))
    return getstr(read_toml_file(path), "parent", GENESIS)
end

function chain_from(repo::Repo, hash)
    # Newest-first list from `hash` back to genesis (exclusive).
    out = String[]
    h = hash
    while h != GENESIS && h != ""
        push!(out, h)
        h = parent_of(repo, h)
    end
    return out
end

function step_back(repo::Repo, hash, steps)
    h = hash
    for _ in 1:steps
        (h == GENESIS || h == "") &&
            throw(EbbError("There are not that many changes in the history."))
        h = parent_of(repo, h)
    end
    return h
end

function touched_diff(parent_map, new_map)
    paths = Set{String}()
    for (p, e) in new_map
        old = get(parent_map, p, nothing)
        (old === nothing || entry_tuple(old) != entry_tuple(e)) && push!(paths, p)
    end
    for p in keys(parent_map)
        haskey(new_map, p) || push!(paths, p)
    end
    return sort!(collect(paths))
end

function touched_of(repo::Repo, hash)
    path = store_path(repo, "changes", hash * ".touched.toml")
    if isfile(path)
        d = read_toml_file(path)
        return sort!([String(x) for x in get(d, "touched", Any[])])
    end
    parent = parent_of(repo, hash)
    return touched_diff(entries_map(snapshot_of(repo, parent)),
                        entries_map(snapshot_of(repo, hash)))
end

# Canonical hash input: parent hash, then per entry (sorted by path):
# length-prefixed path, blob hash, size, kind, executable flag, target.
function lp_update!(ctx, s)
    b = codeunits(s)
    n = length(b)
    header = UInt8[UInt8((n >> shift) & 0xff) for shift in 56:-8:0]
    SHA.update!(ctx, header)
    SHA.update!(ctx, b)
    return nothing
end

function change_hash(parent, entries)
    ctx = SHA2_256_CTX()
    lp_update!(ctx, (parent == "" ? GENESIS : parent))
    for e in sort(entries, by = x -> x.path)
        lp_update!(ctx, e.path)
        lp_update!(ctx, e.hash)
        lp_update!(ctx, string(e.size))
        lp_update!(ctx, e.kind)
        lp_update!(ctx, e.executable ? "1" : "0")
        lp_update!(ctx, e.kind == "symlink" ? e.target : "")
    end
    return bytes2hex(SHA.digest!(ctx))
end

function write_current(repo::Repo, head, depth, entries)
    atomic_write_toml(store_path(repo, "current.toml"), Dict{String,Any}(
        "head" => head, "depth" => depth,
        "entries" => [entry_dict(e) for e in sort(entries, by = x -> x.path)]))
    return nothing
end

function current_map(repo::Repo, head, depth; write_cache = true)
    cpath = store_path(repo, "current.toml")
    if isfile(cpath)
        try
            d = read_toml_file(cpath)
            if getstr(d, "head", "") == head
                return entries_map(parse_entries(get(d, "entries", Any[])))
            end
        catch
            # Damaged cache: fall through and rebuild from the snapshot.
        end
    end
    entries = snapshot_of(repo, head)
    if write_cache
        try
            write_current(repo, head, depth, entries)
        catch
            # The cache is derived; failure to rewrite it must not lose the snapshot data.
        end
    end
    return entries_map(entries)
end

function snapshot_map_at(repo::Repo, hash; write_cache = true)
    head, depth = load_head(repo)
    return hash == head ? current_map(repo, head, depth; write_cache = write_cache) :
           entries_map(snapshot_of(repo, hash))
end

# Path index: derived, stamped with the head hash; rebuilt from the chain
# when the stamp does not match.
function rebuild_index(repo::Repo, upto_hash)
    chain = reverse(chain_from(repo, upto_hash))
    histories = Dict{String,Vector{String}}()
    prev = Dict{String,Entry}()
    for h in chain
        snap = entries_map(snapshot_of(repo, h))
        for p in touched_diff(prev, snap)
            push!(get!(histories, p, String[]), h)
        end
        prev = snap
    end
    return histories
end

function load_index(repo::Repo, head)
    path = store_path(repo, "path-index.toml")
    if isfile(path)
        d = read_toml_file(path)
        if getstr(d, "stamp", "") == head
            histories = Dict{String,Vector{String}}()
            for item in get(d, "histories", Any[])
                histories[String(item["path"])] = [String(x) for x in get(item, "changes", Any[])]
            end
            return histories
        end
    end
    return rebuild_index(repo, head)
end

function write_index(repo::Repo, stamp, histories)
    items = Any[Dict{String,Any}("path" => p, "changes" => histories[p])
                for p in sort!(collect(keys(histories)))]
    atomic_write_toml(store_path(repo, "path-index.toml"),
                      Dict{String,Any}("stamp" => stamp, "histories" => items))
    return nothing
end

function write_blob(repo::Repo, entry, source_abs)
    dest = blob_path(repo, entry.hash)
    isfile(dest) && return nothing
    mkpath(dirname(dest))
    tmp = dest * ".tmp"
    if entry.kind == "symlink"
        open(tmp, "w") do io
            write(io, entry.target)
        end
    else
        cp(source_abs, tmp, force = true)
    end
    mv(tmp, dest, force = true)
    return nothing
end

# ---------------------------------------------------------------- source resolution (--from / --changes)

function resolve_start(repo::Repo, opts::Opts)
    branch = opts.from_branch === nothing || opts.from_branch == "" ? DEFAULT_BRANCH : opts.from_branch
    branch != DEFAULT_BRANCH &&
        throw(EbbError("This version of ebb has only the '$DEFAULT_BRANCH' branch."))
    head, depth = load_head(repo)
    opts.from_change === nothing && return (head, depth)
    token = opts.from_change
    if occursin(r"^\d+$", token)
        n = parse(Int, token)
        (n < 1 || n > depth) &&
            throw(EbbError("Change $n does not exist (the branch has $depth change(s))."))
        return (step_back(repo, head, depth - n), n)
    else
        # Hash prefix: must match exactly one ancestor of head.
        matches = Tuple{String,Int}[]
        for (i, h) in enumerate(chain_from(repo, head))
            startswith(h, token) && push!(matches, (h, depth - i + 1))
        end
        isempty(matches) && throw(EbbError("No change matching '$token' was found."))
        length(matches) > 1 && throw(EbbError("Change '$token' is ambiguous; give more characters."))
        return matches[1]
    end
end

function resolve_path_entry(repo::Repo, rel, opts::Opts)
    start_hash, _ = resolve_start(repo, opts)
    if opts.changes === nothing
        return get(entries_map(snapshot_of(repo, start_hash)), rel, nothing)
    end
    n = opts.changes
    head, _ = load_head(repo)
    if start_hash == head && opts.from_change === nothing
        histories = load_index(repo, head)
        list = get(histories, rel, String[])
        length(list) < n &&
            throw(EbbError("Only $(length(list)) backed-up change(s) involve '$rel'."))
        target_hash = list[end - n + 1]
        return get(entries_map(snapshot_of(repo, target_hash)), rel, nothing)
    else
        count = 0
        h = start_hash
        while h != GENESIS && h != ""
            if rel in touched_of(repo, h)
                count += 1
                count == n && return get(entries_map(snapshot_of(repo, h)), rel, nothing)
            end
            h = parent_of(repo, h)
        end
        throw(EbbError("Only $count backed-up change(s) involve '$rel'."))
    end
end

# ---------------------------------------------------------------- argument expansion / boundaries

function boundary_name(dir)
    repo = try
        find_repo(dir)
    catch
        nothing
    end
    repo === nothing && return "another repository"
    return "repository '$(repo.name)'"
end

is_boundary_dir(dir, current_root) =
    normpath(dir) != normpath(current_root) && isdir(joinpath(dir, ".ebb"))

# Collect working files under `target_dir`; nested repositories are
# reported in `boundaries` and never descended into.
function walk_files(root_dir, target_dir, recursive, current_root)
    files = String[]
    boundaries = String[]
    function visit(d, top)
        for name in sort!(readdir(d))
            name == ".ebb" && continue
            p = joinpath(d, name)
            if islink(p) || isfile(p)
                push!(files, p)
            elseif isdir(p)
                if is_boundary_dir(p, current_root)
                    push!(boundaries, p)
                elseif recursive
                    visit(p, false)
                end
            end
        end
    end
    # Explicit target itself may be a nested repository root.
    if normpath(target_dir) != normpath(current_root) && isdir(joinpath(target_dir, ".ebb"))
        return (String[], [target_dir])
    end
    visit(target_dir, true)
    return (files, boundaries)
end

function nearest_repo_root_is_other(abs_path, current_root)
    start = isdir(abs_path) && !islink(abs_path) ? abs_path : dirname(abs_path)
    repo = find_repo(start)
    return repo !== nothing && normpath(repo.root) != normpath(current_root)
end

function report_boundaries(io, boundaries, root)
    for b in boundaries
        rel = rel_or_error(b, root)
        println(io, "Skipping $rel — it is a separate $(boundary_name(b)); run ebb inside it to work with its files.")
    end
    return nothing
end

# ---------------------------------------------------------------- CLI parsing

function parse_cli(args)
    opts = Opts(false, false, false, false, false, false, false, false,
                nothing, nothing, nothing, "", String[])
    positional = String[]
    i = 1
    while i <= length(args)
        tok = args[i]
        if startswith(tok, "--")
            body = tok[3:end]
            eq = findfirst('=', body)
            name = eq === nothing ? body : body[1:eq-1]
            inline_val = eq === nothing ? nothing : body[eq+1:end]
            function need_value(flag)
                inline_val !== nothing && return inline_val
                i + 1 <= length(args) || throw(UsageError("Flag --$flag needs a value."))
                i += 1
                return args[i]
            end
            if name == "show" || name == "auto" || name == "opt-out" ||
               name == "tree" || name == "files" || name == "all" ||
               name == "purge" || name == "sync"
                setfield!(opts, Symbol(replace(name, "-" => "")), true)
            elseif name == "changes"
                v = need_value(name)
                n = tryparse(Int, v)
                (n === nothing || n < 1) && throw(UsageError("--changes needs a positive number."))
                opts.changes = n
            elseif name == "from"
                v = need_value(name)
                at = findfirst('@', v)
                if at === nothing
                    opts.from_branch = v
                else
                    opts.from_branch = v[1:at-1]
                    opts.from_change = v[at+1:end]
                end
            else
                throw(UsageError("Unknown flag --$name."))
            end
        else
            push!(positional, tok)
        end
        i += 1
    end
    isempty(positional) && throw(UsageError("No command given."))
    opts.command = positional[1]
    opts.args = positional[2:end]
    opts.command in ("touch", "ls", "restore", "log") ||
        throw(UsageError("Unknown command '$(opts.command)'."))
    return opts
end

function warn_common(opts, ioerr)
    opts.purge && println(ioerr, "warning: --purge is not supported yet; ignoring it.")
    opts.sync && println(ioerr, "warning: --sync is not supported yet; ignoring it.")
    return nothing
end

function prompt_line(in_io, out_io, prompt)
    print(out_io, prompt)
    flush(out_io)
    return strip(readline(in_io))
end

parent_snapshot_map(repo; write_cache = true) =
    snapshot_map_at(repo, load_head(repo)[1]; write_cache = write_cache)

# ---------------------------------------------------------------- touch

function expand_touch(root, opts, tracked_keys)
    files = String[]
    boundaries = String[]
    errors = String[]
    recursive = opts.tree || opts.all
    for arg in opts.args
        ap = absnorm(arg)
        try
            rel_or_error(ap, root)
        catch e
            e isa EbbError && (push!(errors, e.msg); continue)
            rethrow()
        end
        if islink(ap) || isfile(ap)
            if nearest_repo_root_is_other(ap, root)
                push!(boundaries, dirname(ap))
            else
                push!(files, ap)
            end
        elseif isdir(ap)
            if is_boundary_dir(ap, root)
                push!(boundaries, ap)
                continue
            end
            found, found_boundaries = walk_files(root, ap, recursive, root)
            append!(boundaries, found_boundaries)
            # A directory argument only affects already-backed-up files by
            # default (strictly, also in a brand-new repository); --files
            # includes everything in scope.
            include_all = opts.files || opts.all
            for f in found
                rel = rel_or_error(f, root)
                if include_all || (rel in tracked_keys) || any(k -> k == rel, tracked_keys)
                    push!(files, f)
                end
            end
            # tracked_keys is a Set{String} of relative paths
        else
            push!(errors, "No such file: $arg")
        end
    end
    return (unique!(sort!(files)), boundaries, errors)
end

function auto_description(paths)
    isempty(paths) && return "Backup (no files)"
    if length(paths) <= 8
        return "Backup: " * join(paths, ", ")
    else
        return "Backup: " * join(paths[1:3], ", ") * ", … ($(length(paths)) files)"
    end
end

function prompted_new_repo(root, opts, in_io, out_io)
    default_name = basename(root) == "" ? "repository" : basename(root)
    name = default_name
    if !opts.auto
        answer = prompt_line(in_io, out_io,
                             "No repository found. Name for new repository [$default_name]: ")
        !isempty(answer) && (name = answer)
    end
    return create_repository(root, name)
end

function nothing_to_back_up_message(opts)
    if any(arg -> isdir(absnorm(arg)), opts.args)
        return "Nothing to back up. A directory only affects already-backed-up files " *
               "unless --files or --all is given."
    end
    return "Nothing to back up."
end

function cmd_touch(opts, in_io, out_io, err_io)
    warn_common(opts, err_io)
    if opts.changes !== nothing
        println(err_io, "warning: --changes has no effect on 'touch'; ignoring it.")
    end
    if opts.from_branch !== nothing || opts.from_change !== nothing
        println(err_io, "warning: --from has no effect on 'touch'; ignoring it.")
    end
    isempty(opts.args) && throw(UsageError("'ebb touch' needs at least one file."))
    cwd = pwd()
    repo = find_repo(cwd)
    initial = repo === nothing
    root = initial ? cwd : repo.root
    if initial
        opts.optout && throw(EbbError("No ebb repository found here, and --opt-out was given. " *
                                      "Run 'ebb touch <file>' without --opt-out to create one."))
        tracked_keys = Set{String}()
    else
        tracked_keys = Set(keys(parent_snapshot_map(repo; write_cache = !opts.show)))
    end
    files, boundaries, errors = expand_touch(root, opts, tracked_keys)
    report_boundaries(out_io, boundaries, root)
    if !isempty(errors)
        for e in errors
            println(err_io, "ebb: ", e)
        end
        return 1
    end
    if isempty(files)
        if opts.show
            initial && println(out_io, "Would create a repository at $root.")
            println(out_io, nothing_to_back_up_message(opts))
            return 0
        end
        if initial
            repo = prompted_new_repo(root, opts, in_io, out_io)
            println(out_io, "Created repository '$(repo.name)'.")
        end
        println(out_io, nothing_to_back_up_message(opts))
        return 0
    end

    parent_map = initial ? Dict{String,Entry}() :
                 parent_snapshot_map(repo; write_cache = !opts.show)
    new_map = copy(parent_map)
    sources = Dict{String,String}()
    for f in files
        rel = rel_or_error(f, root)
        new_map[rel] = make_entry(f, rel)
        sources[rel] = f
    end

    # Rename inference: an added path whose content matches a tracked path
    # that no longer exists on disk is treated as a rename of that path.
    operations = Any[]
    renamed_away = Set{String}()
    for rel in sort!(collect(setdiff(keys(new_map), keys(parent_map))))
        matches = [p for p in keys(parent_map)
                   if !(p in renamed_away) && !ispath(joinpath(root, p)) &&
                      parent_map[p].hash == new_map[rel].hash &&
                      parent_map[p].kind == new_map[rel].kind]
        if length(matches) == 1
            old = matches[1]
            delete!(new_map, old)
            push!(renamed_away, old)
            push!(operations, Dict{String,Any}("kind" => "rename", "path" => rel, "from" => old))
        else
            push!(operations, Dict{String,Any}("kind" => "add", "path" => rel))
        end
    end
    for rel in sort!(collect(setdiff(keys(new_map), keys(parent_map))))
        any(op -> get(op, "path", "") == rel, operations) ||
            push!(operations, Dict{String,Any}("kind" => "add", "path" => rel))
    end
    for rel in sort!(collect(keys(new_map)))
        if haskey(parent_map, rel) && entry_tuple(parent_map[rel]) != entry_tuple(new_map[rel])
            push!(operations, Dict{String,Any}("kind" => "modify", "path" => rel))
        end
    end

    touched = touched_diff(parent_map, new_map)
    head_before, depth_before = initial ? (GENESIS, 0) : load_head(repo)

    if opts.show
        if initial
            println(out_io, "Would create a repository at $root.")
        end
        for op in operations
            if op["kind"] == "rename"
                println(out_io, "Would back up rename: $(op["from"]) -> $(op["path"])")
            elseif op["kind"] == "add"
                println(out_io, "Would back up new file: $(op["path"])")
            else
                println(out_io, "Would back up modified file: $(op["path"])")
            end
        end
        if isempty(touched)
            println(out_io, "Nothing would change: everything is already backed up.")
        else
            println(out_io, "Would create change $(depth_before + 1).")
        end
        return 0
    end

    if isempty(touched)
        println(out_io, "Already backed up — nothing changed.")
        return 0
    end

    if initial
        repo = prompted_new_repo(root, opts, in_io, out_io)
    end

    # Write blobs for new/changed entries.
    for rel in touched
        haskey(new_map, rel) || continue
        write_blob(repo, new_map[rel], sources[rel])
    end

    parent_hash = head_before
    entries_sorted = sort!(collect(values(new_map)), by = x -> x.path)
    new_hash = change_hash(parent_hash, entries_sorted)
    depth_new = depth_before + 1
    if new_hash != GENESIS && isfile(store_path(repo, "changes", new_hash * ".toml")) &&
       load_head(repo)[1] == parent_hash && touched_diff(parent_map, new_map) == touched && !initial
        # Identical change object already exists (convergent creation);
        # still advance head below unless it already is the head.
    end
    description = auto_description(touched)
    manifest = Dict{String,Any}(
        "hash" => new_hash,
        "parent" => parent_hash,
        "timestamp" => timestamp_now(),
        "description" => description,
        "entries" => [entry_dict(e) for e in entries_sorted],
        "operations" => operations,
    )
    change_file = store_path(repo, "changes", new_hash * ".toml")
    isfile(change_file) || atomic_write_toml(change_file, manifest)
    touched_file = store_path(repo, "changes", new_hash * ".touched.toml")
    isfile(touched_file) ||
        atomic_write_toml(touched_file, Dict{String,Any}("touched" => touched))

    atomic_write_toml(store_path(repo, "branches", DEFAULT_BRANCH, "head.toml"),
                      Dict{String,Any}("head" => new_hash, "depth" => depth_new, "frozen" => false))
    write_current(repo, new_hash, depth_new, entries_sorted)

    histories = load_index(repo, parent_hash)
    for p in touched
        push!(get!(histories, p, String[]), new_hash)
    end
    write_index(repo, new_hash, histories)

    println(out_io, "Backed up $(length(touched)) file(s) as change $depth_new: $(join(touched, ", "))")
    return 0
end

# ---------------------------------------------------------------- ls

function working_status(abs_path, entry)
    entry === nothing && return "not backed up"
    if islink(abs_path) || isfile(abs_path)
        now_entry = make_entry(abs_path, entry.path)
        return entry_tuple(now_entry) == entry_tuple(entry) ? "backed up" : "changed since backup"
    else
        return "missing (still in backup)"
    end
end

function cmd_ls(opts, in_io, out_io, err_io)
    warn_common(opts, err_io)
    opts.optout && println(err_io, "warning: --opt-out has no effect on 'ls'; ignoring it.")
    opts.auto && println(err_io, "warning: --auto has no effect on 'ls'; ignoring it.")
    repo = require_repo()
    start_hash, _ = resolve_start(repo, opts)
    if opts.changes !== nothing
        start_hash = step_back(repo, start_hash, opts.changes - 1)
    end
    source = snapshot_map_at(repo, start_hash; write_cache = !opts.show)
    targets = isempty(opts.args) ? ["."] : opts.args
    recursive = opts.tree || opts.all
    lines = String[]
    for arg in targets
        ap = absnorm(arg)
        rel_or_error(ap, repo.root)
        if islink(ap) || isfile(ap)
            rel = rel_or_error(ap, repo.root)
            push!(lines, "$rel\t$(working_status(ap, get(source, rel, nothing)))")
        elseif isdir(ap)
            found, boundaries = walk_files(repo.root, ap, recursive, repo.root)
            for b in boundaries
                push!(lines, "$(rel_or_error(b, repo.root))\tseparate $(boundary_name(b))")
            end
            for f in found
                rel = rel_or_error(f, repo.root)
                push!(lines, "$rel\t$(working_status(f, get(source, rel, nothing)))")
            end
            if !recursive
                # Also report tracked-but-missing direct children.
                dir_rel = rel_or_error(ap, repo.root)
                for (rel, e) in sort!(collect(source), by = first)
                    parent_rel = dirname(rel)
                    direct = dir_rel == "" ? parent_rel == "." : parent_rel == dir_rel
                    if direct && !ispath(joinpath(repo.root, rel))
                        push!(lines, "$rel\t$(working_status(joinpath(repo.root, rel), e))")
                    end
                end
            end
        elseif haskey(source, rel_or_error(ap, repo.root))
            rel = rel_or_error(ap, repo.root)
            push!(lines, "$rel\tmissing (still in backup)")
        else
            throw(EbbError("No such file: $arg"))
        end
    end
    for line in sort!(unique!(lines))
        println(out_io, line)
    end
    return 0
end

# ---------------------------------------------------------------- restore

function resolve_target_entry(repo, rel, opts, head_map)
    if opts.changes === nothing && opts.from_change === nothing && opts.from_branch === nothing
        return get(head_map, rel, nothing)
    end
    return resolve_path_entry(repo, rel, opts)
end

function cmd_restore(opts, in_io, out_io, err_io)
    warn_common(opts, err_io)
    opts.optout && println(err_io, "warning: --opt-out has no effect on 'restore'; ignoring it.")
    repo = require_repo()
    head_hash, _ = load_head(repo)
    head_map = snapshot_map_at(repo, head_hash; write_cache = !opts.show)
    recursive = opts.tree || opts.all
    widen_delete = opts.files || opts.all
    targets = isempty(opts.args) ? ["."] : opts.args

    ever_tracked = load_index(repo, head_hash)
    candidates = Set{String}()
    boundaries = String[]
    skipped = String[]
    working_scope = Set{String}()

    scope_contains(rel, dir_rel) =
        recursive ? (dir_rel == "" || rel == dir_rel || startswith(rel, dir_rel * "/")) :
                    (dirname(rel) == dir_rel)

    for arg in targets
        ap = absnorm(arg)
        rel_or_error(ap, repo.root)
        if islink(ap) || isfile(ap)
            rel = rel_or_error(ap, repo.root)
            if nearest_repo_root_is_other(ap, repo.root)
                push!(boundaries, dirname(ap))
            else
                push!(candidates, rel)
            end
        elseif isdir(ap)
            if is_boundary_dir(ap, repo.root)
                push!(boundaries, ap)
                continue
            end
            dir_rel = rel_or_error(ap, repo.root)
            found, found_boundaries = walk_files(repo.root, ap, recursive, repo.root)
            append!(boundaries, found_boundaries)
            for rel in keys(ever_tracked)
                scope_contains(rel, dir_rel) && push!(candidates, rel)
            end
            if widen_delete
                for f in found
                    rel = rel_or_error(f, repo.root)
                    push!(working_scope, rel)
                    push!(candidates, rel)
                end
            end
        else
            rel = rel_or_error(ap, repo.root)
            haskey(ever_tracked, rel) ? push!(candidates, rel) :
                throw(EbbError("No such file: $arg"))
        end
    end
    report_boundaries(out_io, boundaries, repo.root)

    restore_plan = Tuple{String,Entry}[]
    delete_plan = String[]
    unchanged = 0
    for rel in sort!(collect(candidates))
        abs_path = joinpath(repo.root, rel)
        if isdir(abs_path) && !islink(abs_path)
            throw(EbbError("Cannot restore '$rel': a directory is in the way."))
        end
        target = resolve_target_entry(repo, rel, opts, head_map)
        if target !== nothing
            # Verify the blob before prompting or writing anything.
            bpath = blob_path(repo, target.hash)
            if target.kind == "symlink"
                ok = isfile(bpath) && bytes2hex(sha256(codeunits(target.target))) == target.hash
                ok || throw(EbbError("Backed-up history is damaged: stored data for '$rel' is missing or corrupt."))
            else
                isfile(bpath) ||
                    throw(EbbError("Backed-up history is damaged: stored data for '$rel' is missing."))
                h, _ = hash_file(bpath)
                h == target.hash ||
                    throw(EbbError("Backed-up history is damaged: stored data for '$rel' is corrupt."))
            end
            if (islink(abs_path) || isfile(abs_path)) &&
               entry_tuple(make_entry(abs_path, rel)) == entry_tuple(target)
                unchanged += 1
            else
                push!(restore_plan, (rel, target))
            end
        else
            if haskey(head_map, rel) || rel in working_scope
                (islink(abs_path) || isfile(abs_path)) && push!(delete_plan, rel)
            else
                push!(skipped, rel)
            end
        end
    end

    # Case-insensitive collisions would silently overwrite on common filesystems.
    lowered = Dict{String,String}()
    for rel in [p for (p, _) in restore_plan]
        key = lowercase(rel)
        if haskey(lowered, key) && lowered[key] != rel
            throw(EbbError("Cannot restore both '$(lowered[key])' and '$rel': their names differ only by letter case."))
        end
        lowered[key] = rel
    end

    for (rel, _) in restore_plan
        println(out_io, "restore $rel")
    end
    for rel in delete_plan
        println(out_io, "delete $rel")
    end
    for rel in skipped
        println(out_io, "skip $rel (not backed up)")
    end
    if isempty(restore_plan) && isempty(delete_plan)
        println(out_io, "Nothing to restore.")
        return 0
    end

    if opts.show
        println(out_io, "(--show: nothing was changed)")
        return 0
    end
    if !opts.auto
        answer = prompt_line(in_io, out_io,
                             "Restore $(length(restore_plan)) file(s) and delete $(length(delete_plan)) file(s)? [y/N]: ")
        if lowercase(answer) != "y"
            println(out_io, "Cancelled — nothing was changed.")
            return 0
        end
    end

    for (rel, target) in restore_plan
        abs_path = joinpath(repo.root, rel)
        mkpath(dirname(abs_path))
        if target.kind == "symlink"
            if islink(abs_path) || isfile(abs_path)
                rm(abs_path, force = true)
            end
            symlink(target.target, abs_path)
        else
            bpath = blob_path(repo, target.hash)
            tmp = abs_path * ".ebb-tmp"
            cp(bpath, tmp, force = true)
            if islink(abs_path)
                rm(abs_path, force = true)
            end
            mv(tmp, abs_path, force = true)
            if Sys.isunix()
                try
                    chmod(abs_path, target.executable ? 0o755 : 0o644)
                catch
                end
            end
        end
    end
    for rel in delete_plan
        rm(joinpath(repo.root, rel), force = true)
    end
    println(out_io, "Restored $(length(restore_plan)) file(s)" *
            (isempty(delete_plan) ? "." : ", deleted $(length(delete_plan)) file(s)."))
    unchanged > 0 && println(out_io, "$unchanged file(s) already matched the backup.")
    return 0
end

# ---------------------------------------------------------------- log

function cmd_log(opts, in_io, out_io, err_io)
    warn_common(opts, err_io)
    opts.optout && println(err_io, "warning: --opt-out has no effect on 'log'; ignoring it.")
    if opts.tree || opts.files || opts.all
        println(err_io, "warning: --tree/--files/--all have no effect on 'log'; ignoring them.")
    end
    repo = require_repo()
    start_hash, start_depth = resolve_start(repo, opts)
    target_rels = String[]
    for arg in opts.args
        ap = absnorm(arg)
        push!(target_rels, rel_or_error(ap, repo.root))
    end
    matches_target(rel) = isempty(target_rels) ||
        any(t -> rel == t || startswith(rel, t * "/"), target_rels)

    # How many matching changes to show: --changes limits; otherwise
    # --auto (the non-interactive path) shows everything, --show only
    # counts, and a plain interactive log asks first (default: all).
    limit = opts.changes
    if limit === nothing && !opts.auto && !opts.show
        answer = prompt_line(in_io, out_io, "Show all changes, or how many? [all]: ")
        if isempty(answer) || lowercase(answer) == "all"
            limit = nothing
        else
            n = tryparse(Int, answer)
            (n === nothing || n < 1) &&
                throw(EbbError("Please answer 'all' or a positive number."))
            limit = n
        end
    end

    matches = Tuple{Int,String,String,String}[]
    depth = start_depth
    h = start_hash
    while h != GENESIS && h != ""
        touched = touched_of(repo, h)
        if any(matches_target, touched)
            d = read_toml_file(store_path(repo, "changes", h * ".toml"))
            push!(matches, (depth, h, getstr(d, "timestamp"), getstr(d, "description")))
        end
        h = parent_of(repo, h)
        depth -= 1
    end

    if opts.show
        would_show = limit === nothing ? length(matches) : min(length(matches), limit)
        println(out_io, "Would display $would_show change(s).")
        return 0
    end
    shown = limit === nothing ? matches : matches[1:min(length(matches), limit)]
    isempty(shown) && println(out_io, "No changes recorded.")
    for (num, hash, ts, desc) in shown
        println(out_io, "$num $(hash[1:12]) $ts $desc")
    end
    return 0
end

# ---------------------------------------------------------------- entry point

function main(args = ARGS; stdin_io = stdin, stdout_io = stdout, stderr_io = stderr)
    opts = try
        parse_cli(args)
    catch e
        if e isa UsageError
            println(stderr_io, "ebb: ", e.msg)
            println(stderr_io)
            print(stderr_io, USAGE)
            return 2
        end
        rethrow()
    end
    try
        if opts.command == "touch"
            return cmd_touch(opts, stdin_io, stdout_io, stderr_io)
        elseif opts.command == "ls"
            return cmd_ls(opts, stdin_io, stdout_io, stderr_io)
        elseif opts.command == "restore"
            return cmd_restore(opts, stdin_io, stdout_io, stderr_io)
        elseif opts.command == "log"
            return cmd_log(opts, stdin_io, stdout_io, stderr_io)
        end
    catch e
        if e isa EbbError
            println(stderr_io, "ebb: ", e.msg)
            return 1
        elseif e isa UsageError
            println(stderr_io, "ebb: ", e.msg)
            println(stderr_io)
            print(stderr_io, USAGE)
            return 2
        end
        rethrow()
    end
    return 0
end

end # module Ebb
