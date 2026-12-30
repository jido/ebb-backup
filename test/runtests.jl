using Test
using TOML
pushfirst!(LOAD_PATH, normpath(joinpath(@__DIR__, "..")))
using Ebb

run_ebb(dir, args; input = "") = cd(dir) do
    out = IOBuffer()
    err = IOBuffer()
    code = Ebb.main(args; stdin_io = IOBuffer(input), stdout_io = out, stderr_io = err)
    return (code, String(take!(out)), String(take!(err)))
end

@testset "ebb MVP" begin
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        write(joinpath(dir, "b.txt"), "bee\n")

        # touch creates the repository and a first change.
        code, out, _ = run_ebb(dir, ["--auto", "touch", "a.txt"])
        @test code == 0
        @test occursin("Backed up 1 file(s) as change 1", out)
        @test isfile(joinpath(dir, ".ebb", "config.toml"))
        @test isdir(joinpath(dir, ".ebb", "changes"))
        changes = filter(f -> endswith(f, ".toml") && !endswith(f, ".touched.toml"),
                         readdir(joinpath(dir, ".ebb", "changes")))
        @test length(changes) == 1

        # ls shows the backed-up file and the untracked one.
        code, out, _ = run_ebb(dir, ["ls"])
        @test code == 0
        @test occursin("a.txt\tbacked up", out)
        @test occursin("b.txt\tnot backed up", out)

        # Modify, ls reports the change, touch backs it up again.
        write(joinpath(dir, "a.txt"), "two\n")
        code, out, _ = run_ebb(dir, ["ls", "a.txt"])
        @test occursin("changed since backup", out)
        code, out, _ = run_ebb(dir, ["touch", "a.txt"])
        @test occursin("change 2", out)

        # b.txt gets its own change (change 3), then a.txt version three (change 4).
        run_ebb(dir, ["touch", "b.txt"])
        write(joinpath(dir, "a.txt"), "three\n")
        run_ebb(dir, ["touch", "a.txt"])

        # Per-path counting from the latest: a.txt was involved in changes 4, 2, 1.
        # --changes 2 restore a.txt must therefore bring back "two".
        write(joinpath(dir, "a.txt"), "dirty\n")
        code, out, _ = run_ebb(dir, ["--auto", "--changes", "2", "restore", "a.txt"])
        @test code == 0
        @test read(joinpath(dir, "a.txt"), String) == "two\n"

        # Default restore brings back the latest backed-up content.
        write(joinpath(dir, "a.txt"), "dirty again\n")
        code, out, _ = run_ebb(dir, ["--auto", "restore", "a.txt"])
        @test read(joinpath(dir, "a.txt"), String) == "three\n"

        # log shows absolute numbers, newest first.
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test code == 0
        lines = split(strip(out), "\n")
        @test length(lines) == 4
        @test startswith(lines[1], "4 ")
        @test startswith(lines[end], "1 ")

        # --show touch changes nothing on disk.
        write(joinpath(dir, "a.txt"), "four\n")
        code, out, _ = run_ebb(dir, ["--show", "touch", "a.txt"])
        @test occursin("Would create change 5", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test length(split(strip(out), "\n")) == 4
        code, out, _ = run_ebb(dir, ["ls", "a.txt"])
        @test occursin("changed since backup", out)

        # Rename on disk, then touch the new path: tracked as a rename.
        run_ebb(dir, ["touch", "a.txt"])  # change 5 backs up "four"
        mv(joinpath(dir, "a.txt"), joinpath(dir, "renamed.txt"))
        code, out, _ = run_ebb(dir, ["touch", "renamed.txt"])
        @test occursin("change 6", out)
        code, out, _ = run_ebb(dir, ["ls"])
        @test !occursin("a.txt\t", out)
        @test occursin("renamed.txt\tbacked up", out)

        # Touching an unchanged file creates no new change.
        code, out, _ = run_ebb(dir, ["touch", "renamed.txt"])
        @test occursin("Already backed up", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test length(split(strip(out), "\n")) == 6
    end

    # Nested repositories: created only via the internal API (future clone);
    # parent commands must stop at the boundary and report it.
    mktempdir() do dir
        write(joinpath(dir, "top.txt"), "top\n")
        run_ebb(dir, ["--auto", "touch", "top.txt"])
        sub = joinpath(dir, "sub")
        mkpath(sub)
        write(joinpath(sub, "inner.txt"), "inner\n")
        parent = Ebb.find_repo(dir)
        Ebb.create_repository(sub, "subrepo"; nested_in = parent)

        # Parent --all touch must not back up the nested file in the parent repo.
        code, out, _ = run_ebb(dir, ["--show", "--all", "touch", "."])
        @test code == 0
        @test occursin("separate repository 'subrepo'", out)
        @test !occursin("inner.txt", split(out, "\n")[1])

        # Inside the nested repository, ebb uses the nested store.
        code, out, _ = run_ebb(sub, ["--auto", "touch", "inner.txt"])
        @test code == 0
        @test occursin("Backed up 1 file(s) as change 1", out)
        nested_store = joinpath(dir, ".ebb", "repos")
        @test isdir(nested_store) && !isempty(readdir(nested_store))
    end

    # Errors in plain language, no repository created when aborted early.
    mktempdir() do dir
        code, out, err = run_ebb(dir, ["touch", "missing.txt"]; )
        @test code == 1
        @test occursin("No such file", err)
        @test !isdir(joinpath(dir, ".ebb"))

        code, _, err = run_ebb(dir, ["--opt-out", "touch", "missing.txt"])
        @test code == 1
    end

    # Fix-build pinning: strict initial touch, log prompt/show/auto,
    # current.toml repair, inapplicable-flag warnings.
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        write(joinpath(dir, "b.txt"), "bee\n")

        # Strict uniform rule: plain `touch .` in a fresh folder creates
        # the repository and backs up nothing.
        code, out, _ = run_ebb(dir, ["--auto", "touch", "."])
        @test code == 0
        @test occursin("Created repository", out)
        @test occursin("Nothing to back up", out)
        @test isfile(joinpath(dir, ".ebb", "config.toml"))
        # The repository name defaults to the folder name at creation.
        cfg = TOML.parsefile(joinpath(dir, ".ebb", "config.toml"))
        @test cfg["name"] == basename(dir)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("No changes recorded", out)
        code, out, _ = run_ebb(dir, ["ls", "a.txt"])
        @test occursin("not backed up", out)

        # --all touch . bootstraps everything (change 1), then two more changes.
        code, out, _ = run_ebb(dir, ["--all", "touch", "."])
        @test occursin("change 1", out)
        write(joinpath(dir, "a.txt"), "two\n")
        run_ebb(dir, ["touch", "a.txt"])
        write(joinpath(dir, "b.txt"), "bee2\n")
        run_ebb(dir, ["touch", "b.txt"])

        # Bare log prompts: a number limits, empty/EOF shows all.
        code, out, _ = run_ebb(dir, ["log"]; input = "2\n")
        @test code == 0
        @test occursin("Show all changes, or how many?", out)
        # Prompt shares the first output line (no newline after it): 2 shown changes.
        @test length(split(strip(out), "\n")) == 2
        code, out, _ = run_ebb(dir, ["log"]; input = "")
        @test length(split(strip(out), "\n")) == 3
        code, _, err = run_ebb(dir, ["log"]; input = "bogus\n")
        @test code == 1
        @test occursin("Please answer 'all'", err)

        # --show log reports the count only; --auto logs all without asking.
        code, out, _ = run_ebb(dir, ["--show", "log"])
        @test occursin("Would display 3 change(s).", out)
        @test !occursin("Backup:", out)
        code, out, _ = run_ebb(dir, ["--show", "--changes", "2", "log"])
        @test occursin("Would display 2 change(s).", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test !occursin("Show all changes", out)
        @test length(split(strip(out), "\n")) == 3

        # Deleted or damaged current.toml is rebuilt; ls stays correct.
        rm(joinpath(dir, ".ebb", "current.toml"))
        code, out, _ = run_ebb(dir, ["ls", "a.txt"])
        @test occursin("backed up", out)
        @test isfile(joinpath(dir, ".ebb", "current.toml"))
        write(joinpath(dir, ".ebb", "current.toml"), "this is = [not toml")
        code, out, _ = run_ebb(dir, ["ls", "a.txt"])
        @test occursin("backed up", out)

        # Inapplicable flags warn instead of being silently ignored.
        write(joinpath(dir, "a.txt"), "three\n")
        code, out, err = run_ebb(dir, ["--from", "main@1", "touch", "a.txt"])
        @test code == 0
        @test occursin("--from has no effect on 'touch'", err)
        code, out, err = run_ebb(dir, ["--tree", "--auto", "log"])
        @test occursin("no effect on 'log'", err)
    end

    # Restore scope: untracked files survive a default restore and are
    # deleted only when the scope is widened with --all.
    mktempdir() do dir
        write(joinpath(dir, "tracked.txt"), "v1\n")
        run_ebb(dir, ["--auto", "touch", "tracked.txt"])
        write(joinpath(dir, "tracked.txt"), "v2\n")
        run_ebb(dir, ["touch", "tracked.txt"])
        write(joinpath(dir, "loose.txt"), "loose\n")
        write(joinpath(dir, "tracked.txt"), "dirty\n")

        code, _, _ = run_ebb(dir, ["--auto", "restore", "."])
        @test code == 0
        @test read(joinpath(dir, "tracked.txt"), String) == "v2\n"
        @test isfile(joinpath(dir, "loose.txt"))

        code, _, _ = run_ebb(dir, ["--auto", "--all", "restore", "."])
        @test code == 0
        @test !isfile(joinpath(dir, "loose.txt"))
    end

    # Usage version, --help (general and per command), root naming default.
    @test occursin(Ebb.VERSION, Ebb.USAGE)
    proj = TOML.parsefile(joinpath(@__DIR__, "..", "Project.toml"))
    @test Ebb.VERSION == proj["version"]
    code, out, _ = run_ebb(pwd(), ["--help"])
    @test code == 0
    @test startswith(out, "ebb $(Ebb.VERSION)")
    code, out, _ = run_ebb(pwd(), ["touch", "--help"])
    @test code == 0
    @test occursin("ebb touch", out)
    code, out, _ = run_ebb(pwd(), ["--help", "edit"])
    @test occursin("ebb edit", out)
    code, _, _ = run_ebb(pwd(), ["--help", "bogus"])
    @test code == 2
    @test Ebb.default_repo_name("/", "My Disk") == "My Disk"
    @test Ebb.default_repo_name("/", "") == "repository"
    @test Ebb.default_repo_name("/tmp/example", "My Disk") == "example"

    # Short flags and command aliases (origin mapping).
    mktempdir() do dir
        mkpath(joinpath(dir, "sub"))
        write(joinpath(dir, "top.txt"), "top1\n")
        write(joinpath(dir, "sub", "inner.txt"), "inner1\n")
        code, out, _ = run_ebb(dir, ["-a", "touch", "."]; input = "\n")
        @test code == 0
        @test occursin("change 1", out)

        write(joinpath(dir, "sub", "inner.txt"), "inner2\n")
        code, out, _ = run_ebb(dir, ["-r", "touch", "."])
        @test occursin("change 2", out)

        code, out, _ = run_ebb(dir, ["-d", "-u", "log"])
        @test occursin("sub/inner.txt", out)
        code, out, _ = run_ebb(dir, ["-u", "-c2", "log"])
        @test length(split(strip(out), "\n")) == 2
        code, out, _ = run_ebb(dir, ["-f", "main@1", "-u", "log"])
        @test length(split(strip(out), "\n")) == 1
        code, out, _ = run_ebb(dir, ["-f", "$(basename(dir)):main@1", "-u", "log"])
        @test code == 0
        code, _, err = run_ebb(dir, ["-f", "nope:main", "-u", "log"])
        @test code == 1
        @test occursin("is not available here", err)

        # -i touch . backs up direct files only (inner stays changed).
        write(joinpath(dir, "loose.txt"), "loose\n")
        write(joinpath(dir, "sub", "inner.txt"), "inner3\n")
        code, out, _ = run_ebb(dir, ["-i", "touch", "."])
        @test occursin("loose.txt", out)
        @test !occursin("inner.txt", out)

        # Aliases for implemented commands.
        code, out, _ = run_ebb(dir, ["list", "top.txt"])
        @test occursin("backed up", out)
        write(joinpath(dir, "top.txt"), "dirty\n")
        code, out, _ = run_ebb(dir, ["-u", "re", "top.txt"])
        @test read(joinpath(dir, "top.txt"), String) == "top1\n"
    end

    mktempdir() do dir
        write(joinpath(dir, "f.txt"), "x\n")
        code, _, err = run_ebb(dir, ["-p", "touch", "f.txt"])
        @test code == 1
        @test occursin("--opt-out was given", err)
        @test !isdir(joinpath(dir, ".ebb"))
        code, out, _ = run_ebb(dir, ["-u", "to", "f.txt"])
        @test occursin("change 1", out)
        code, out, _ = run_ebb(dir, ["-s", "ls", "f.txt"])
        @test occursin("backed up", out)
    end

    # ebb edit: inline prompt, spacing in log, empty keeps, --show, --from.
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "two\n")
        run_ebb(dir, ["touch", "a.txt"])

        code, out, _ = run_ebb(dir, ["--show", "edit"])
        @test occursin("Would edit change 2", out)
        code, out, _ = run_ebb(dir, ["edit"]; input = "Release notes here\n")
        @test code == 0
        @test occursin("Edited change 2", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("  Release notes here", out)
        @test occursin("Backup: a.txt", out)

        code, out, _ = run_ebb(dir, ["edit"]; input = "\n")
        @test occursin("Kept change 2", out)

        code, out, _ = run_ebb(dir, ["edit"]; input = "First custom\n")
        @test code == 0
        code, out, _ = run_ebb(dir, ["--from", "main@1", "edit"];
                               input = "First custom\n")
        @test code == 0
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        # Both changes now have user messages: blank line separates them.
        @test occursin("\n\n1 ", out)
        @test occursin("  First custom", out)
    end

    # ebb edit with pattern: --show lists, otherwise edits each match
    # sequentially (newest first); --auto keeps; errors are plain.
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "two\n")
        run_ebb(dir, ["touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "three\n")
        run_ebb(dir, ["touch", "a.txt"])

        code, out, _ = run_ebb(dir, ["--show", "edit", "Backup"])
        @test length(split(strip(out), "\n")) == 3
        @test !occursin("Edited", out)

        code, out, _ = run_ebb(dir, ["ed", "Backup"];
                               input = "Third edited\ny\nSecond edited\nyes\nFirst edited\n")
        @test code == 0
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("Third edited", out)
        @test occursin("Second edited", out)
        @test occursin("First edited", out)
        @test !occursin("Backup: a.txt", out)

        # --auto edit reads the message from stdin (here empty: keep).
        code, out, _ = run_ebb(dir, ["--auto", "edit", "edited"])
        @test occursin("Kept change 3", out)
        code, _, err = run_ebb(dir, ["edit", "zzz"])
        @test code == 1
        @test occursin("No changes match", err)
        code, _, err = run_ebb(dir, ["edit", "["])
        @test code == 1
        @test occursin("Invalid search pattern", err)
    end

    # ebb edit via $EDITOR: multi-line editor output is normalised to one line.
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "a.txt"])
        script = joinpath(dir, "fake-editor.sh")
        write(script, "#!/bin/sh\nprintf 'Edited via editor\\nsecond line\\n' > \"\$1\"\n")
        chmod(script, 0o755)
        ENV["EDITOR"] = script
        try
            code, out, _ = run_ebb(dir, ["edit"])
            @test code == 0
            @test occursin("Edited change 1", out)
        finally
            delete!(ENV, "EDITOR")
        end
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("  Edited via editor\n  second line", out)
    end

    # Piped message mode (-u edit reads stdin to EOF, single target,
    # remaining matches logged) and batch continue prompt defaulting to no.
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "two\n")
        run_ebb(dir, ["touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "three\n")
        run_ebb(dir, ["touch", "a.txt"])

        code, out, _ = run_ebb(dir, ["-u", "edit", "Backup"];
                               input = "Piped message\nsecond line\n")
        @test code == 0
        @test occursin("Edited change 3", out)
        @test occursin("2 more matching change(s) not edited", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("  Piped message\n  second line", out)
        @test occursin("Backup: a.txt", out)

        code, out, _ = run_ebb(dir, ["-u", "--from", "main@1", "edit"];
                               input = "For first\n")
        @test occursin("Edited change 1", out)

        # Blank lines inside a message are marked, not mistaken for separators.
        code, out, _ = run_ebb(dir, ["-u", "edit"]; input = "First\n\nThird\n")
        @test occursin("Edited change 3", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("  First\n  ·\n  Third", out)

        # Inline prompt shows a multiline current description as a header block.
        code, out, _ = run_ebb(dir, ["edit"]; input = "\n")
        @test occursin("Current description:", out)
        @test occursin("New description (Enter keeps current):", out)
        @test occursin("Kept change 3", out)

        # Inline batch: continue prompt reads EOF -> default no, stops.
        code, out, _ = run_ebb(dir, ["edit", "."]; input = "Batch one\n")
        @test code == 0
        @test occursin("Edit next matching change?", out)
        @test occursin("Stopped; 2 more matching change(s) not edited.", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("Batch one", out)
        @test occursin("For first", out)
    end

    # Object fan-out is 2x2; legacy 2-digit blobs still restore.
    mktempdir() do dir
        write(joinpath(dir, "f.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "f.txt"])
        blobs = String[]
        for (odir, _, files) in walkdir(joinpath(dir, ".ebb", "objects"))
            for f in files
                push!(blobs, relpath(joinpath(odir, f), dir))
            end
        end
        @test length(blobs) == 1
        @test occursin(r"^\.ebb/objects/[0-9a-f]{2}/[0-9a-f]{2}/[0-9a-f]{60}$", blobs[1])

        parts = splitpath(blobs[1])
        hash = parts[3] * parts[4] * parts[5]
        legacy = joinpath(dir, ".ebb", "objects", hash[1:2], hash[3:end])
        mkpath(dirname(legacy))
        mv(joinpath(dir, blobs[1]), legacy)
        write(joinpath(dir, "f.txt"), "dirty\n")
        code, _, _ = run_ebb(dir, ["--auto", "restore", "f.txt"])
        @test code == 0
        @test read(joinpath(dir, "f.txt"), String) == "one\n"
    end

    # Editor failure mid-batch: earlier edits stand, remaining count logged.
    mktempdir() do dir
        write(joinpath(dir, "a.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "two\n")
        run_ebb(dir, ["touch", "a.txt"])
        write(joinpath(dir, "a.txt"), "three\n")
        run_ebb(dir, ["touch", "a.txt"])
        script = joinpath(dir, "fail-editor.sh")
        write(script, raw"""#!/bin/sh
n=0
if [ -f .editor-count ]; then n=$(cat .editor-count); fi
n=$((n+1))
echo $n > .editor-count
if [ $n -ge 2 ]; then exit 1; fi
printf 'Editor batch %s\n' "$n" > "$1"
""")
        chmod(script, 0o755)
        ENV["EDITOR"] = script
        code = 0; out = ""; err = ""
        try
            code, out, err = run_ebb(dir, ["edit", "Backup"]; input = "y\n")
        finally
            delete!(ENV, "EDITOR")
        end
        @test code == 1
        @test occursin("Editor '", err) && occursin("failed", err)
        @test occursin("Stopped; 2 matching change(s) not edited.", out)
        code, out, _ = run_ebb(dir, ["--auto", "log"])
        @test occursin("Editor batch 1", out)
        @test occursin("Backup: a.txt", out)
    end

    # Genesis is the empty string, never a 64-zero hash-shaped value.
    mktempdir() do dir
        run_ebb(dir, ["--auto", "touch", "."])
        head = TOML.parsefile(joinpath(dir, ".ebb", "branches", "main", "head.toml"))
        @test head["head"] == ""
        @test head["depth"] == 0
        @test TOML.parsefile(joinpath(dir, ".ebb", "current.toml"))["head"] == ""
        @test TOML.parsefile(joinpath(dir, ".ebb", "path-index.toml"))["stamp"] == ""
        @test isempty(readdir(joinpath(dir, ".ebb", "changes")))

        write(joinpath(dir, "a.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "a.txt"])
        changes = readdir(joinpath(dir, ".ebb", "changes"))
        manifests = filter(f -> endswith(f, ".toml") && !endswith(f, ".touched.toml"), changes)
        @test length(manifests) == 1
        d = TOML.parsefile(joinpath(dir, ".ebb", "changes", manifests[1]))
        @test d["parent"] == ""
        @test manifests[1] == d["hash"] * ".toml"
        @test d["hash"] == Ebb.change_hash("", Ebb.parse_entries(d["entries"]))
        for (root, _, files) in walkdir(joinpath(dir, ".ebb"))
            for f in files
                @test !occursin(repeat("0", 64), read(joinpath(root, f), String))
                @test !endswith(f, ".tmp")
            end
        end
    end

    # Unique temp writes clean up on failure and leave no .tmp / .ebb-tmp files.
    mktempdir() do dir
        target = joinpath(dir, "data.toml")
        Ebb.atomic_write(target, io -> write(io, "ok\n"))
        @test read(target, String) == "ok\n"
        @test_throws ErrorException Ebb.atomic_write(target, io -> error("boom"))
        @test read(target, String) == "ok\n"
        @test readdir(dir) == ["data.toml"]

        write(joinpath(dir, "f.txt"), "one\n")
        run_ebb(dir, ["--auto", "touch", "f.txt"])
        write(joinpath(dir, "f.txt"), "dirty\n")
        run_ebb(dir, ["--auto", "restore", "f.txt"])
        @test read(joinpath(dir, "f.txt"), String) == "one\n"
        @test isempty(filter(f -> occursin("tmp", f), readdir(dir)))
    end

    # absnorm uses the platform path separator and preserves filesystem roots.
    mktempdir() do dir
        sep = Base.Filesystem.path_separator
        @test Ebb.absnorm(dir) == normpath(dir)
        @test Ebb.absnorm(dir * sep) == normpath(dir)
        @test Ebb.absnorm(joinpath(dir, "sub", "..") * sep) == normpath(dir)
        if Sys.isunix()
            @test Ebb.absnorm("/") == "/"
        end
    end

    # Linux disk_label reads the bare label printed by `findmnt -no LABEL`.
    if Sys.islinux()
        mktempdir() do bindir
            write(joinpath(bindir, "findmnt"), "#!/bin/sh\nprintf 'TestLabel\\n'\n")
            chmod(joinpath(bindir, "findmnt"), 0o755)
            old_path = get(ENV, "PATH", "")
            try
                ENV["PATH"] = bindir * ":" * old_path
                @test Ebb.disk_label("/") == "TestLabel"
            finally
                ENV["PATH"] = old_path
            end
        end
    end
end
