# Standalone C ABI checks: no Stan model, source download or package setup needed.
module ReleaseMemoryLifecycleTests
using Test
using Base.Libc.Libdl: dlsym, dlext, dlclose

module Wrapper
include(joinpath(@__DIR__, "..", "src", "model.jl"))
# This fixture does not depend on TBB or the Stan compilation toolchain.
windows_dll_path_setup() = nothing
end

@testset "release_memory error ownership" begin
    mktempdir() do dir
        library = joinpath(dir, "release_memory_fixture.$dlext")
        source = joinpath(@__DIR__, "release_memory_fixture.cpp")
        compiler = Cmd(Base.shell_split(get(ENV, "CXX", "c++")))
        shared = Sys.isapple() ? "-dynamiclib" : "-shared"
        run(`$compiler -std=c++11 $shared -fPIC $source -o $library`)
        model = Wrapper.StanModel(library)
        reset = dlsym(model.lib, :fixture_reset)
        calls = dlsym(model.lib, :fixture_calls)
        allocated = dlsym(model.lib, :fixture_allocated)
        freed = dlsym(model.lib, :fixture_freed)
        nthreads = Threads.nthreads(:interactive) + Threads.nthreads(:default)
        # Also works with the default single-thread Julia test invocation.
        # Run with --threads=2,1 to exercise both thread pools and multiple errors.
        for threaded in (false, true)
            expected_calls = threaded ? nthreads : 1
            for (code, outcome) in ((0, :released), (1, :unused), (2, :busy))
                @ccall $reset(code::Cint, threaded::Bool)::Cvoid
                result = Wrapper.release_memory(model)
                @test result isa Vector{Symbol}
                @test result == fill(outcome, expected_calls)
                @test (@ccall $calls()::Cint) == expected_calls
                @test (@ccall $allocated()::Cint) == 0
                @test (@ccall $freed()::Cint) == 0
            end
            @ccall $reset((-1)::Cint, threaded::Bool)::Cvoid
            @test_throws ErrorException("fixture release failure") Wrapper.release_memory(
                model,
            )
            @test (@ccall $calls()::Cint) == expected_calls
            @test (@ccall $allocated()::Cint) == expected_calls
            @test (@ccall $freed()::Cint) == expected_calls
        end
        finalize(model)
        dlclose(model.lib)
    end
end
end
