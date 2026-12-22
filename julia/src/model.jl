using Base.Libc.Libdl: dlsym, dllist, dlopen

struct StanModelStruct end

mutable struct StanRNGStruct end

"""
    StanModel(lib, data="", seed=204; stanc_args=[], make_args=[], warn=true)

A StanModel instance encapsulates a Stan model instantiated with data.

Construct a Stan model from the supplied library file path and data.
If lib is a path to a file ending in `.stan`, this will first compile
the model.  Compilation occurs if no shared object file exists for the
supplied Stan file or if a shared object file exists and the Stan file
has changed since last compilation.  This is equivalent to calling
[`compile_model`](@ref) and then the constructor of `StanModel`. If `warn` is
false, the warning about re-loading the same shared objects is suppressed.

Data should either be a string containing a JSON string literal, a
path to a data file ending in `.json`, or the empty string.

If seed is supplied, it is used to initialize the RNG used by the model's constructor.
"""
mutable struct StanModel
    lib::Ptr{Nothing}
    stanmodel::Ptr{StanModelStruct}
    const data::String
    const seed::UInt32
    const param_unc_num::Int

    function StanModel(
        lib::String,
        data::String = "",
        seed = 204;
        stanc_args::AbstractVector{String} = String[],
        make_args::AbstractVector{String} = String[],
        warn::Bool = true,
    )
        seed = convert(UInt32, seed)

        if !isfile(lib)
            throw(SystemError("File not found: $lib"))
        end

        if endswith(lib, ".stan")
            lib = compile_model(lib; stanc_args, make_args)
        end

        if warn && in(abspath(lib), dllist())
            @warn "Loading a shared object '" *
                  lib *
                  "' which is already loaded.\n" *
                  "If the file has changed since the last time it was loaded, this load may not update the library!"
        end

        if data != "" && endswith(data, ".json")
            if !isfile(data)
                throw(SystemError("Data file not found"))
            end
            data = open(data) do f
                read(f, String)
            end
        end

        windows_dll_path_setup()

        lib = dlopen(lib)

        err = Ref{Cstring}()
        stanmodel = @ccall $(dlsym(lib, :bs_model_construct))(
            data::Cstring,
            seed::UInt32,
            err::Ref{Cstring},
        )::Ptr{StanModelStruct}
        if stanmodel == C_NULL
            error(handle_error(lib, err, "bs_model_construct"))
        end

        # compute now to avoid re-computing in bounds checks later
        param_unc_num =
            @ccall $(dlsym(lib, :bs_param_unc_num))(stanmodel::Ptr{StanModelStruct})::Cint

        sm = new(lib, stanmodel, data, seed, param_unc_num)

        function f(sm)
            @ccall $(dlsym(sm.lib, :bs_model_destruct))(
                sm.stanmodel::Ptr{StanModelStruct},
            )::Cvoid
        end

        finalizer(f, sm)
    end
end

"""
    StanRNG(sm::StanModel, seed)

Construct a StanRNG instance from a `StanModel` instance and a seed.

This can be used in the [`param_constrain`](@ref) and
[`param_constrain!`](@ref) methods when using the generated quantities block.

This object is not thread-safe, one should be created per thread.
"""
mutable struct StanRNG
    lib::Ptr{Nothing}
    ptr::Ptr{StanRNGStruct}
    seed::UInt32

    function StanRNG(sm::StanModel, seed)
        seed = convert(UInt32, seed)

        err = Ref{Cstring}()

        ptr = @ccall $(dlsym(sm.lib, :bs_rng_construct))(
            seed::UInt32,
            err::Ref{Cstring},
        )::Ptr{StanRNGStruct}

        if ptr == C_NULL
            error(handle_error(sm.lib, err, "bs_rng_construct"))
        end

        stanrng = new(sm.lib, ptr, seed)

        function f(stanrng)
            @ccall $(dlsym(stanrng.lib, :bs_rng_destruct))(
                stanrng.ptr::Ptr{StanRNGStruct},
            )::Cvoid
        end

        finalizer(f, stanrng)
    end
end

