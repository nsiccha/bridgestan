using BridgeStan
using Test
using Printf
using Suppressor

# The ability to detect a specific message is specific to Julia 1.8 and higher
# so we need to use a less specific test for older versions.
macro test_throw_string(s, ex)
    if VERSION >= v"1.8"
        return :(Test.@test_throws $(esc(s)) $(esc(ex)))
    else
        return :(Test.@test_throws $(esc(ErrorException)) $(esc(ex)))
    end
end

function load_test_model(name::String, with_data = true)
    bridgestan = BridgeStan.get_bridgestan_path()
    lib = joinpath(bridgestan, @sprintf("test_models/%s/%s_model.so", name, name))
    if with_data
        data = joinpath(bridgestan, @sprintf("test_models/%s/%s.data.json", name, name))
    else
        data = ""
    end
    return BridgeStan.StanModel(lib, data)
end

@testset "constructor" begin
    # no data
    load_test_model("stdnormal", false)
    # missing DSO
    @test_throws SystemError BridgeStan.StanModel("Not going to find it")
    # missing data
    @test_throws SystemError load_test_model("stdnormal")
    # exception in constructor
    @test_throw_string "find this text: datafails" load_test_model("throw_data", false)
end

@testset "name" begin
    b = load_test_model("stdnormal", false)
    @test BridgeStan.name(b) == "stdnormal_model"
end

@testset "model info" begin
    b = load_test_model("stdnormal", false)
    @test occursin("STAN_THREADS=true", BridgeStan.model_info(b))
end

@testset "param_num" begin
    b = load_test_model("full", false)
    @test BridgeStan.param_num(b) == 1
    @test BridgeStan.param_num(b; include_tp = false) == 1
    @test BridgeStan.param_num(b; include_gq = false) == 1
    @test BridgeStan.param_num(b; include_tp = false, include_gq = false) == 1
    @test BridgeStan.param_num(b; include_gq = true) == 3
    @test BridgeStan.param_num(b; include_tp = false, include_gq = true) == 3
    @test BridgeStan.param_num(b; include_tp = true) == 2
    @test BridgeStan.param_num(b; include_tp = true, include_gq = false) == 2
    @test BridgeStan.param_num(b; include_tp = true, include_gq = true) == 4
end

@testset "param_unc_num" begin
    b = load_test_model("simplex", false)
    @test BridgeStan.param_num(b) == 5
    @test BridgeStan.param_unc_num(b) == 4
end

@testset "param_names" begin
    b = load_test_model("matrix", false)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2"] ==
          BridgeStan.param_names(b)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2"] ==
          BridgeStan.param_names(b; include_tp = false)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2"] ==
          BridgeStan.param_names(b; include_gq = false)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2"] ==
          BridgeStan.param_names(b; include_tp = false, include_gq = false)
    @test [
        "A.1.1",
        "A.2.1",
        "A.3.1",
        "A.1.2",
        "A.2.2",
        "A.3.2",
        "B.1.1",
        "B.2.1",
        "B.3.1",
        "B.1.2",
        "B.2.2",
        "B.3.2",
    ] == BridgeStan.param_names(b; include_tp = true)
    @test [
        "A.1.1",
        "A.2.1",
        "A.3.1",
        "A.1.2",
        "A.2.2",
        "A.3.2",
        "B.1.1",
        "B.2.1",
        "B.3.1",
        "B.1.2",
        "B.2.2",
        "B.3.2",
    ] == BridgeStan.param_names(b; include_tp = true, include_gq = false)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2", "c"] ==
          BridgeStan.param_names(b; include_gq = true)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2", "c"] ==
          BridgeStan.param_names(b; include_tp = false, include_gq = true)
    @test [
        "A.1.1",
        "A.2.1",
        "A.3.1",
        "A.1.2",
        "A.2.2",
        "A.3.2",
        "B.1.1",
        "B.2.1",
        "B.3.1",
        "B.1.2",
        "B.2.2",
        "B.3.2",
        "c",
    ] == BridgeStan.param_names(b; include_tp = true, include_gq = true)
