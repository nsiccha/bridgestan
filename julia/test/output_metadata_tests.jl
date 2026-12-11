using BridgeStan
using JSON
using Test

# Build test_models/output_metadata first. Its model, transformed-parameter and
# generated-quantity blocks reject unconditionally, so a query that ran any of
# them would throw.
const METADATA_LIB = joinpath(
    BridgeStan.get_bridgestan_path(),
    "test_models/output_metadata/output_metadata_model.so",
)

metadata_model(; N = 2, L = 2, labels = [1, 1, 2]) = StanModel(
    METADATA_LIB,
    "{\"N\": $N, \"L\": $L, \"labels\": $(labels)}",
    1234;
    warn = false,
)

output_types(metadata) =
    Dict(output["name"] => output["type"] for output in JSON.parse(metadata)["outputs"])

matrix(rows, cols) = Dict("name" => "matrix", "rows" => rows, "cols" => cols)

@testset "output_metadata" begin
    first_model = metadata_model()
    second_model = metadata_model(N = 3, L = 0, labels = [1, 2, 3])
    # Both instances are alive while their queries run on different threads.
    a, b = fetch.([Threads.@spawn(output_metadata(m)) for m in (first_model, second_model)])
    @test a isa String
    @test startswith(a, "{\"format\":\"bridgestan-output-metadata/1\",\"outputs\":[")

    parsed = JSON.parse(a)
    @test parsed["format"] == "bridgestan-output-metadata/1"
    @test [output["name"] for output in parsed["outputs"]] == [
        "alpha",
        "direct",
        "zero_outer",
        "ordinary",
        "square",
        "squares",
        "empty_array",
        "nested",
        "tuples",
        "z",
        "zv",
        "zm",
        "derived",
        "seeded",
        "count",
    ]
    blocks = Dict(output["name"] => output["block"] for output in parsed["outputs"])
    @test blocks["alpha"] == "parameters"
    @test blocks["derived"] == "transformed_parameters"
    @test blocks["count"] == "generated_quantities"

    # The sizes are those of each instance's data and transformed data.
    for (metadata, n, j, l) in ((a, 2, 2, 2), (b, 3, 3, 0))
        types = output_types(metadata)
        @test types["direct"] == matrix(n, 0)
        @test types["zero_outer"] == matrix(0, n)
        @test types["derived"] == matrix(j, 0)
        @test types["square"] == matrix(3, 3)
        @test types["empty_array"] == Dict(
            "name" => "array",
            "length" => 0,
            "element_type" =>
                Dict("name" => "array", "length" => n, "element_type" => matrix(2, 3)),
        )
        @test types["tuples"] == Dict(
            "name" => "array",
            "length" => l,
            "element_type" => Dict(
                "name" => "tuple",
                "num_elements" => 2,
                "element_types" => [matrix(n, 0), Dict("name" => "real")],
            ),
        )
        @test types["zm"] == Dict("name" => "complex_matrix", "rows" => 2, "cols" => 0)
    end

    # Every query of the same instance returns the same metadata.
    @test output_metadata(first_model) == a
end

@testset "output_metadata errors" begin
    sm = metadata_model()
    # A failed query throws BridgeStan's message (and frees it).
    @test_throws "model and metadata must not be null" BridgeStan._output_metadata(
        sm.lib,
        Ptr{BridgeStan.StanModelStruct}(C_NULL),
    )
    # A library without the capability: the error names the missing functions.
    lib = Base.Libc.Libdl.dlopen(Base.libm_name)
    @test_throws "no bs_output_metadata or bs_free_output_metadata" BridgeStan._output_metadata(
        lib,
        Ptr{BridgeStan.StanModelStruct}(C_NULL),
    )
end