"""
    new_rng(sm::StanModel, seed)

Construct a StanRNG instance from a `StanModel` instance and a seed.  This
function is a wrapper around the constructor `StanRNG`.

This can be used in the [`param_constrain`](@ref) and [`param_constrain!`](@ref) methods
when using the generated quantities block.

The StanRNG object created is not thread-safe, one should be created per thread.
"""
new_rng(sm::StanModel, seed) = StanRNG(sm, seed)

"""
    name(sm)

Return the name of the model `sm`
"""
function name(sm::StanModel)
    cstr = @ccall $(dlsym(sm.lib, :bs_name))(sm.stanmodel::Ptr{StanModelStruct})::Cstring
    unsafe_string(cstr)
end

"""
    model_info(sm)

Return information about the model `sm`.

This includes the Stan version and important
compiler flags.
"""
function model_info(sm::StanModel)
    cstr =
        @ccall $(dlsym(sm.lib, :bs_model_info))(sm.stanmodel::Ptr{StanModelStruct})::Cstring
    unsafe_string(cstr)
end

"""
    model_version(sm)

Return the BridgeStan version of the compiled model `sm`.
"""
function model_version(sm::StanModel)
    major = reinterpret(Ptr{Cint}, dlsym(sm.lib, "bs_major_version"))
    minor = reinterpret(Ptr{Cint}, dlsym(sm.lib, "bs_minor_version"))
    patch = reinterpret(Ptr{Cint}, dlsym(sm.lib, "bs_patch_version"))
    (unsafe_load(major), unsafe_load(minor), unsafe_load(patch))
end

"""
    param_num(sm; include_tp=false, include_gq=false)

Return the number of (constrained) parameters in the model.

This is the total of all the sizes of items declared in the `parameters` block
of the model. If `include_tp` or `include_gq` are true, items declared
in the `transformed parameters` and `generate quantities` blocks are included,
respectively.
"""
function param_num(sm::StanModel; include_tp::Bool = false, include_gq::Bool = false)
    @ccall $(dlsym(sm.lib, :bs_param_num))(
        sm.stanmodel::Ptr{StanModelStruct},
        include_tp::Bool,
        include_gq::Bool,
    )::Cint
end


"""
    param_unc_num(sm)

Return the number of unconstrained parameters in the model.

This function is mainly different from `param_num`
when variables are declared with constraints. For example,
`simplex[5]` has a constrained size of 5, but an unconstrained size of 4.
"""
function param_unc_num(sm::StanModel)
    @ccall $(dlsym(sm.lib, :bs_param_unc_num))(sm.stanmodel::Ptr{StanModelStruct})::Cint
end

"""
    param_names(sm; include_tp=false, include_gq=false)

Return the indexed names of the (constrained) parameters,
including transformed parameters and/or generated quantities as indicated.

For containers, indexes are separated by periods (.).

For example, the scalar `a` has indexed name `"a"`, the vector entry `a[1]`
has indexed name `"a.1"` and the matrix entry `a[2, 3]` has indexed names `"a.2.3"`.
Parameter order of the output is column major and more generally last-index major for containers.
"""
function param_names(sm::StanModel; include_tp::Bool = false, include_gq::Bool = false)
    cstr = @ccall $(dlsym(sm.lib, :bs_param_names))(
        sm.stanmodel::Ptr{StanModelStruct},
        include_tp::Bool,
        include_gq::Bool,
    )::Cstring
    string.(split(unsafe_string(cstr), ','))
end

"""
    param_unc_names(sm)

Return the indexed names of the unconstrained parameters.

For example, a scalar unconstrained parameter `b` has indexed name `b`
and a vector entry `b[3]` has indexed name `b.3`.
"""
function param_unc_names(sm::StanModel)
    cstr = @ccall $(dlsym(sm.lib, :bs_param_unc_names))(
        sm.stanmodel::Ptr{StanModelStruct},
    )::Cstring
    string.(split(unsafe_string(cstr), ','))
end