end

@testset "param_unc_names" begin
    b1 = load_test_model("matrix", false)
    @test ["A.1.1", "A.2.1", "A.3.1", "A.1.2", "A.2.2", "A.3.2"] ==
          BridgeStan.param_unc_names(b1)

    b2 = load_test_model("simplex", false)
    @test ["theta.1", "theta.2", "theta.3", "theta.4"] == BridgeStan.param_unc_names(b2)

end

function _covariance_constrain_transform(v, D)
    k = 0
    L = [j >= i ? (k += 1; v[k]) : 0 for i = 1:D, j = 1:D]'
    for d = 1:D
        L[d, d] = exp(L[d, d])
    end
    return L * L'
end

@testset "param_constrain" begin
    model = load_test_model("fr_gaussian")
    D = 4
    size = 16
    unc_size = 10
    a = randn(unc_size)
    B_expected = _covariance_constrain_transform(a, D)

    b = BridgeStan.param_constrain(model, a)
    B = reshape(b, (D, D))
    @test isapprox(B, B_expected)

    b = BridgeStan.param_constrain(model, a; include_tp = false)
    B = reshape(b, (D, D))
    @test isapprox(B, B_expected)

    b = BridgeStan.param_constrain(model, a; include_gq = false)
    B = reshape(b, (D, D))
    @test isapprox(B, B_expected)

    b = BridgeStan.param_constrain(model, a; include_tp = false, include_gq = false)
    B = reshape(b, (D, D))
    @test isapprox(B, B_expected)

    # out test
    scratch = zeros(16)
    b = BridgeStan.param_constrain!(model, a, scratch)
    @test b === scratch
    B = reshape(b, (D, D))
    @test isapprox(B, B_expected)
    scratch_wrong = zeros(10)
    @test_throws DimensionMismatch BridgeStan.param_constrain!(model, a, scratch_wrong)


    model2 = load_test_model("full", false)
    a = randn(BridgeStan.param_unc_num(model2))
    rng = StanRNG(model2, 1234)
    @test 1 == length(BridgeStan.param_constrain(model2, a))
    @test 2 == length(BridgeStan.param_constrain(model2, a; include_tp = true))
    @test 3 == length(BridgeStan.param_constrain(model2, a; include_gq = true, rng = rng))
    @test 4 == length(
        BridgeStan.param_constrain(
            model2,
            a;
            include_tp = true,
            include_gq = true,
            rng = rng,
        ),
    )

    # reproducibility
    @test isapprox(
        BridgeStan.param_constrain(
            model2,
            a;
            include_gq = true,
            rng = StanRNG(model2, 45678),
        ),
        BridgeStan.param_constrain(
            model2,
            a;
            include_gq = true,
            rng = StanRNG(model2, 45678),
        ),
    )

    # no seed or rng provided
    @test_throws ArgumentError BridgeStan.param_constrain(model2, a; include_gq = true)

    # exception handling
    model3 = load_test_model("throw_tp", false)
    y = rand(1)
    BridgeStan.param_constrain(model3, y)
    @test_throw_string "find this text: tpfails" BridgeStan.param_constrain(
        model3,
        y;
        include_tp = true,
    )

    model4 = load_test_model("throw_gq", false)
    rng_model4 = StanRNG(model4, 1234)
    BridgeStan.param_constrain(model4, y)
    @test_throw_string "find this text: gqfails" BridgeStan.param_constrain(
        model4,
        y;
        include_gq = true,
        rng = rng_model4,
    )
end

