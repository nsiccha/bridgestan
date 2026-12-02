test_that("param_unconstrain checks the constrained input size", {
  # A simplex has five constrained and four unconstrained parameters.
  model <- load_model("simplex", include_data = FALSE)
  theta <- rep(0.2, 5)
  unconstrained <- model$param_unconstrain(theta)
  expect_length(unconstrained, 4)
  expect_equal(model$param_constrain(unconstrained), theta)
  for (bad in list(theta[1:4], rep(0.2, 6))) {
    expect_error(
      model$param_unconstrain(bad),
      "Incorrect number of constrained parameters"
    )
  }
  # Existing matrix-shaped input is flattened by the R wrapper.
  expect_equal(model$param_unconstrain(matrix(theta)), unconstrained)
})