"""
    output_metadata(sm) -> String

Return the declared type and size of every parameter, transformed parameter and
generated quantity of `sm`, as JSON text in BridgeStan's
`bridgestan-output-metadata/1` format. Parse it with any JSON package.

The text is `{"format":"bridgestan-output-metadata/1","outputs":[...]}`. The
`outputs` list every declared output in declaration order, including empty ones
that have no entry in [`param_names`](@ref), such as a `matrix[N, 0]`. Each has a
`name`, a `block` (`parameters`, `transformed_parameters` or
`generated_quantities`) and a recursive `type`: for example
`{"name":"matrix","rows":2,"cols":0}`, or an `array` with a `length` and an
`element_type`. `docs/output-metadata.rst` in the BridgeStan sources describes
the format in full.

The sizes are those of this instance: they come from the data and seed `sm` was
constructed with, through its transformed data. Nothing else of the model runs:
no log density, transformed parameters or generated quantities. Query each
instance; another instance of the same model can have other sizes.

The model library must be compiled from a BridgeStan source that provides
`bs_output_metadata` (the nsiccha/bridgestan fork, from its 2.9.1); for an older
library `output_metadata` throws an error naming the missing C function. A failed
query throws BridgeStan's message as an `ErrorException`, or a
[`StanDomainError`](@ref) for a Stan domain error. The response must be a complete
JSON object with format `bridgestan-output-metadata/1` and an `outputs` array.
Object key order and whitespace are preserved in the returned string.
"""
function output_metadata(sm::StanModel)
    # The model finalizer owns the native object behind this raw pointer.
    return GC.@preserve sm _output_metadata(sm.lib, sm.stanmodel)
end

const OUTPUT_METADATA_FORMAT = "bridgestan-output-metadata/1"

function check_output_metadata(metadata::String)
    isvalid(metadata) || error("output_metadata: invalid UTF-8")
    envelope = try
        JSON.parse(metadata; duplicate_keys = :error)
    catch err
        err isa Union{ArgumentError,JSON.DuplicateKeyError} || rethrow()
        error("output_metadata: invalid JSON: ", sprint(showerror, err))
    end
    if !(envelope isa AbstractDict) ||
       get(envelope, "format", nothing) != OUTPUT_METADATA_FORMAT
        error(
            "output_metadata: unsupported metadata format, expected $OUTPUT_METADATA_FORMAT",
        )
    end
    get(envelope, "outputs", nothing) isa AbstractVector ||
        error("output_metadata: expected an outputs array")
    return metadata
end

# Look up C functions that a model library compiled from an older or upstream
# BridgeStan source lacks. The error names every one that `method` misses.
function optional_functions(lib::Ptr{Nothing}, method::String, symbols::Symbol...)
    functions = map(symbol -> dlsym(lib, symbol; throw_error = false), symbols)
    absent = [symbol for (symbol, f) in zip(symbols, functions) if f === nothing]
    isempty(absent) || error(
        "$method: the model library has no $(join(absent, " or ")); " *
        "compile it again with a BridgeStan source that provides $method.",
    )
    return functions
end

function _output_metadata(lib::Ptr{Nothing}, stanmodel::Ptr{StanModelStruct})
    query, free = optional_functions(
        lib,
        "output_metadata",
        :bs_output_metadata,
        :bs_free_output_metadata,
    )
    out = Ref{Cstring}(C_NULL)
    err = Ref{Cstring}(C_NULL)
    rc = @ccall $query(
        stanmodel::Ptr{StanModelStruct},
        out::Ref{Cstring},
        err::Ref{Cstring},
    )::Cint
    try
        rc == 0 || throw(stan_error(lib, err, rc, "output_metadata"))
        out[] == C_NULL && error("output_metadata: bs_output_metadata returned no result.")
        return check_output_metadata(unsafe_string(out[]))
    finally
        # Each successful query owns a separate allocation; a failed one sets none.
        out[] == C_NULL || @ccall $free(out[]::Cstring)::Cvoid
    end
end