@testset "param_unconstrain" begin
    model = load_test_model("fr_gaussian")
    unc_size = 10
    a = randn(unc_size)
    b = BridgeStan.param_constrain(model, a)
    c = BridgeStan.param_unconstrain(model, b)
    @test isapprox(a, c)

    scratch = zeros(unc_size)
    c2 = BridgeStan.param_unconstrain!(model, b, scratch)
    @test c2 === scratch
    @test isapprox(a, c2)

    scratch_wrong = zeros(16)
    @test_throws DimensionMismatch BridgeStan.param_unconstrain!(model, b, scratch_wrong)
end

@testset "param_unconstrain input size" begin
    # Constrained and unconstrained sizes differ for a simplex (5 and 4).
    model = load_test_model("simplex", false)
    theta = fill(0.2, 5)
    expected = BridgeStan.param_unconstrain(model, theta)
    @test BridgeStan.param_constrain(model, expected) ≈ theta

    out = fill(NaN, 4)
    for bad in (theta[1:4], fill(0.2, 6))
        @test_throws DimensionMismatch BridgeStan.param_unconstrain!(model, bad, out)
        @test all(isnan, out)
    end
    @test BridgeStan.param_unconstrain!(model, theta, out) === out
    @test out == expected
end

@testset "param_unconstrain_json" begin
    model = load_test_model("gaussian")
    theta_unc = [0.2, log(1.9)]
    theta_json = "{\"mu\": 0.2, \"sigma\": 1.9}"
    theta_unc_test = BridgeStan.param_unconstrain_json(model, theta_json)
    @test isapprox(theta_unc, theta_unc_test)

    scratch = zeros(2)
    theta_unc_test2 = BridgeStan.param_unconstrain_json!(model, theta_json, scratch)
    @test theta_unc_test2 === scratch
    @test isapprox(theta_unc_test2, theta_unc)

    scratch_wrong = zeros(10)
    @test_throws DimensionMismatch BridgeStan.param_unconstrain_json!(
        model,
        theta_json,
        scratch_wrong,
    )

end


@testset "param_initialize" begin
    model = load_test_model("gaussian")
    rng = BridgeStan.new_rng(model, 1234)

    theta_unc = [0.2, log(1.9)]

    mu_json = "{\"mu\": 0.2}"
    mu_unc_test = BridgeStan.param_initialize(model, rng, mu_json)
    @test isapprox(theta_unc[1], mu_unc_test[1])

    sigma_json = "{\"sigma\": 1.9}"
    sigma_unc_test = BridgeStan.param_initialize(model, rng, sigma_json)
    @test isapprox(theta_unc[2], sigma_unc_test[2])


    scratch = zeros(2)
    theta_unc_test2 = BridgeStan.param_initialize!(model, rng, scratch)
    @test theta_unc_test2 === scratch

    scratch_wrong = zeros(10)
    @test_throws DimensionMismatch BridgeStan.param_initialize!(model, rng, scratch_wrong)

    @test_throws StanDomainError BridgeStan.param_initialize(
        model,
        rng,
        "{\"sigma\":-1}";
        max_tries = 2,
    )

end

function _log_jacobian(p)
    log.(p .* (1 .- p))
end

function _bernoulli(y, p)
    sum(yn -> yn .* log.(p) + (1 - yn) .* log.(1 .- p), y)
end

function _bernoulli_jacobian(y, p)
    _bernoulli(y, p) .+ _log_jacobian(p)
end

@testset "log_density" begin
    model = load_test_model("bernoulli")
    y = [0, 1, 0, 0, 0, 0, 0, 0, 0, 1]
    x = rand(BridgeStan.param_unc_num(model))
    x_unc = @. log(x / (1 - x))
    lp = BridgeStan.log_density(model, x_unc; propto = false, jacobian = false)
    @test isapprox([lp], _bernoulli(y, x))
    lp2 = BridgeStan.log_density(model, x_unc; propto = false, jacobian = true)
    @test isapprox([lp2], _bernoulli_jacobian(y, x))
    lp3 = BridgeStan.log_density(model, x_unc; propto = true, jacobian = true)
    @test isapprox([lp3], _bernoulli_jacobian(y, x))
    lp4 = BridgeStan.log_density(model, x_unc; propto = true, jacobian = false)
    @test isapprox([lp4], _bernoulli(y, x))

    model2 = load_test_model("throw_lp", false)
    y2 = rand(1)
    @test_throw_string "find this text: lpfails" BridgeStan.log_density(model2, y2)
