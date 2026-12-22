#!/usr/bin/env Rscript

# Workflow 09 manuscript flow diagram.
#
# Cross-workflow counts are read from the compact, version-controlled reporting
# handoff under docs/reporting/workflow_09_inputs/current. W09 therefore does
# not reconstruct W01 or restore W02 merely to draw the flow diagram.

required <- c("dplyr", "ggplot2", "readr", "stringr", "here", "jsonlite", "httr2")
missing <- required[!vapply(required, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing) > 0) stop("Install required packages: ", paste(missing, collapse = ", "))

library(dplyr)
library(ggplot2)
library(readr)
library(stringr)
library(here)
library(jsonlite)
`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

out_dir <- here::here("visualisations")
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

input_dir <- Sys.getenv(
  "W09_INPUT_DIR",
  unset = here::here("docs", "reporting", "workflow_09_inputs", "current")
)
if (!dir.exists(input_dir)) stop("Workflow 09 compact input directory not found: ", input_dir, call. = FALSE)

read_stage <- function(stage) {
  p <- file.path(input_dir, paste0(tolower(stage), "_summary.json"))
  if (!file.exists(p)) stop("Missing compact Workflow 09 stage summary: ", p, call. = FALSE)
  x <- fromJSON(p, simplifyVector = FALSE)
  if (!identical(as.character(x$stage), stage)) stop("Stage mismatch in ", p, call. = FALSE)
  x
}
metric <- function(x, name) {
  z <- x$metrics[[name]]
  if (is.null(z) || !length(z)) stop("Missing metric ", name, " in ", x$stage, call. = FALSE)
  as.integer(z[[1L]])
}

w00 <- read_stage("W00")
w01 <- read_stage("W01")
w02 <- read_stage("W02")
w03 <- read_stage("W03")
w04 <- read_stage("W04")
w05 <- read_stage("W05")
w06 <- read_stage("W06")
w07 <- read_stage("W07")
w08 <- read_stage("W08")

source_path <- file.path(input_dir, "w01_source_summary.csv")
if (!file.exists(source_path)) stop("Missing W01 compact source summary: ", source_path, call. = FALSE)
source_meta <- read_csv(source_path, show_col_types = FALSE, progress = FALSE) |>
  transmute(
    code = as.character(source_code),
    database = as.character(database),
    hits = as.integer(manifestations),
    search_date = as.character(search_date)
  ) |>
  mutate(
    search_date_display = if_else(
      grepl("^\\d{4}-\\d{2}-\\d{2}$", search_date),
      format(as.Date(search_date), "%d-%m-%Y"),
      search_date
    )
  ) |>
  arrange(database)

if (!nrow(source_meta) || any(!nzchar(source_meta$code)) || anyDuplicated(source_meta$code)) {
  stop("Invalid W01 source summary", call. = FALSE)
}

# Report latest completed searches while keeping cumulative W01 hit counts unchanged.
# For manual sources, use the publication_date from the registered Zenodo record.
status <- fromJSON("docs/current_run/current_run_status.json", simplifyVector = FALSE)
latest_date <- as.character(status$search$search_date %||% "")
latest_codes <- names(status$search$sources %||% list())
if (!identical(as.character(status$progress$W00$status), "complete") ||
    !grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", latest_date) ||
    is.na(as.Date(latest_date))) stop("Incomplete W00 latest-search provenance", call. = FALSE)
manual <- fromJSON("user_input/monthly_manual_ris.json", simplifyVector = FALSE)$sources
if (!length(manual)) stop("Missing monthly manual Zenodo source registry", call. = FALSE)
zenodo_date <- function(doi, code) {
  id <- sub("^10[.]5281/zenodo[.]", "", as.character(doi))
  if (!grepl("^[0-9]+$", id)) stop("Invalid Zenodo DOI for ", code, call. = FALSE)
  token <- Sys.getenv("ZENODO_ACCESS_TOKEN", "")
  fetch_json <- function(url) {
    req <- httr2::request(url) |> httr2::req_timeout(60) |>
      httr2::req_error(is_error = function(resp) FALSE)
    if (nzchar(token)) req <- httr2::req_headers(req, Authorization = paste("Bearer", token))
    resp <- httr2::req_perform(req)
    if (httr2::resp_status(resp) == 404L) return(NULL)
    if (httr2::resp_status(resp) != 200L)
      stop("Zenodo metadata lookup for ", code, ": HTTP ", httr2::resp_status(resp))
    httr2::resp_body_json(resp, simplifyVector = FALSE)
  }
  z <- fetch_json(paste0("https://zenodo.org/api/records/", id))
  mode <- "published"
  if (is.null(z)) {
    if (!nzchar(token)) stop("Private Zenodo draft requires credentials for ", code)
    z <- fetch_json(paste0("https://zenodo.org/api/deposit/depositions/", id))
    if (is.null(z)) stop("Zenodo draft/record ", id, " not found for ", code)
    mode <- if (isTRUE(z$submitted)) "deposition_published" else "draft"
  }
  # Drafts can have reserved DOIs, but a DOI reservation is not publication.
  actual_doi <- as.character(z$pids$doi$identifier %||% z$doi %||%
    z$metadata$doi %||% z$metadata$prereserve_doi$doi %||% "")
  if (nzchar(actual_doi) &&
      !identical(tolower(actual_doi), tolower(as.character(doi))))
    stop("Zenodo DOI mismatch for ", code, call. = FALSE)
  date <- as.character(z$metadata$publication_date %||% z$metadata$publicationdate %||% "")
  if (identical(mode, "draft")) {
    # A draft creation date is a record-provenance date, not a publication date.
    date <- substr(as.character(z$created %||% ""), 1L, 10L)
  }
  if (!grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", date) || is.na(as.Date(date)))
    stop("No verifiable Zenodo date for ", code, " (", mode, ")", call. = FALSE)
  attr(date, "date_type") <- if (identical(mode, "draft")) "draft_created" else "published"
  date
}
manual_date_info <- lapply(names(manual), function(code) zenodo_date(manual[[code]]$zenodo_doi, code))
names(manual_date_info) <- names(manual)
manual_date_types <- vapply(manual_date_info, function(z) attr(z, "date_type"), character(1))
manual_dates <- vapply(manual_date_info, as.character, character(1))
# A Zenodo draft creation date is not a search or publication date. For draft
# sources use the archived W01 source-level search date instead.
for (code in names(manual_dates)) {
  if (identical(manual_date_types[[code]], "draft_created")) {
    original <- as.character(source_meta$search_date[source_meta$code == code])
    if (length(original) != 1L || !grepl("^\\d{4}-\\d{2}-\\d{2}$", original) ||
        is.na(as.Date(original)))
      stop("Manual draft lacks W01 search-date provenance for ", code)
    manual_dates[[code]] <- original
    manual_date_types[[code]] <- "w01_source_search_date"
  }
}
missing_codes <- setdiff(source_meta$code, union(latest_codes, names(manual_dates)))
if (length(missing_codes)) stop("Unregistered W09 source: ",
                                 paste(missing_codes, collapse = ", "), call. = FALSE)
source_meta$search_date <- vapply(source_meta$code, function(code) {
  if (code %in% names(manual_dates)) manual_dates[[code]] else latest_date
}, character(1))
source_meta$search_date_display <- format(as.Date(source_meta$search_date), "%d-%m-%Y")

# W00 search hits (before W01 filtering/deduplication) and W01 source
# manifestations are distinct accounting units. Never pass off the latter as
# an additive, database-specific raw search result table.
cc_hits <- as.integer(w00$metrics$citation_chasing_records %||% 0L)
db_hits <- as.integer(w00$metrics$database_search_results %||% NA_integer_)
combined_hits <- as.integer(w00$metrics$combined_search_results %||% NA_integer_)
if(anyNA(c(cc_hits,db_hits,combined_hits)) ||
   db_hits < 0L || cc_hits < 0L || combined_hits != db_hits + cc_hits)
  stop("W00 combined search hits do not equal database hits plus citation-chasing hits",call.=FALSE)
if (cc_hits > 0L) {
  # The raw database source counts must be separately certified from W00.
  # W01 manifestations include citation-chasing records assigned to Lens
  # and OpenAlex and cannot be reused as raw database search hits.
  source_counts_path <- file.path(input_dir,"w00_database_search_hits.csv")
  if (!file.exists(source_counts_path))
    stop(paste("W09 additive flow diagram requires verified raw W00 per-database",
               "counts in",source_counts_path,
               "; current w01_source_summary.csv includes CC and is not additive."),
         call.=FALSE)
  db <- readr::read_csv(source_counts_path,show_col_types=FALSE)
  if(!all(c("source_code","hits")%in%names(db)) || anyDuplicated(db$source_code))
    stop("Invalid raw W00 database source counts",call.=FALSE)
  if(!setequal(as.character(db$source_code),as.character(source_meta$code)))
    stop("W00 source-count inventory differs from the W01 database inventory",call.=FALSE)
  db_counts <- as.integer(db$hits[match(source_meta$code,db$source_code)])
  if(anyNA(db_counts)||any(db_counts<0L)||sum(db_counts)!=db_hits)
    stop("Raw W00 per-database counts do not reconcile to W00 database hit total",call.=FALSE)
  source_meta$hits <- db_counts
  source_meta <- dplyr::bind_rows(source_meta,tibble::tibble(
    code="citation_chasing",database="Citation chasing",
    hits=cc_hits,search_date=latest_date,
    search_date_display=format(as.Date(latest_date),"%d-%m-%Y")
  )) |> dplyr::arrange(database)
}

cat("PASS: manual Zenodo dates (published or draft creation): ",
    paste(names(manual_dates), manual_dates, manual_date_types, collapse = "; "), "\n")

n_combined <- combined_hits
n_deduplicated <- metric(w01, "canonical_records")
n_duplicates_removed <- n_combined - n_deduplicated
n_enriched <- metric(w02, "enriched_records")
n_w03 <- metric(w03, "retraction_exclusions")
n_screened_ta <- metric(w04, "records")
n_w04 <- metric(w04, "excluded")
n_w04_retained <- metric(w04, "retained")
n_species_none <- metric(w05, "none_records")
n_w07_late <- metric(w07, "late_automatic_exclusions")
n_final_included <- metric(w08, "canonical_records")
n_excluded <- metric(w08, "excluded_records")
n_geography_coded <- metric(w08, "geography_with")
n_geography_uncoded <- metric(w08, "geography_without")
n_topic_coded <- metric(w08, "topic_with")
n_topic_uncoded <- metric(w08, "topic_without")

# Final post-screening exclusions are recorded separately from W04 because they
# arise during species/topic/final adjudication rather than title/abstract screening.
n_post_w04_excluded <- n_w04_retained - n_final_included
# W04 screening retention precedes the 418 subsequent exclusions.
# Keep the initial W04 count distinct from the W08 final included population.
stopifnot(n_w04_retained == n_final_included + n_post_w04_excluded)
n_downstream_excluded <- n_post_w04_excluded
n_final_excluded_after_retractions <- n_w04 + n_downstream_excluded

# Reconcile final exclusions using the authoritative W08 record-level ledger.
# W04 interim screening totals remain provenance, not the final flow population.
exclusion_file <- Sys.getenv("W08_EXCLUSIONS_CSV",
  unset = "workflow08_reporting_state/workflow08_excluded_records.csv")
if (!file.exists(exclusion_file)) stop("Final W08 exclusion ledger missing: ", exclusion_file)
w08_exclusions <- read.csv(exclusion_file, stringsAsFactors = FALSE, check.names = FALSE)
if (!all(c("record_id","exclusion_stage","exclusion_reason") %in% names(w08_exclusions)))
  stop("W08 exclusion ledger lacks required attribution fields")
if (nrow(w08_exclusions) != n_excluded ||
    anyDuplicated(w08_exclusions$record_id))
  stop("W08 excluded-record ledger does not reconcile to final W08 population")
post <- w08_exclusions[!w08_exclusions$exclusion_stage %in% c("workflow03","workflow04"),,drop=FALSE]
if(nrow(post) != n_post_w04_excluded)
  stop("W08 post-W04 exclusions do not reconcile to the screening stage")
n_species_excluded_final <- sum(post$exclusion_reason %in%
  c("species_none_deterministic_exclusion","species_none_human_exclusion"))
n_late_excluded_final <- sum(post$exclusion_stage == "workflow07_late")
n_review_other_excluded_final <- nrow(post) - n_species_excluded_final - n_late_excluded_final
if(n_review_other_excluded_final < 0L) stop("W08 exclusion attribution is inconsistent")


stopifnot(
  sum(source_meta$hits) == n_combined,
  n_combined - n_deduplicated == n_duplicates_removed,
  n_deduplicated - n_w03 == n_screened_ta,
  n_w04 + n_w04_retained == n_screened_ta,
  n_w04_retained - n_post_w04_excluded == n_final_included,
  n_deduplicated == n_final_included + n_excluded,
  n_geography_coded + n_geography_uncoded == n_final_included,
  n_topic_coded + n_topic_uncoded == n_final_included,
  n_post_w04_excluded >= n_species_none + n_w07_late
)

# Preserve W00 raw retrievals for the monthly audit ledger.
source_counts <- setNames(source_meta$hits, source_meta$database)
raw_meta <- source_meta
raw_duplicates <- n_duplicates_removed
source("scripts/reporting/distinct_source_results.R")
n_combined <- distinct_source_results(input_dir)
db_summary <- read.csv(source_path)
source_meta <- filter(source_meta, code != "citation_chasing")
source_meta$hits <- db_summary$canonical_works[match(source_meta$code, db_summary$source_code)]
n_duplicates_removed <- n_combined - n_deduplicated
stopifnot(sum(source_meta$hits)==n_combined, n_duplicates_removed>=0,
          n_deduplicated==fromJSON(file.path(input_dir,"w01_source_manifest.json"))$canonical_records)
database_results <- setNames(source_meta$hits,source_meta$database)
valid_source_dates <- source_meta$search_date[grepl("^\\d{4}-\\d{2}-\\d{2}$", source_meta$search_date)]
search_update_date <- if (length(valid_source_dates)) max(valid_source_dates) else ""
fmt <- function(x) format(as.integer(x), big.mark = ",", scientific = FALSE, trim = TRUE)
font_family <- "sans"
database_title_size <- 2.95
database_header_size <- 2.20
database_name_size <- 2.20
database_value_size <- 2.20
main_box_text_size <- 2.95
phase_label_size <- 3.20

# -------------------------------------------------------------------------
# 5. DIAGRAM GEOMETRY
# -------------------------------------------------------------------------

box <- function(id, x, y, w, h, label, stage) {
  data.frame(id, x, y, w, h, label, stage, stringsAsFactors = FALSE)
}

process_box_w <- 2.75
main_x <- 3.65
side_x <- 7.05

# The search-source panel is always one box. To keep a consistent visual
# grammar as the database set grows, it uses two columns for <=6 databases and
# three columns for >6 databases. Each entry retains the source-specific hit
# count and search date.
n_source_cols <- if (nrow(source_meta) <= 10L) 2L else 3L
n_source_rows <- ceiling(nrow(source_meta) / n_source_cols)
# Start from the horizontal flow geometry, then widen the database panel by
# 10% symmetrically so long database names do not collide with the Hits and
# Search date columns. Keep the panel centre unchanged so the title, dividers
# and downstream arrow alignment remain stable.
source_panel_left_base <- main_x - process_box_w / 2
source_panel_right_base <- side_x + process_box_w / 2
source_panel_center <- (source_panel_left_base + source_panel_right_base) / 2
source_panel_width <- (source_panel_right_base - source_panel_left_base) * 1.10
source_panel_left <- source_panel_center - source_panel_width / 2
source_panel_right <- source_panel_center + source_panel_width / 2
source_panel_bottom <- 11.55

# Source-panel vertical spacing is deliberately derived from the number of rows.
# Fewer rows receive more breathing room; denser source inventories tighten
# slightly while preserving the title/header separation and bottom padding.
source_row_h_base <- dplyr::case_when(
  n_source_rows <= 1L ~ 0.42,
  n_source_rows == 2L ~ 0.35,
  n_source_rows == 3L ~ 0.31,
  TRUE ~ 0.27
)
# Reduce database-row spacing by exactly 10% while preserving the existing
# overall database-panel height. The recovered space is transferred to the
# bottom padding rather than shrinking the panel.
source_row_h <- source_row_h_base * 0.90
source_title_offset <- 0.16
source_header_offset <- 0.50
source_first_row_offset <- 0.73
source_panel_height <- source_first_row_offset +
  (n_source_rows - 1L) * source_row_h_base +
  0.11
source_bottom_padding <- source_panel_height -
  source_first_row_offset -
  (n_source_rows - 1L) * source_row_h
source_panel_top <- source_panel_bottom + source_panel_height
source_panel_y <- (source_panel_bottom + source_panel_top) / 2
source_col_width <- (source_panel_width - 0.34) / n_source_cols

# Within each source block, reserve less horizontal space for the database
# label and more for hits/search date. Long labels are wrapped inside their
# own block so they cannot collide with the neighbouring database column.
source_name_share <- 0.42
source_hits_x_share <- 0.46
source_date_x_share <- 0.61
source_name_wrap <- if (n_source_cols >= 3L) 14L else 17L

source_layout <- source_meta |>
  mutate(
    item = row_number(),
    column = ((item - 1L) %/% n_source_rows) + 1L,
    row = ((item - 1L) %% n_source_rows) + 1L,
    col_left = source_panel_left + 0.17 + (column - 1L) * source_col_width,
    database_display = dplyr::case_when(
      database == "Ebsco Biological Agricultural Index" ~ "Biol. Agr. Index",
      database == "Ebsco Political Science" ~ "Polit. Sci.",
      database == "ProQuest/PQD&T" ~ "ProQuestD&T",
      TRUE ~ sub("^Ebsco[[:space:]]+", "", database)
    ),
    database_label = stringr::str_wrap(database_display, width = source_name_wrap),
    name_x = col_left,
    hits_x = col_left + source_col_width * source_hits_x_share,
    date_x = col_left + source_col_width * source_date_x_share,
    y = source_panel_top - source_first_row_offset - (row - 1L) * source_row_h,
    hits_label = fmt(hits)
  )

source_headers <- tibble::tibble(
  column = seq_len(n_source_cols),
  col_left = source_panel_left + 0.17 + (seq_len(n_source_cols) - 1L) * source_col_width,
  y = source_panel_top - source_header_offset
) |>
  mutate(
    name_x = col_left,
    hits_x = col_left + source_col_width * source_hits_x_share,
    date_x = col_left + source_col_width * source_date_x_share
  )

source_dividers <- if (n_source_cols > 1L) {
  tibble::tibble(
    x = source_panel_left + 0.17 + (seq_len(n_source_cols - 1L)) * source_col_width - 0.08,
    y = source_panel_bottom + 0.12,
    xend = x,
    yend = source_panel_top - 0.42
  )
} else {
  tibble::tibble(x = numeric(), y = numeric(), xend = numeric(), yend = numeric())
}

boxes <- bind_rows(
  box("combined", main_x, 10.88, process_box_w, 0.76, paste0("Results counted once per database\nn = ", fmt(n_combined)), "search"),
  box("dedup", main_x, 9.78, process_box_w, 0.76, paste0("Deduplicated records\nn = ", fmt(n_deduplicated)), "screen"),
  box("dupes", side_x, 9.78, process_box_w, 0.76, paste0("Duplicates across databases\nn = ", fmt(n_duplicates_removed)), "exclude"),

  box("enrichment", main_x, 8.68, process_box_w, 0.76, paste0("Record repair and enrichment\nn enriched = ", fmt(n_enriched)), "repair"),

  box("status_sweep", main_x, 7.58, process_box_w, 0.76, paste0("Records swept for retractions /\nwithdrawal notices\nn = ", fmt(n_deduplicated)), "screen"),
  box("retractions", side_x, 7.58, process_box_w, 0.76, paste0("Retractions excluded\nn = ", fmt(n_w03)), "exclude"),

  box("screened", main_x, 6.48, process_box_w, 0.76, paste0("Records screened at title and abstract\nn = ", fmt(n_screened_ta)), "screen"),
  box("excluded_ta", side_x, 6.48, process_box_w, 0.76, paste0("Records excluded at title and abstract\nn = ", fmt(n_w04)), "exclude"),
  box("retained", main_x, 5.38, process_box_w, 0.76, paste0("Initially retained after screening\nn = ", fmt(n_w04_retained)), "retain"),

  box("species", main_x, 4.18, process_box_w, 0.76, paste0("Species eligible after final review\nn = ", fmt(n_final_included)), "annotate"),
  box("post_screening_exclusions", side_x, 4.18, process_box_w, 0.76,
      paste0("Further exclusions after species coding\nn = ", fmt(n_post_w04_excluded)), "exclude"),
  box("geography", main_x, 3.13, process_box_w, 0.76, paste0("Records with geography annotation\nn = ", fmt(n_geography_coded)), "annotate"),
  box("geo_uncoded", side_x, 3.13, process_box_w, 0.76, paste0("Included but uncoded for geography\nn = ", fmt(n_geography_uncoded)), "result"),
  box("topic", main_x, 2.08, process_box_w, 0.76, paste0("Records with topic annotation\nn = ", fmt(n_topic_coded)), "annotate"),
  box("uncoded", side_x, 2.08, process_box_w, 0.76, paste0("Included but uncoded for topics\nn = ", fmt(n_topic_uncoded)), "result"),

  box("map", main_x, 0.88, process_box_w, 0.86, paste0("Living Evidence Map\nn = ", fmt(n_final_included)), "map")
)

main_arrows <- data.frame(
  x = rep(main_x, 9),
  y = c(source_panel_bottom, 10.50, 9.40, 8.30, 7.20, 6.10, 5.00, 3.80, 2.75),
  xend = rep(main_x, 9),
  yend = c(11.26, 10.16, 9.06, 7.96, 6.86, 5.76, 4.56, 3.51, 2.46)
)
main_arrows <- bind_rows(
  main_arrows,
  data.frame(x = main_x, y = 1.70, xend = main_x, yend = 1.31)
)

side_connectors <- data.frame(
  x = rep(main_x + process_box_w / 2, 6),
  y = c(9.78, 7.58, 6.48, 4.18, 3.13, 2.08),
  xend = rep(side_x - process_box_w / 2, 6),
  yend = c(9.78, 7.58, 6.48, 4.18, 3.13, 2.08)
)

search_phase_bottom <- 10.42
search_phase_top <- source_panel_top + 0.05
phase <- data.frame(
  x = rep(0.92, 4),
  y = c(
    (search_phase_bottom + search_phase_top) / 2,
    7.20,
    3.20,
    0.88
  ),
  w = rep(0.54, 4),
  h = c(
    search_phase_top - search_phase_bottom,
    4.35,
    3.10,
    0.96
  ),
  label = c("Searching", "Curation and screening", "Annotation and classification", "Map"),
  stringsAsFactors = FALSE
)

# -------------------------------------------------------------------------
# 6. PLOT
# -------------------------------------------------------------------------

stage_fill <- c(
  search = "#dce7e7",
  screen = "#dce7e7",
  repair = "#a8bdbe",
  retain = "#e2b8a2",
  annotate = "#f6d6c6",
  exclude = "#f1efeb",
  result = "#dce7e7",
  map = "#e55634"
)
stage_text <- c(
  search = "#2c454a",
  screen = "#2c454a",
  repair = "#2c454a",
  retain = "#2c454a",
  annotate = "#2c454a",
  exclude = "#2c454a",
  result = "#2c454a",
  map = "white"
)

p <- ggplot() +
  geom_segment(
    data = main_arrows,
    aes(x=x, y=y, xend=xend, yend=yend),
    colour = "#577c84", linewidth = 0.55,
    arrow = grid::arrow(length = grid::unit(2.3, "mm"), type = "closed")
  ) +
  geom_segment(
    data = side_connectors,
    aes(x=x, y=y, xend=xend, yend=yend),
    colour = "#577c84", linewidth = 0.55
  ) +
  geom_rect(
    aes(
      xmin = source_panel_left, xmax = source_panel_right,
      ymin = source_panel_bottom, ymax = source_panel_top
    ),
    fill = "#f5f4f0", colour = "#2c454a", linewidth = 0.45
  ) +
  geom_segment(
    data = source_dividers,
    aes(x=x, y=y, xend=xend, yend=yend),
    colour = "#c6ccca", linewidth = 0.4
  ) +
  annotate(
    "text",
    x = (source_panel_left + source_panel_right) / 2,
    y = source_panel_top - source_title_offset,
    label = "Database searches and citation chasing",
    colour = "#2c454a",
    fontface = "bold",
    size = database_title_size,
    family = font_family
  ) +
  geom_text(
    data = source_headers,
    aes(x = name_x, y = y),
    label = "Database", hjust = 0, fontface = "bold",
    colour = "#2c454a", size = database_header_size, family = font_family
  ) +
  geom_text(
    data = source_headers,
    aes(x = hits_x, y = y),
    label = "Works", hjust = 1, fontface = "bold",
    colour = "#2c454a", size = database_header_size, family = font_family
  ) +
  geom_text(
    data = source_headers,
    aes(x = date_x, y = y),
    label = "Last searched", hjust = 0, fontface = "bold",
    colour = "#2c454a", size = database_header_size, family = font_family
  ) +
  geom_text(
    data = source_layout,
    aes(x = name_x, y = y, label = database_label),
    hjust = 0, colour = "#2c454a", size = database_name_size, lineheight = 0.90, family = font_family
  ) +
  geom_text(
    data = source_layout,
    aes(x = hits_x, y = y, label = hits_label),
    hjust = 1, colour = "#2c454a", size = database_value_size, family = font_family
  ) +
  geom_text(
    data = source_layout,
    aes(x = date_x, y = y, label = search_date_display),
    hjust = 0, colour = "#2c454a", size = database_value_size, family = font_family
  ) +
  geom_rect(
    data = boxes,
    aes(
      xmin = x - w/2, xmax = x + w/2,
      ymin = y - h/2, ymax = y + h/2,
      fill = stage
    ),
    colour = "#2c454a", linewidth = 0.45
  ) +
  geom_text(
    data = boxes,
    aes(x=x, y=y, label=label, colour=stage),
    size = main_box_text_size, lineheight = 0.92, family = font_family
  ) +
  geom_rect(
    data = phase,
    aes(
      xmin = x - w/2, xmax = x + w/2,
      ymin = y - h/2, ymax = y + h/2
    ),
    fill = "#577c84", colour = "#2c454a", linewidth = 0.45
  ) +
  geom_text(
    data = phase,
    aes(x=x, y=y, label=label),
    angle = 90, colour = "white", fontface = "bold", size = phase_label_size, family = font_family
  ) +
  scale_fill_manual(values = stage_fill, guide = "none") +
  scale_colour_manual(values = stage_text, guide = "none") +
  coord_cartesian(
    xlim = c(0.45, 8.85),
    ylim = c(0.25, source_panel_top + 0.20),
    expand = FALSE
  ) +
  theme_void(base_size = 11, base_family = font_family) +
  theme(
    plot.background = element_rect(fill = "white", colour = NA),
    plot.margin = margin(8, 8, 8, 8)
  )

figure_height_mm <- 245 + max(0, source_panel_height - 1.55) * 18
ggsave(
  file.path(out_dir, "figure_07_flow_diagram.pdf"),
  p, width = 210, height = figure_height_mm, units = "mm", device = cairo_pdf
)
ggsave(
  file.path(out_dir, "figure_07_flow_diagram.png"),
  p, width = 210, height = figure_height_mm, units = "mm", dpi = 600
)

source_meta <- raw_meta
# Machine-readable output generated from the same compact reporting inputs.
n_w08_other_exclusions <- n_review_other_excluded_final
if (n_w08_other_exclusions < 0L) stop("Post-W04 exclusion accounting is negative", call. = FALSE)

counts <- list(
  schema = "living-evidence-map-workflow09-flow-counts-v3",
  generated_at_utc = format(Sys.time(), tz = "UTC", format = "%Y-%m-%dT%H:%M:%SZ"),
  search_update_date = if (nzchar(search_update_date)) search_update_date else NULL,
  input_mode = "compact_workflow_reporting_snapshots",
  input_directory = input_dir,
  source_runs = list(
    W00 = as.character(w00$source_run_id),
    W01 = as.character(w01$source_run_id),
    W02 = as.character(w02$source_run_id),
    W03 = as.character(w03$source_run_id),
    W04 = as.character(w04$source_run_id),
    W05 = as.character(w05$source_run_id),
    W06 = as.character(w06$source_run_id),
    W07 = as.character(w07$source_run_id),
    W08 = as.character(w08$source_run_id)
  ),
  counts = list(
    sources = as.list(source_counts),
    source_searches = lapply(seq_len(nrow(source_meta)), function(i) list(
      code = source_meta$code[[i]],
      database = source_meta$database[[i]],
      hits = as.integer(source_meta$hits[[i]]),
      search_date = if (nzchar(source_meta$search_date[[i]])) source_meta$search_date[[i]] else NULL
    )),
    combined_search_results = combined_hits,
    duplicates_removed = raw_duplicates,
    database_results = as.list(database_results),
    within_database_total = n_combined,
    between_database_duplicates = n_duplicates_removed,
    deduplicated_records = n_deduplicated,
    records_enriched_workflow02 = n_enriched,
    retractions_excluded = n_w03,
    title_abstract_screened = n_screened_ta,
    workflow04_exclusions = n_w04,
    title_abstract_retained = n_w04_retained,
    title_abstract_retained_provisional = n_w04_retained,
    final_species_eligible = n_final_included,
    post_screening_species_exclusions = n_species_excluded_final,
    post_screening_late_exclusions = n_late_excluded_final,
    post_screening_review_other_exclusions = n_review_other_excluded_final,
    species_none_deterministic_exclusions = n_species_none,
    workflow07_late_exclusions = n_w07_late,
    workflow08_other_exclusions = n_w08_other_exclusions,
    post_workflow04_exclusions_total = n_post_w04_excluded,
    final_geography_coded = n_geography_coded,
    final_geography_uncoded = n_geography_uncoded,
    final_topic_coded = n_topic_coded,
    final_topic_uncoded = n_topic_uncoded,
    final_included = n_final_included,
    final_excluded = n_excluded
  )
)

# The public exclusion summary is derived from final W08 dispositions, not
# provisional stage counts. Individual excluded bibliographic records remain
# in the restricted W08 archive.
exclusion_summary <- as.data.frame(table(
  exclusion_stage = w08_exclusions$exclusion_stage,
  exclusion_reason = w08_exclusions$exclusion_reason
), stringsAsFactors = FALSE)
exclusion_summary <- exclusion_summary[exclusion_summary$Freq > 0L,,drop=FALSE]
names(exclusion_summary)[names(exclusion_summary)=="Freq"] <- "records"
stopifnot(sum(exclusion_summary$records)==n_excluded)
readr::write_csv(exclusion_summary,file.path(out_dir,"figure_07_exclusions_by_reason.csv"))

write_json(
  counts,
  file.path(out_dir, "figure_07_flow_diagram_counts.json"),
  pretty = TRUE, auto_unbox = TRUE, null = "null"
)

readr::write_csv(
  boxes %>% select(id, label, stage),
  file.path(out_dir, "figure_07_flow_diagram_boxes.csv")
)

readr::write_csv(
  data.frame(
    metric = c(
      paste0("source_", names(database_results)),
      "combined_search_results",
      "duplicates_removed",
      "deduplicated_records",
      "records_enriched_workflow02",
      "retractions_excluded",
      "records_screened_title_abstract",
      "workflow04_exclusions",
      "records_retained_after_title_abstract",
      "species_none_deterministic_exclusions",
      "workflow07_late_exclusions",
      "workflow08_other_exclusions",
      "final_geography_coded",
      "final_geography_uncoded",
      "final_topic_coded",
      "final_topic_uncoded",
      "final_included"
    ),
    n = c(
      unname(database_results),
      n_combined,
      n_duplicates_removed,
      n_deduplicated,
      n_enriched,
      n_w03,
      n_screened_ta,
      n_w04,
      n_w04_retained,
      n_species_none,
      n_w07_late,
      n_w08_other_exclusions,
      n_geography_coded,
      n_geography_uncoded,
      n_topic_coded,
      n_topic_uncoded,
      n_final_included
    )
  ),
  file.path(out_dir, "figure_07_flow_diagram_counts.csv")
)

message("Workflow 09 flow diagram written from compact reporting inputs: ", input_dir)
