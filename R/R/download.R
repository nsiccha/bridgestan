current_version <- packageVersion("bridgestan")
DOGFOOD_SOURCE <- read.dcf(system.file(
  "dogfood-source.dcf",
  package = "bridgestan"
))
HOME_BRIDGESTAN <- path.expand(file.path("~", ".bridgestan"))
CURRENT_BRIDGESTAN <- file.path(
  HOME_BRIDGESTAN,
  paste0(
    "bridgestan-",
    current_version,
    "-dogfood-",
    substr(DOGFOOD_SOURCE[1, "Commit"], 1, 12)
  )
)

RETRIES <- 5

download_archive <- function(repo, commit, dest, staging) {
  url <- paste0(repo, "/archive/", commit, ".tar.gz")
  archive <- file.path(staging, paste0(commit, ".tar.gz"))
  on.exit(unlink(archive))
  for (i in seq_len(RETRIES)) {
    error <- tryCatch(
      {
        status <- download.file(
          url,
          destfile = archive,
          mode = "wb",
          quiet = TRUE
        )
        if (status != 0) {
          stop("Download returned status ", status)
        }
        NULL
      },
      error = identity
    )
    if (is.null(error)) {
      break
    }
    if (i == RETRIES) {
      stop(
        "Failed to download ",
        url,
        ": ",
        conditionMessage(error),
        call. = FALSE
      )
    }
    cat("Retrying (", i + 1, "/", RETRIES, ")...\n", sep = "")
    Sys.sleep(1)
  }
  unpacked <- file.path(staging, commit)
  dir.create(unpacked)
  status <- untar(archive, exdir = unpacked)
  if (status != 0) {
    stop("Failed to unpack ", url, call. = FALSE)
  }
  roots <- list.files(
    unpacked,
    full.names = TRUE,
    all.files = TRUE,
    no.. = TRUE
  )
  if (length(roots) != 1 || !dir.exists(roots[1])) {
    stop("Expected a single archive root directory in ", url, call. = FALSE)
  }
  if (dir.exists(dest)) {
    if (length(list.files(dest, all.files = TRUE, no.. = TRUE)) != 0) {
      stop("Archive destination is not empty: ", dest, call. = FALSE)
    }
    unlink(dest, recursive = TRUE)
  }
  if (!file.rename(roots[1], dest)) {
    stop("Failed to install archive at ", dest, call. = FALSE)
  }
}

get_bridgestan_src <- function() {
  dir.create(HOME_BRIDGESTAN, showWarnings = FALSE, recursive = TRUE)
  staging <- tempfile(pattern = ".download-", tmpdir = HOME_BRIDGESTAN)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE))
  src <- file.path(staging, "bridgestan")
  for (i in seq_len(nrow(DOGFOOD_SOURCE))) {
    pin <- DOGFOOD_SOURCE[i, ]
    dest <- if (pin["Path"] == ".") src else file.path(src, pin["Path"])
    download_archive(pin["Repo"], pin["Commit"], dest, staging)
  }
  # A completed install racing ours has exactly the same pinned source.
  if (
    !suppressWarnings(file.rename(src, CURRENT_BRIDGESTAN)) &&
      !file.exists(file.path(CURRENT_BRIDGESTAN, "Makefile"))
  ) {
    stop(
      "Failed to install BridgeStan source at ",
      CURRENT_BRIDGESTAN,
      call. = FALSE
    )
  }
}