end


@testset "exception class" begin
    # A std::domain_error (a failed argument check or reject()), which Stan's
    # samplers treat as rejecting the proposal, throws StanDomainError; any
    # other exception throws ErrorException. In throw_class, s overflows to
    # Inf at an unconstrained value of 1000 and gamma_lpdf's check fails,
    # do_reject = 1 calls reject(), and i = 0 indexes an array out of range.
    lib = joinpath(
        BridgeStan.get_bridgestan_path(),
        "test_models/throw_class/throw_class_model.so",
    )
    finite = StanModel(lib, """{"i": 1, "do_reject": 0}""")
    rejects = StanModel(lib, """{"i": 1, "do_reject": 1}""")
    bad_index = StanModel(lib, """{"i": 0, "do_reject": 0}""")
    ok, overflow, v = [0.0], [1000.0], [1.0]

    evaluations = [
        (sm, q) -> BridgeStan.log_density(sm, q),
        (sm, q) -> BridgeStan.log_density(sm, q; propto = false, jacobian = false),
        (sm, q) -> BridgeStan.log_density_gradient(sm, q),
        (sm, q) -> BridgeStan.log_density_hessian(sm, q),
        (sm, q) -> BridgeStan.log_density_hessian_vector_product(sm, q, v),
    ]
    for f in evaluations
        @test isfinite(first(f(finite, ok)))
        @test_throws StanDomainError f(finite, overflow)
        @test_throws StanDomainError f(rejects, ok)
        @test_throws ErrorException f(bad_index, ok)
    end

    # The message is BridgeStan's, unchanged, behind the type's name.
    e = try
        BridgeStan.log_density_gradient(finite, overflow)
    catch e
        e
    end
    @test e isa StanDomainError
    @test startswith(
        e.msg,
        "log_density_gradient() failed with exception: Exception: gamma_lpdf: " *
        "Random variable is inf, but must be positive finite!",
    )
    @test startswith(sprint(showerror, e), "StanDomainError: log_density_gradient()")
    @test_throw_string "find this text: rejected on purpose" BridgeStan.log_density(
        rejects,
        ok,
    )
    @test_throw_string "index 0 out of range" BridgeStan.log_density(bad_index, ok)

    # reject() in transformed parameters, through param_constrain.
    throw_tp = load_test_model("throw_tp", false)
    @test_throws StanDomainError BridgeStan.param_constrain(throw_tp, ok; include_tp = true)
end

@testset "threaded model: multi" begin

    function gaussian(x)
        return -0.5 * x' * x
    end

    function grad_gaussian(x)
        return -x
    end

    model = load_test_model("multi")
    nt = Threads.nthreads()
    @test nt > 1

    R = 1000
    ld = Vector{Bool}(undef, R * 2)
    g = Vector{Bool}(undef, R)

    Threads.@threads for it = 1:nt
        for r = it:nt:R
            x = randn(BridgeStan.param_num(model))
            lp = BridgeStan.log_density(model, x)
            ld[r] = isapprox(lp, gaussian(x))
        end

        for r = it:nt:R
            x = randn(BridgeStan.param_num(model))
            (lp, grad) = BridgeStan.log_density_gradient(model, x)

            ld[R+r] = isapprox(lp, gaussian(x))
            g[r] = isapprox(grad, grad_gaussian(x))
        end
    end

    @test all(ld)
    @test all(g)
end

