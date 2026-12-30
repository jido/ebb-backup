using Test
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
        code, out, _ = run_ebb(dir, ["log"])
        @test code == 0
        lines = split(strip(out), "\n")
        @test length(lines) == 4
        @test startswith(lines[1], "4 ")
        @test startswith(lines[end], "1 ")

        # --show touch changes nothing on disk.
        write(joinpath(dir, "a.txt"), "four\n")
        code, out, _ = run_ebb(dir, ["--show", "touch", "a.txt"])
        @test occursin("Would create change 5", out)
        code, out, _ = run_ebb(dir, ["log"])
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
        code, out, _ = run_ebb(dir, ["log"])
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
end
