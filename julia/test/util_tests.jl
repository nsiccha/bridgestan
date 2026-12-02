using BridgeStan
using Base64
using Test

# Small GitHub-shaped archives exercise actual extraction without a network
# download or any writes to the shared source home.
@testset "isolated source download" begin
    mktempdir() do root
        archives = joinpath(root, "repo", "archive")
        mkpath(archives)
        write(
            joinpath(archives, "root.tar.gz"),
            base64decode(
                "H4sIAM4oEGsC/+3NQQrCMAAEwDzFH9hAyC98RA8RikJKGg/9fYMn8SyCOHPZZS/bylq3pde2ny/zrVyXewmfNg05pWcO7zmklz72GHPM4TSFL3hsfW7jPvynVmsPAAAAAAAAAAAA/JwDOSNiowAoAAA=",
            ),
        )
        write(
            joinpath(archives, "stan.tar.gz"),
            base64decode(
                "H4sIAM4oEGsC/+3PMQrCQBAF0D2KJ9AkLOY8IilsXNndQLy9g5VYiyC+1/zhN5+py620Sy/1fmhlredl37eePmsIx5yfGd4z5Jc7+nGaxjnthvQFa+unGvPpP8X31wQAAAAAAAAAAMDPeQCcYGZ0ACgAAA==",
            ),
        )
        write(
            joinpath(archives, "math.tar.gz"),
            base64decode(
                "H4sIAM4oEGsC/+3NQQrCMBQE0BzFE2hbgp6nSEEXEklS0Nv7cSWuRRDf28wwm6nLtbRzL/W+a2Wtx2Xbbz191hD2OT8zvGfILz32cZrGQ9oM6QvW1uca9+k/XeZ+SgAAAAAAAAAAAPycB7mGduQAKAAA",
            ),
        )
        repo = "file:///" * lstrip(replace(joinpath(root, "repo"), '\\' => '/'), '/')
        source = Dict(
            "repo" => repo,
            "commit" => "root",
            "submodules" => Dict(
                "stan" => Dict("repo" => repo, "commit" => "stan"),
                "math" => Dict("repo" => repo, "commit" => "math"),
            ),
        )
        home = joinpath(root, "homes")
        destination = joinpath(home, "current")
        install() = BridgeStan.get_bridgestan_src(; source, home, destination)
        install()
        @test read(joinpath(destination, "Makefile"), String) == "root"
        @test read(joinpath(destination, "stan", "source.txt"), String) == "stan"
        @test read(joinpath(destination, "math", "source.txt"), String) == "math"
        @test readdir(home) == ["current"]
        withenv("BRIDGESTAN" => destination) do
            @test BridgeStan.get_bridgestan_path(download = false) == destination
        end
        sentinel = joinpath(destination, "keep.txt")
        write(sentinel, "existing")
        install()
        @test read(sentinel, String) == "existing"
        @test readdir(home) == ["current"]
        rm(destination; recursive = true) # Exclusively owned by this test.
        write(joinpath(archives, "math.tar.gz"), "not an archive")
        @test_throws ErrorException install()
        @test !isdir(destination)
        @test isempty(readdir(home))
    end
end