# The bytes of this process in physical memory, on Linux.
function resident_bytes()
    GC.gc()
    pages = parse(Int, split(read("/proc/self/statm", String))[2])
    return pages * ccall(:getpagesize, Cint, ())
end

@testset "release_memory" begin
    model = load_test_model("ad_memory")
    N = 1_000_000
    mu = [0.25]
    x = range(0, 1, length = N)
    threads = 1:(Threads.nthreads(:interactive)+Threads.nthreads(:default))
    @test length(threads) > 1
    on_thread(f, tid) = fetch(BridgeStan._on_thread(f, tid))
    gradients() = [
        on_thread(() -> BridgeStan.log_density_gradient(model, mu), tid) for tid in threads
    ]

    # Only the threads that loaded the library or constructed the model have
    # autodiff memory in it yet.
    if Sys.islinux() || Sys.isapple()
        outcomes = BridgeStan.release_memory(model)
        @test length(outcomes) == length(threads)
        @test all(in((:released, :unused)), outcomes)
        @test count(==(:unused), outcomes) >= length(threads) - 2
    end

    base = Sys.islinux() ? resident_bytes() : 0
    before = gradients()
    @test all(lp_grad -> lp_grad[1] ≈ -0.5 * sum(abs2, mu[1] .+ x), before)
    @test all(lp_grad -> lp_grad[2] ≈ [-sum(mu[1] .+ x)], before)
    grown = Sys.islinux() ? resident_bytes() : 0

    if !(Sys.islinux() || Sys.isapple())
        @test_throws ErrorException BridgeStan.release_memory(model)
        return
    end
    @test BridgeStan.release_memory(model) == fill(:released, length(threads))
    if Sys.islinux()
        released = resident_bytes()
        # Each thread recorded N variables, which take well over 32 bytes each.
        @test grown - base > 32 * N * length(threads)
        # That memory is handed back. The C allocator may keep one freed vector of
        # N doubles for each thread but the first, up to a seventh of the growth.
        @test released - base < (grown - base) / 5
    end

    # The memory is used again, with the same results.
    @test gradients() == before
    @test BridgeStan.release_memory(model) == fill(:released, length(threads))
end

# Called when the model prints: asks to release the autodiff memory that the
# calculation in progress is using.
const PRINT_RELEASE = Ref(C_NULL)
const PRINT_RELEASE_CODES = Cint[]
function release_on_print(::Ptr{UInt8}, ::Csize_t)::Cvoid
    err = Ref{Cstring}()
    push!(PRINT_RELEASE_CODES, @ccall $(PRINT_RELEASE[])(err::Ref{Cstring})::Cint)
    return nothing
end

@testset "release_memory during a calculation" begin
    bridgestan = BridgeStan.get_bridgestan_path()
    lib = joinpath(bridgestan, "test_models/print/print_model.so")
    model = BridgeStan.StanModel(lib, ""; warn = false)
    PRINT_RELEASE[] = Base.Libc.Libdl.dlsym(model.lib, :bs_release_memory)
    set_print = Base.Libc.Libdl.dlsym(model.lib, :bs_set_print_callback)
    set_print_callback(callback) =
        @ccall $set_print(callback::Ptr{Cvoid}, C_NULL::Ptr{Cstring})::Cint

    @test set_print_callback(@cfunction(release_on_print, Cvoid, (Ptr{UInt8}, Csize_t))) ==
          0
    try
        @test BridgeStan.log_density_gradient(model, [0.2])[2] ≈ [-0.2]
    finally
        @test set_print_callback(C_NULL) == 0
    end
    # Each print was refused, changing nothing.
    @test !isempty(PRINT_RELEASE_CODES)
    @test all(==(2), PRINT_RELEASE_CODES)
    @test BridgeStan.log_density_gradient(model, [0.2])[2] ≈ [-0.2]
end