"""
    param_constrain!(sm, theta_unc, out; include_tp=false, include_gq=false, rng=nothing)

Returns a vector constrained parameters given unconstrained parameters.
Additionally (if `include_tp` and `include_gq` are set, respectively)
returns transformed parameters and generated quantities.

If `include_gq` is `true`, then `rng` must be provided.
See `StanRNG` for details on how to construct RNGs.

The result is stored in the vector `out`, and a reference is returned. See
[`param_constrain`](@ref) for a version which allocates fresh memory.

This is the inverse of [`param_unconstrain!`](@ref).
"""
function param_constrain!(
    sm::StanModel,
    theta_unc::Vector{Float64},
    out::Vector{Float64};
    include_tp::Bool = false,
    include_gq::Bool = false,
    rng::Union{StanRNG,Nothing} = nothing,
)
    dims = param_num(sm; include_tp = include_tp, include_gq = include_gq)
    if length(theta_unc) != sm.param_unc_num
        throw(
            DimensionMismatch(
                "theta_unc must be same size as number of unconstrained parameters",
            ),
        )
    elseif length(out) != dims
        throw(
            DimensionMismatch("out must be same size as number of constrained parameters"),
        )
    end

    if rng === nothing
        if include_gq
            throw(ArgumentError("Must provide an RNG when including generated quantities"))
        end
        rng_ptr = C_NULL
    else
        rng_ptr = rng.ptr
    end

    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_param_constrain))(
        sm.stanmodel::Ptr{StanModelStruct},
        include_tp::Bool,
        include_gq::Bool,
        theta_unc::Ref{Cdouble},
        out::Ref{Cdouble},
        rng_ptr::Ptr{StanRNGStruct},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "param_constrain"))
    end
    out
end

"""
    param_constrain(sm, theta_unc; include_tp=false, include_gq=false, rng=nothing)

Returns a vector constrained parameters given unconstrained parameters.
Additionally (if `include_tp` and `include_gq` are set, respectively)
returns transformed parameters and generated quantities.

If `include_gq` is `true`, then `rng` must be provided.
See [`StanRNG`](@ref) for details on how to construct RNGs.

This allocates new memory for the output each call.
See [`param_constrain!`](@ref) for a version which allows
reusing existing memory.

This is the inverse of [`param_unconstrain`](@ref).
"""
function param_constrain(
    sm::StanModel,
    theta_unc::Vector{Float64};
    include_tp::Bool = false,
    include_gq::Bool = false,
    rng::Union{StanRNG,Nothing} = nothing,
)
    out = zeros(param_num(sm, include_tp = include_tp, include_gq = include_gq))
    param_constrain!(
        sm,
        theta_unc,
        out;
        include_tp = include_tp,
        include_gq = include_gq,
        rng = rng,
    )
end

"""
    param_unconstrain!(sm, theta, out)

Returns a vector of unconstrained params give the constrained parameters.

It is assumed that these will be in the same order as internally represented by the model (e.g.,
in the same order as [`param_names()`](@ref)).
If structured input is needed, use [`param_unconstrain_json!`](@ref)

The result is stored in the vector `out`, and a reference is returned. See
[`param_unconstrain`](@ref) for a version which allocates fresh memory.

This is the inverse of [`param_constrain!`](@ref).
"""
function param_unconstrain!(sm::StanModel, theta::Vector{Float64}, out::Vector{Float64})
    if length(theta) != param_num(sm)
        throw(
            DimensionMismatch(
                "theta must be same size as number of constrained parameters",
            ),
        )
    elseif length(out) != sm.param_unc_num
        throw(
            DimensionMismatch(
                "out must be same size as number of unconstrained parameters",
            ),
        )
    end
    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_param_unconstrain))(
        sm.stanmodel::Ptr{StanModelStruct},
        theta::Ref{Cdouble},
        out::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "param_unconstrain"))
    end
    out
end

"""
    param_unconstrain(sm, theta)

Returns a vector of unconstrained params give the constrained parameters.

It is assumed that these will be in the same order as internally represented by the model (e.g.,
in the same order as [`param_unc_names()`](@ref)).
If structured input is needed, use [`param_unconstrain_json`](@ref)

This allocates new memory for the output each call.
See [`param_unconstrain!`](@ref) for a version which allows
reusing existing memory.

This is the inverse of [`param_constrain`](@ref).
"""
function param_unconstrain(sm::StanModel, theta::Vector{Float64})
    out = zeros(sm.param_unc_num)
    param_unconstrain!(sm, theta, out)
