# Each canonical work contributes once to each database where it was found.
# Citation discoveries already belong to their provider in W01.
distinct_source_results <- function(root="docs/reporting/workflow_09/data/workflow_inputs",
                                    expected_run=NULL){
  manifest <- jsonlite::fromJSON(file.path(root,"w01_source_manifest.json"))
  control <- jsonlite::fromJSON(file.path(root,"w01_summary.json"))
  stopifnot(identical(manifest$stage,"W01"),identical(control$status,"complete"),
            identical(as.character(manifest$source_run_id),as.character(control$source_run_id)))
  if(!is.null(expected_run)) stopifnot(identical(as.character(manifest$source_run_id),as.character(expected_run)))
  checked <- function(name,sha){
    path <- file.path(root,name)
    stopifnot(identical(digest::digest(file=path,algo="sha256",serialize=FALSE),sha))
    read.csv(path,stringsAsFactors=FALSE)
  }
  db <- checked("w01_source_summary.csv",manifest$source_summary_sha256)
  groups <- checked("w01_source_intersections.csv",manifest$intersections_sha256)
  n <- sum(db$canonical_works)
  stopifnot(nrow(db)==manifest$source_count,!anyDuplicated(db$source_code),
            all(db$canonical_works>=0),all(db$canonical_works<=db$manifestations),
            sum(groups$records)==manifest$canonical_records,
            sum(groups$degree*groups$records)==n,n>=manifest$canonical_records)
  as.integer(n)
}