@testset "jacobian model tests" begin

    function _logp(y_unc)
        y = exp.(y_unc)
        -0.5 .* y .^ 2
    end

    function _propto_false(y_unc)
        -0.5 .* log(2 * pi)
    end

    function _jacobian_true(y_unc)
        y_unc
    end

    function _grad_logp(y_unc)
        y = exp.(y_unc)
        return -1 .* (y .^ 2)
    end

    function _grad_propto_false(y_unc)
        0
    end

    function _grad_jacobian_true(y_unc)
        1
    end

    function _hess_logp(y_unc)
        y = exp.(y_unc)
        -2.0 .* y .^ 2
    end

    function _hess_propto_false(y_unc)
        0
    end

    function _hess_jacobian_true(y_unc)
        0
    end

    @testset "log_density_gradient" begin
        model = load_test_model("jacobian", false)
        # test value, gradient, all combos +/- propto, +/- jacobian
        y = abs.(randn(1))
        y_unc = log.(y)
        ld, grad =
            BridgeStan.log_density_gradient(model, y_unc; propto = true, jacobian = true)
        @test isapprox(_logp(y_unc) .+ _jacobian_true(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc) .+ _grad_jacobian_true(y_unc), grad)

        ld, grad =
            BridgeStan.log_density_gradient(model, y_unc; propto = true, jacobian = false)
        @test isapprox(_logp(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc), grad)

        ld, grad =
            BridgeStan.log_density_gradient(model, y_unc; propto = false, jacobian = true)
        @test isapprox(_logp(y_unc) .+ _propto_false(y_unc) .+ _jacobian_true(y_unc), [ld])
        @test isapprox(
            _grad_logp(y_unc) .+ _grad_propto_false(y_unc) .+ _grad_jacobian_true(y_unc),
            grad,
        )

        ld, grad =
            BridgeStan.log_density_gradient(model, y_unc; propto = false, jacobian = false)
        @test isapprox(_logp(y_unc) .+ _propto_false(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc) .+ _grad_propto_false(y_unc), grad)

        # out parameters
        scratch = zeros(BridgeStan.param_unc_num(model))
        ld, grad = BridgeStan.log_density_gradient!(
            model,
            y_unc,
            scratch;
            propto = true,
            jacobian = true,
        )
        @test grad === scratch
        @test isapprox(_logp(y_unc) .+ _jacobian_true(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc) .+ _grad_jacobian_true(y_unc), grad)

        scratch_bad = zeros(BridgeStan.param_unc_num(model) + 10)
        @test_throws DimensionMismatch BridgeStan.log_density_gradient!(
            model,
            y_unc,
            scratch_bad;
            propto = true,
            jacobian = true,
        )

        y_unc_bad = zeros(length(y_unc) + 1)
        @test_throws DimensionMismatch BridgeStan.log_density_gradient(model, y_unc_bad)

        y_unc_bad = zeros(length(y_unc) - 1)
        @test_throws DimensionMismatch BridgeStan.log_density_gradient(model, y_unc_bad)

    end

    @testset "log_density_hessian" begin

        model = load_test_model("jacobian", false)
        # test value, gradient, hessian, all combos +/- propto, +/- jacobian
        y = abs.(randn(1))
        y_unc = log.(y)
        ld, grad, hess =
            BridgeStan.log_density_hessian(model, y_unc; propto = true, jacobian = true)
        @test isapprox(_logp(y_unc) .+ _jacobian_true(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc) .+ _grad_jacobian_true(y_unc), grad)
        @test isapprox(_hess_logp(y_unc) .+ _hess_jacobian_true(y_unc), hess)

        ld, grad, hes =
            BridgeStan.log_density_hessian(model, y_unc; propto = true, jacobian = false)
        @test isapprox(_logp(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc), grad)
        @test isapprox(_hess_logp(y_unc), hess)

        ld, grad, hess =
            BridgeStan.log_density_hessian(model, y_unc; propto = false, jacobian = true)
        @test isapprox(_logp(y_unc) .+ _propto_false(y_unc) .+ _jacobian_true(y_unc), [ld])
        @test isapprox(
            _grad_logp(y_unc) .+ _grad_propto_false(y_unc) .+ _grad_jacobian_true(y_unc),
            grad,
        )
        @test isapprox(
            _hess_logp(y_unc) .+ _hess_propto_false(y_unc) .+ _hess_jacobian_true(y_unc),
            hess,
        )

        ld, grad, hess =
            BridgeStan.log_density_hessian(model, y_unc; propto = false, jacobian = false)
        @test isapprox(_logp(y_unc) .+ _propto_false(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc) .+ _grad_propto_false(y_unc), grad)
        @test isapprox(_hess_logp(y_unc) .+ _hess_propto_false(y_unc), hess)

        # out parameters
        dims = BridgeStan.param_unc_num(model)
        grad_scratch = zeros(dims)
        hess_scratch = zeros(dims^2)
        ld, grad, hess = BridgeStan.log_density_hessian!(
            model,
            y_unc,
            grad_scratch,
            hess_scratch;
            propto = true,
            jacobian = true,
        )
        @test grad === grad_scratch
        @test isapprox(_logp(y_unc) .+ _jacobian_true(y_unc), [ld])
        @test isapprox(_grad_logp(y_unc) .+ _grad_jacobian_true(y_unc), grad)
        @test isapprox(_hess_logp(y_unc) .+ _hess_jacobian_true(y_unc), hess)
        @test isapprox(
            _hess_logp(y_unc) .+ _hess_jacobian_true(y_unc),
            reshape(hess_scratch, (dims, dims)),
        )

        # force changes to prove underlying memory is same
        hess_scratch[1] = 3
        @test reshape(hess, (dims^2,)) == hess_scratch

        scratch_bad = zeros(BridgeStan.param_unc_num(model) + 10)
        @test_throws DimensionMismatch BridgeStan.log_density_hessian!(
            model,
            y_unc,
            scratch_bad,
            hess_scratch;
            propto = true,
            jacobian = true,
        )
        @test_throws DimensionMismatch BridgeStan.log_density_hessian!(
            model,
            y_unc,
            grad_scratch,
            scratch_bad;
            propto = true,
            jacobian = true,
        )


        y_unc_bad = zeros(length(y_unc) + 1)
        @test_throws DimensionMismatch BridgeStan.log_density_hessian(model, y_unc_bad)

        y_unc_bad = zeros(length(y_unc) - 1)
        @test_throws DimensionMismatch BridgeStan.log_density_hessian(model, y_unc_bad)

    end