end

"""
    param_unconstrain_json!(sm, theta, out)

This accepts a JSON string of constrained parameters and returns the unconstrained parameters.

The JSON is expected to be in the [JSON Format for CmdStan](https://mc-stan.org/docs/cmdstan-guide/json_apdx.html).

The result is stored in the vector `out`, and a reference is returned. See
[`param_unconstrain_json`](@ref) for a version which allocates fresh memory.
"""
function param_unconstrain_json!(sm::StanModel, theta::String, out::Vector{Float64})
    if length(out) != sm.param_unc_num
        throw(
            DimensionMismatch(
                "out must be same size as number of unconstrained parameters",
            ),
        )
    end

    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_param_unconstrain_json))(
        sm.stanmodel::Ptr{StanModelStruct},
        theta::Cstring,
        out::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "param_unconstrain_json"))
    end
    out
end

"""
    param_unconstrain_json(sm, theta)

This accepts a JSON string of constrained parameters and returns the unconstrained parameters.

The JSON is expected to be in the [JSON Format for CmdStan](https://mc-stan.org/docs/cmdstan-guide/json_apdx.html).

This allocates new memory for the output each call.
See [`param_unconstrain_json!`](@ref) for a version which allows
reusing existing memory.
"""
function param_unconstrain_json(sm::StanModel, theta::String)
    out = zeros(sm.param_unc_num)
    param_unconstrain_json!(sm, theta, out)
end


"""
    param_initialize!(sm, rng, out, theta=\"{}\"; init_radius=2.0, max_tries=100, jacobian=true)

Similar to [`param_unconstrain_json!`](@ref) but allows for
incomplete specifications of the parameters.
Any parameter not specified in the provided JSON will be randomly selected
uniformly from `[-init_radius, init_radius)`. The resulting point will be
checked for a finite log density value, and retried
up to the specified number of times. If all such retries fail, an error is raised.

The JSON is expected to be in the [JSON Format for CmdStan](https://mc-stan.org/docs/cmdstan-guide/json_apdx.html).

The result is stored in the vector `out`, and a reference is returned. See
[`param_initialize`](@ref) for a version which allocates fresh memory.
"""
function param_initialize!(
    sm::StanModel,
    rng::StanRNG,
    out::Vector{Float64},
    theta::String = "{}";
    init_radius::Float64 = 2.0,
    max_tries = 100,
    jacobian::Bool = true,
)
    if length(out) != sm.param_unc_num
        throw(
            DimensionMismatch(
                "out must be same size as number of unconstrained parameters",
            ),
        )
    end

    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_param_initialize))(
        sm.stanmodel::Ptr{StanModelStruct},
        theta::Cstring,
        rng.ptr::Ptr{StanRNGStruct},
        init_radius::Cdouble,
        max_tries::Cint,
        jacobian::Bool,
        out::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "param_initialize"))
    end
    out
end

"""
    param_initialize(sm, rng, theta=\"{}\"; init_radius=2.0, max_tries=100, jacobian=true)

Similar to [`param_unconstrain_json`](@ref) but allows for
incomplete specifications of the parameters.
Any parameter not specified in the provided JSON will be randomly selected
uniformly from `[-init_radius, init_radius)`. The resulting point will be
checked for a finite log density value, and retried
up to the specified number of times. If all such retries fail, an error is raised.

The JSON is expected to be in the [JSON Format for CmdStan](https://mc-stan.org/docs/cmdstan-guide/json_apdx.html).

This allocates new memory for the output each call.
See [`param_initialize!`](@ref) for a version which allows
reusing existing memory.
"""
function param_initialize(
    sm::StanModel,
    rng::StanRNG,
    theta::String = "{}";
    init_radius::Float64 = 2.0,
    max_tries = 100,
    jacobian::Bool = true,
)
    out = zeros(sm.param_unc_num)
    param_initialize!(
        sm,
        rng,
        out,
        theta;
        init_radius = init_radius,
        max_tries = max_tries,
        jacobian = jacobian,
    )
