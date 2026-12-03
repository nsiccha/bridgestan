using Test

# Exercise the Windows branch with private source trees. Only the OS/DLL
# search boundary is mocked; no compiler or native model is needed.
module WindowsPathFixture
const Sys = (iswindows = () -> true,)
include(joinpath(@__DIR__, "..", "src", "compile.jl"))
tbb_found() =
    any(path -> isfile(joinpath(path, "tbb.dll")), split(get(ENV, "PATH", ""), ';'))
end

@testset "Windows TBB source layout" begin
    f = WindowsPathFixture
    layouts =
        (joinpath("math", "lib", "tbb"), joinpath("stan", "lib", "stan_math", "lib", "tbb"))
    for layout in layouts
        mktempdir(prefix = "Bridge Stan ") do root
            tbb = joinpath(root, layout)
            mkpath(tbb)
            touch(joinpath(tbb, "tbb.dll"))
            @test f.tbb_library_path(root) == tbb
            f.WINDOWS_PATH_SET[] = false
            withenv("BRIDGESTAN" => root, "PATH" => "existing") do
                f.windows_dll_path_setup()
                @test ENV["PATH"] == tbb * ";existing"
                @test ENV["BRIDGESTAN"] == root
                @test f.WINDOWS_PATH_SET[]
            end
        end
    end
    mktempdir() do root
        for layout in layouts
            mkpath(joinpath(root, layout))
            touch(joinpath(root, layout, "tbb.dll"))
        end
        @test f.tbb_library_path(root) == joinpath(root, first(layouts))
    end
    mktempdir() do root
        mkpath(joinpath(root, first(layouts)))
        @test f.tbb_library_path(root) === nothing
        f.WINDOWS_PATH_SET[] = false
        withenv("BRIDGESTAN" => root, "PATH" => "existing") do
            f.windows_dll_path_setup()
            @test ENV["PATH"] == "existing"
            @test !f.WINDOWS_PATH_SET[]
        end
        custom = joinpath(root, "custom-tbb")
        mkpath(custom)
        touch(joinpath(custom, "tbb.dll"))
        withenv("BRIDGESTAN" => "unused-source", "PATH" => custom) do
            f.windows_dll_path_setup()
            @test ENV["PATH"] == custom
            @test f.WINDOWS_PATH_SET[]
        end
    end
end