end

@testset "bernoulli" begin
    # Bernoulli
    # make test_models/bernoulli/bernoulli_model.so

    model = load_test_model("bernoulli")

    @test BridgeStan.name(model) == "bernoulli_model"

    y = [0, 1, 0, 0, 0, 0, 0, 0, 0, 1]
    R = 1000

    for _ = 1:R
        x = rand(BridgeStan.param_num(model))
        q = @. log(x / (1 - x)) # unconstrained scale
        (log_density, gradient) =
            BridgeStan.log_density_gradient(model, q, jacobian = false)

        p = x[1]
        @test isapprox(log_density, _bernoulli(y, p))

        constrained_parameters = BridgeStan.param_constrain(model, q)
        @test isapprox(constrained_parameters, x)

        unconstrained_parameters =
            BridgeStan.param_unconstrain(model, constrained_parameters)
        @test isapprox(unconstrained_parameters, q)
    end

    @test isapprox(BridgeStan.param_num(model), 1)
    @test isapprox(BridgeStan.param_unc_num(model), 1)
end



@testset "threaded model: ode_sundials" begin

    model = load_test_model("ode_sundials")
    nt = Threads.nthreads()
    @test nt > 1
    seeds = rand(UInt32, nt)

    x = zeros(Float64, 0) # model is gq-only

    R = 1000
    out_size = BridgeStan.param_num(model; include_tp = false, include_gq = true)

    # to test the thread safety of our RNGs, we do two runs
    # the first we do in parallel
    gq1 = zeros(Float64, out_size, R)
    Threads.@threads for it = 1:nt
        rng = StanRNG(model, seeds[it]) # RNG is created per-thread
        for r = it:nt:R
            gq1[:, r] = BridgeStan.param_constrain(model, x; include_gq = true, rng = rng)
        end
    end

    # the second we do sequentially
    gq2 = zeros(Float64, out_size, R)
    for it = 1:nt
        rng = StanRNG(model, seeds[it])
        for r = it:nt:R
            gq2[:, r] = BridgeStan.param_constrain(model, x; include_gq = true, rng = rng)
        end
    end

    # these should be the same if the param_constrain is thread safe
    @test gq1 == gq2