end

"""
    log_density(sm, q; propto=true, jacobian=true)

Return the log density of the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.
"""
function log_density(
    sm::StanModel,
    q::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    lp = Ref(0.0)
    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_log_density))(
        sm.stanmodel::Ptr{StanModelStruct},
        propto::Bool,
        jacobian::Bool,
        q::Ref{Cdouble},
        lp::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "log_density"))
    end
    lp[]
end


"""
    log_density_gradient!(sm, q, out; propto=true, jacobian=true)

Returns a tuple of the log density and gradient of the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.

The gradient is stored in the vector `out`, and a reference is returned. See
[`log_density_gradient`](@ref) for a version which allocates fresh memory.
"""
function log_density_gradient!(
    sm::StanModel,
    q::Vector{Float64},
    out::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    if length(q) != sm.param_unc_num
        throw(
            DimensionMismatch("q must be same size as number of unconstrained parameters"),
        )
    elseif length(out) != sm.param_unc_num
        throw(
            DimensionMismatch(
                "out must be same size as number of unconstrained parameters",
            ),
        )
    end
    lp = Ref(0.0)
    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_log_density_gradient))(
        sm.stanmodel::Ptr{StanModelStruct},
        propto::Bool,
        jacobian::Bool,
        q::Ref{Cdouble},
        lp::Ref{Cdouble},
        out::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "log_density_gradient"))
    end
    (lp[], out)
end

"""
    log_density_gradient(sm, q; propto=true, jacobian=true)

Returns a tuple of the log density and gradient of the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.

This allocates new memory for the gradient output each call.
See [`log_density_gradient!`](@ref) for a version which allows
reusing existing memory.
"""
function log_density_gradient(
    sm::StanModel,
    q::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    grad = zeros(sm.param_unc_num)
    log_density_gradient!(sm, q, grad; propto = propto, jacobian = jacobian)
end

"""
    log_density_hessian!(sm, q, out_grad, out_hess; propto=true, jacobian=true)

Returns a tuple of the log density, gradient, and Hessian  of the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.

The gradient is stored in the vector `out_grad` and the
Hessian is stored in `out_hess` and references are returned. See
[`log_density_hessian`](@ref) for a version which allocates fresh memory.
"""
function log_density_hessian!(
    sm::StanModel,
    q::Vector{Float64},
    out_grad::Vector{Float64},
    out_hess::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    dims = sm.param_unc_num
    if length(q) != dims
        throw(
            DimensionMismatch("q must be same size as number of unconstrained parameters"),
        )
    elseif length(out_grad) != dims
        throw(
            DimensionMismatch(
                "out_grad must be same size as number of unconstrained parameters",
            ),
        )
    elseif length(out_hess) != dims * dims
        throw(
            DimensionMismatch(
                "out_hess must be same size as (number of unconstrained parameters)^2",
            ),
        )
    end
    lp = Ref(0.0)
    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_log_density_hessian))(
        sm.stanmodel::Ptr{StanModelStruct},
        propto::Bool,
        jacobian::Bool,
        q::Ref{Cdouble},
        lp::Ref{Cdouble},
        out_grad::Ref{Cdouble},
        out_hess::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "log_density_hessian"))
    end
    (lp[], out_grad, reshape(out_hess, (dims, dims)))
end

