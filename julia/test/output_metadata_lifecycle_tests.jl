module OutputMetadataLifecycleTests
using BridgeStan
using Test
using Base.Libc.Libdl: dlopen, dlsym, dlext, dlclose

collect_now() = GC.gc(true)
model(path, text) = StanModel(path, text; warn = false)
Base.@noinline temporary(path, text) = output_metadata(model(path, text))

function close_model(sm)
    finalize(sm)
    dlclose(sm.lib)
end

@testset "output_metadata lifetime and response" begin
    mktempdir() do dir
        path = joinpath(dir, "output_metadata_fixture.$dlext")
        source = joinpath(@__DIR__, "output_metadata_fixture.cpp")
        compiler = Cmd(Base.shell_split(get(ENV, "CXX", "c++")))
        shared = Sys.isapple() ? "-dynamiclib" : "-shared"
        run(`$compiler -std=c++11 $shared -fPIC $source -o $path`)
        lib = dlopen(path)
        count(sym) = @ccall $(dlsym(lib, sym))()::Cint
        callback = @cfunction(collect_now, Cvoid, ())
        configure = dlsym(lib, :fixture_collect)
        @ccall $configure(callback::Ptr{Cvoid})::Cvoid
        compact = """{"format":"bridgestan-output-metadata/1","outputs":[]}"""
        @test temporary(path, compact) == compact
        @test count(:fixture_early) == 0
        @test count(:fixture_results_freed) == 1
        GC.gc(true)
        @test count(:fixture_destroyed) == 1
        dlclose(lib)  # Balance the temporary model's dlopen.

        reordered = """ { "outputs" : [], "format" : "bridgestan-output-metadata/1" }\n"""
        sm = model(path, reordered)
        @test output_metadata(sm) == reordered
        @test count(:fixture_destroyed) == 0
        @test count(:fixture_results_freed) == 1
        close_model(sm)
        @test count(:fixture_destroyed) == 1
        @ccall $configure(C_NULL::Ptr{Cvoid})::Cvoid

        for text in (
            "[]",
            "{}",
            compact[1:(end-2)],
            compact * "{}",
            replace(compact, "/1" => "/2"),
            replace(compact, "[]" => "{}"),
            replace(compact, "[]" => "[\"\xff\"]"),
            replace(compact, "[]" => "[],\"outputs\":[]"),
        )
            sm = model(path, text)
            @test_throws ErrorException output_metadata(sm)
            @test count(:fixture_results_freed) == 1
            @test count(:fixture_errors_freed) == 0
            close_model(sm)
        end
        for (text, exception) in (("domain", StanDomainError), ("failure", ErrorException))
            sm = model(path, text)
            @test_throws exception(text) output_metadata(sm)
            @test count(:fixture_results_freed) == 0
            @test count(:fixture_errors_freed) == 1
            close_model(sm)
        end
        dlclose(lib)
    end
end
end