end


@testset "gaussian" begin
    # Gaussian with positive constrained standard deviation
    # make test_models/gaussian/gaussian_model.so

    model = load_test_model("gaussian")

    theta = [0.2, 1.9]
    theta_unc = [0.2, log(1.9)]


    theta_test = BridgeStan.param_constrain(model, theta_unc)
    @test isapprox(theta, theta_test)

    theta_unc_test = BridgeStan.param_unconstrain(model, theta)
    @test isapprox(theta_unc, theta_unc_test)

    theta_json = "{\"mu\": 0.2, \"sigma\": 1.9}"
    theta_unc_j_test = BridgeStan.param_unconstrain_json(model, theta_json)
    @test isapprox(theta_unc, theta_unc_j_test)
end


@testset "fr_gaussian" begin
    # Full rank Gaussian
    # make test_models/fr_gaussian/fr_gaussian_model.so

    model = load_test_model("fr_gaussian")

    size = 16
    unc_size = 10

    @test isapprox(size, BridgeStan.param_num(model, include_tp = true, include_gq = true))
    @test isapprox(unc_size, BridgeStan.param_unc_num(model))

    D = 4
    a = randn(unc_size)
    b = BridgeStan.param_constrain(model, a)
    B = reshape(b, (D, D))
    B_expected = _covariance_constrain_transform(a, D)
    @test isapprox(B_expected, B)

    c = BridgeStan.param_unconstrain(model, b)
    @test isapprox(a, c)

    names = BridgeStan.param_names(model, include_tp = true, include_gq = true)
    name_eq = Vector{Bool}(undef, size)
    pos = 1
    for j = 1:4
        for i = 1:4
            name_eq[pos] = names[pos] == ("Omega." * string(i) * "." * string(j))
            pos = pos + 1
        end
    end
    @test all(name_eq)

    unc_names = BridgeStan.param_unc_names(model)
    name_unc_eq = Vector{Bool}(undef, unc_size)
    for n = 1:10
        name_unc_eq[n] = unc_names[n] == ("Omega." * string(n))
    end
    @test all(name_unc_eq)
end


@testset "simple" begin
    model = load_test_model("simple")

    D = 5
    y = rand(D)
    lp, grad, hess = BridgeStan.log_density_hessian(model, y)

    @test isapprox(-y, grad)
    using LinearAlgebra
    @test isapprox(-Matrix(1.0I, D, D), hess)

    v = rand(D)
    lp, Hvp = BridgeStan.log_density_hessian_vector_product(model, y, v)
    @test isapprox(-v, Hvp)
end

@testset "printing" begin
    m = load_test_model("print", false)
    theta = 0.2
    function f()
        println("Hello from Julia")
        BridgeStan.log_density(m, [theta])
    end

    out = @capture_out f()

    lines = split(out, "\n")
    @test strip(lines[1]) == "Hello from Julia"
    @test strip(lines[2]) == "Hi from Stan!"
    @test strip(lines[3]) == "theta = $theta"
end