"""
    log_density_hessian(sm, q; propto=true, jacobian=true)

Returns a tuple of the log density, gradient, and Hessian  of the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.

This allocates new memory for the gradient and Hessian output each call.
See [`log_density_hessian!`](@ref) for a version which allows
reusing existing memory.
"""
function log_density_hessian(
    sm::StanModel,
    q::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    dims = sm.param_unc_num
    grad = zeros(dims)
    hess = zeros(dims * dims)
    log_density_hessian!(sm, q, grad, hess; propto = propto, jacobian = jacobian)
end

"""
    log_density_hessian_vector_product!(sm, q, v, out; propto=true, jacobian=true)

Returns log density and the product of the Hessian of the log density with the vector `v`
at the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.

The product is stored in the vector `out` and a reference is returned. See
[`log_density_hessian_vector_product`](@ref) for a version which allocates fresh memory.
"""
function log_density_hessian_vector_product!(
    sm::StanModel,
    q::Vector{Float64},
    v::Vector{Float64},
    out::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    if length(q) != sm.param_unc_num
        throw(
            DimensionMismatch("q must be same size as number of unconstrained parameters"),
        )
    elseif length(v) != sm.param_unc_num
        throw(
            DimensionMismatch("v must be same size as number of unconstrained parameters"),
        )
    elseif length(out) != sm.param_unc_num
        throw(
            DimensionMismatch(
                "out must be same size as number of unconstrained parameters",
            ),
        )
    end
    lp = Ref(0.0)
    err = Ref{Cstring}()
    rc = @ccall $(dlsym(sm.lib, :bs_log_density_hessian_vector_product))(
        sm.stanmodel::Ptr{StanModelStruct},
        propto::Bool,
        jacobian::Bool,
        q::Ref{Cdouble},
        v::Ref{Cdouble},
        lp::Ref{Cdouble},
        out::Ref{Cdouble},
        err::Ref{Cstring},
    )::Cint
    if rc != 0
        throw(stan_error(sm.lib, err, rc, "log_density_hessian_vector_product"))
    end
    (lp[], out)
end

"""
    log_density_hessian_vector_product(sm, q, v; propto=true, jacobian=true)

Returns log density and the product of the Hessian of the log density with the vector `v`
at the specified unconstrained parameters.

This calculation drops constant terms that do not depend on the parameters if `propto` is `true`
and includes change of variables terms for constrained parameters if `jacobian` is `true`.

This allocates new memory for the output each call. See
[`log_density_hessian_vector_product!`](@ref) for a version which allows reusing
existing memory.
"""
function log_density_hessian_vector_product(
    sm::StanModel,
    q::Vector{Float64},
    v::Vector{Float64};
    propto::Bool = true,
    jacobian::Bool = true,
)
    out = zeros(sm.param_unc_num)
    log_density_hessian_vector_product!(sm, q, v, out; propto = propto, jacobian = jacobian)
end

"""
    release_memory(sm) -> Vector{Symbol}

Hand the memory that Julia's threads keep for automatic differentiation in the
model library of `sm` back to the operating system, typically once a fit is over.

Each gradient, Hessian or Hessian-vector product is recorded in the calling
thread's autodiff memory. Afterwards that memory is emptied but kept for the next
calculation, so a thread holds the memory of the largest calculation it has done
with a model library for as long as it lives. Destroying the model and Julia's
garbage collector do not return it. `release_memory` tells the operating system
that this memory holds nothing worth keeping, so the system takes its physical
memory back now. Nothing is freed: the next calculation uses the same memory
again, and gives the same results.

In a library compiled with `STAN_THREADS`, each thread has its own autodiff
memory, and `release_memory` runs on every Julia thread, interactive and default.
A thread busy with other work runs it once that work yields, so `release_memory`
waits for it. The result has one entry for each Julia thread, by thread id.
Without `STAN_THREADS`, one autodiff memory serves the whole process: it is
released on the calling thread, which must be the only one using the library, and
the result has a single entry. [`compile_model`](@ref) does not turn
`STAN_THREADS` on by itself; pass it `make_args = ["STAN_THREADS=true"]`.

Each entry is
- `:released` if the memory was handed back,
- `:unused` if the thread has not calculated anything with this library, so it
  holds no memory there, or
- `:busy` if a calculation was in progress on the thread (only possible when it
  calls back into Julia, as a print callback does); nothing is changed then.

Only the model library of `sm` is affected; all models loaded from the same
library share its memory. On Linux, `release_memory` then also asks the C library
to return the memory that calculations have freed (`malloc_trim`). glibc can still
keep the last blocks that a thread freed, up to a few tens of megabytes for each
thread, and uses them again. Only Linux and macOS support this; elsewhere
`release_memory` throws an error.

Threads that Julia does not run, such as the worker threads of a model's
`reduce_sum`, are not reached.
"""
function release_memory(sm::StanModel)
    release = only(optional_functions(sm.lib, "release_memory", :bs_release_memory))
    outcomes = if occursin("STAN_THREADS=true", model_info(sm))
        threads = 1:(Threads.nthreads(:interactive)+Threads.nthreads(:default))
        tasks = [
            _on_thread(() -> _release_memory_here(sm.lib, release), tid) for tid in threads
        ]
        # Wait for every thread before reporting any error.
        [fetch(task) for task in tasks]
    else
        [_release_memory_here(sm.lib, release)]
    end
    _trim_freed_memory()
    for outcome in outcomes
        outcome isa Exception && throw(outcome)
    end
    return Symbol[outcome for outcome in outcomes]
end

function _release_memory_here(lib::Ptr{Nothing}, release::Ptr{Nothing})
    err = Ref{Cstring}()
    rc = @ccall $release(err::Ref{Cstring})::Cint
    if rc == 0
        return :released
    elseif rc == 1
        return :unused
    elseif rc == 2
        return :busy
    end
    # Free each thread's native error before handing its result to the caller.
    # Throwing here would stop fetching the other threads' results too early.
    return ErrorException(handle_error(lib, err, "release_memory"))
end

# Run `f()` on Julia thread `tid` (as Base's `@threads :static` pins its tasks).
function _on_thread(f, tid::Integer)
    task = Task(f)
    task.sticky = true
    if ccall(:jl_set_task_tid, Cint, (Any, Cint), task, tid - 1) != 1
        error("release_memory: could not run a task on Julia thread $tid")
    end
    return schedule(task)
end

# glibc keeps memory that was freed, such as the storage that the lists of the
# autodiff memory outgrew, in its heaps until it is asked to return it.
function _trim_freed_memory()
    Sys.islinux() || return nothing
    try
        ccall(:malloc_trim, Cint, (Csize_t,), 0)
    catch err
        # A C library other than glibc (musl) has no malloc_trim.
        err isa ErrorException || rethrow()
    end
    return nothing
end

"""
    StanDomainError(msg)

The exception a [`StanModel`](@ref) method throws when the Stan program raised a
`std::domain_error`: a failed argument check (for example a distribution
argument that is not finite, or not positive where it must be) or `reject()`.
[`param_initialize`](@ref) also throws it when no initial value was found.

Stan's own samplers treat exactly this class as rejecting the proposal (its log
density is ``-\\infty``) and stop on every other exception, such as an index out of
range or a size mismatch. BridgeStan.jl throws those as `ErrorException`, so a
caller can tell the two apart:

```julia
lp = try
    log_density(sm, q)
catch e
    e isa StanDomainError || rethrow()
    -Inf
end
```

`msg` is BridgeStan's message for the exception, which names the failed check
and its location in the Stan program.
"""
struct StanDomainError <: Exception
    msg::String
end

Base.showerror(io::IO, e::StanDomainError) = print(io, "StanDomainError: ", e.msg)

# The exception for a nonzero code from a C function that returns one:
# -2 is a std::domain_error and -1 any other exception (bridgestan.h).
function stan_error(lib::Ptr{Nothing}, err::Ref{Cstring}, rc::Integer, method::String)
    msg = handle_error(lib, err, method)
    return rc == -2 ? StanDomainError(msg) : ErrorException(msg)
end

"""
    handle_error(lib::Ptr{Nothing}, err::Ref{Cstring}, method::String)

Retrieves the error message allocated in C++ and frees it before returning a copy.
"""
function handle_error(lib::Ptr{Nothing}, err::Ref{Cstring}, method::String)
    if err[] == C_NULL
        return "Unknown error in $method."
    else
        s = string(unsafe_string(err[]))
        @ccall $(dlsym(lib, "bs_free_error_msg"))(err[]::Cstring)::Cvoid
        return s
    end
end
