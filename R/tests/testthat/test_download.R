# Load the downloader into its own environment: tests never remove a user's
# shared source cache, and the fixture replaces only the network boundary.
download_fixture <- function() {
  fixture <- new.env(parent = globalenv())
  sys.source(test_path("..", "..", "R", "download.R"), fixture)
  sys.source(test_path("..", "..", "R", "compile.R"), fixture)
  fixture$HOME_BRIDGESTAN <- tempfile("bridgestan-test-")
  fixture$CURRENT_BRIDGESTAN <- file.path(fixture$HOME_BRIDGESTAN, "current")
  fixture$Sys.sleep <- function(...) NULL
  fixture$requests <- character()
  fixture$download.file <- function(url, destfile, ...) {
    fixture$requests <- c(fixture$requests, url)
    commit <- sub(".*/([a-f0-9]+)\\.tar\\.gz$", "\\1", url)
    root <- tempfile("archive-")
    dir.create(root)
    on.exit(unlink(root, recursive = TRUE))
    dir.create(file.path(root, "repository"))
    name <- if (commit == fixture$DOGFOOD_SOURCE[1, "Commit"]) {
      "Makefile"
    } else {
      "source.txt"
    }
    writeLines(commit, file.path(root, "repository", name))
    withr::with_dir(
      root,
      utils::tar(destfile, "repository", compression = "gzip")
    )
    0L
  }
  fixture
}

test_that("the pinned source and submodules install once into a private home", {
  f <- download_fixture()
  on.exit(unlink(f$HOME_BRIDGESTAN, recursive = TRUE))
  withr::local_envvar(c("BRIDGESTAN" = ""))
  expect_equal(f$get_bridgestan_path(download = FALSE), "")
  expect_equal(f$get_bridgestan_path(), f$CURRENT_BRIDGESTAN)
  expect_equal(
    readLines(file.path(f$CURRENT_BRIDGESTAN, "Makefile")),
    unname(f$DOGFOOD_SOURCE[1, "Commit"])
  )
  for (i in 2:nrow(f$DOGFOOD_SOURCE)) {
    expect_equal(
      readLines(file.path(
        f$CURRENT_BRIDGESTAN,
        f$DOGFOOD_SOURCE[i, "Path"],
        "source.txt"
      )),
      unname(f$DOGFOOD_SOURCE[i, "Commit"])
    )
  }
  expect_length(f$requests, 3)
  expect_equal(f$get_bridgestan_path(download = FALSE), f$CURRENT_BRIDGESTAN)
  expect_length(f$requests, 3)
  expect_equal(
    list.files(f$HOME_BRIDGESTAN, all.files = TRUE, no.. = TRUE),
    "current"
  )
})

test_that("download failure leaves no partial install or temporary directory", {
  f <- download_fixture()
  on.exit(unlink(f$HOME_BRIDGESTAN, recursive = TRUE))
  retrieve <- f$download.file
  f$download.file <- function(url, ...) {
    if (grepl(f$DOGFOOD_SOURCE[3, "Commit"], url, fixed = TRUE)) {
      stop("interrupted")
    }
    retrieve(url, ...)
  }
  expect_error(f$get_bridgestan_src(), "Failed to download")
  expect_false(dir.exists(f$CURRENT_BRIDGESTAN))
  expect_length(list.files(f$HOME_BRIDGESTAN, all.files = TRUE, no.. = TRUE), 0)
})

test_that("a complete concurrent installation is preserved", {
  f <- download_fixture()
  on.exit(unlink(f$HOME_BRIDGESTAN, recursive = TRUE))
  f$get_bridgestan_src()
  sentinel <- file.path(f$CURRENT_BRIDGESTAN, "keep.txt")
  writeLines("existing", sentinel)
  f$get_bridgestan_src()
  expect_equal(readLines(sentinel), "existing")
  expect_equal(
    list.files(f$HOME_BRIDGESTAN, all.files = TRUE, no.. = TRUE),
    "current"
  )
})
