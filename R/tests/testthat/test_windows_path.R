windows_path_fixture <- function() {
  f <- new.env(parent = globalenv())
  sys.source(test_path("..", "..", "R", "compile.R"), f)
  f$.Platform <- list(OS.type = "windows")
  f$tbb_found <- function() {
    paths <- strsplit(Sys.getenv("PATH"), ";", fixed = TRUE)[[1]]
    any(file.exists(file.path(paths, "tbb.dll")))
  }
  # Keep the existing flag assignment inside the isolated test environment.
  f$assign <- function(x, value, envir) base::assign(x, value, envir = f)
  f
}

test_that("Windows TBB discovery follows the selected source layout", {
  f <- windows_path_fixture()
  root <- tempfile("Bridge Stan ")
  on.exit(unlink(root, recursive = TRUE))
  layouts <- c("math/lib/tbb", "stan/lib/stan_math/lib/tbb")
  for (layout in layouts) {
    tbb <- file.path(root, layout)
    dir.create(tbb, recursive = TRUE)
    file.create(file.path(tbb, "tbb.dll"))
    expect_equal(f$tbb_library_path(root), tbb)
    f$WINDOWS_PATH_SET <- FALSE
    withr::with_envvar(c(BRIDGESTAN = root, PATH = "existing"), {
      f$windows_dll_path_setup()
      expect_equal(Sys.getenv("PATH"), paste(tbb, "existing", sep = ";"))
      expect_equal(Sys.getenv("BRIDGESTAN"), root)
      expect_true(f$WINDOWS_PATH_SET)
    })
    unlink(root, recursive = TRUE)
  }
  for (layout in layouts) {
    dir.create(file.path(root, layout), recursive = TRUE)
    file.create(file.path(root, layout, "tbb.dll"))
  }
  expect_equal(f$tbb_library_path(root), file.path(root, layouts[1]))
})

test_that("missing DLLs leave PATH alone and custom PATH needs no source", {
  f <- windows_path_fixture()
  root <- tempfile()
  dir.create(file.path(root, "math/lib/tbb"), recursive = TRUE)
  on.exit(unlink(root, recursive = TRUE))
  expect_null(f$tbb_library_path(root))
  withr::with_envvar(c(BRIDGESTAN = root, PATH = "existing"), {
    f$windows_dll_path_setup()
    expect_equal(Sys.getenv("PATH"), "existing")
    expect_false(f$WINDOWS_PATH_SET)
  })
  custom <- file.path(root, "custom-tbb")
  dir.create(custom)
  file.create(file.path(custom, "tbb.dll"))
  withr::with_envvar(c(BRIDGESTAN = "unused-source", PATH = custom), {
    f$windows_dll_path_setup()
    expect_equal(Sys.getenv("PATH"), custom)
    expect_true(f$WINDOWS_PATH_SET)
  })
})
