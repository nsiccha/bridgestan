test_that("RNG errors are freed through the model library", {
  # Isolate the native boundary so allocation failure needs no large allocation
  # and the error-message deallocator can verify its library selection.
  fixture <- new.env(parent = globalenv())
  sys.source(test_path("..", "..", "R", "bridgestan.R"), fixture)
  freed <- character()
  fixture$.C <- function(name, ..., PACKAGE) {
    if (name == "bs_rng_construct_R") {
      return(list(
        ptr_out = raw(8),
        err_msg = "RNG allocation failed",
        err_ptr = as.raw(1:8)
      ))
    }
    if (name == "bs_free_error_msg_R") {
      freed <<- c(freed, PACKAGE)
    }
    invisible(NULL)
  }
  expect_error(fixture$StanRNG$new("model_library", 1234), "RNG allocation failed")
  expect_identical(freed, "model_library")
})
