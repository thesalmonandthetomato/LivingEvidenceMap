#!/usr/bin/env Rscript
# Verify reporting sidecars against the exact published W01 canonical.
suppressPackageStartupMessages({library(jsonlite);library(digest)})
validate_w01_source_snapshot <- function(pointer,root){
  p<-fromJSON(pointer,simplifyVector=FALSE)
  m<-fromJSON(file.path(root,"w01_source_manifest.json"),simplifyVector=FALSE)
  stopifnot(identical(p$status,"published"),
    identical(m$schema,"living-evidence-map-workflow09-source-snapshot-v2"),
    identical(m$stage,"W01"),
    identical(as.character(m$source_run_id),as.character(p$github_run_id)),
    identical(as.integer(m$canonical_records),as.integer(p$canonical_records)),
    identical(m$canonical_sha256,p$canonical_jsonl_sha256))
  for(pair in list(c("source_summary_file","source_summary_sha256","w01_source_summary.csv"),
                   c("intersections_file","intersections_sha256","w01_source_intersections.csv"),
                   c("w01_source_membership_file","w01_source_membership_sha256","w01_source_membership.csv"))){
    stopifnot(identical(m[[pair[1]]],pair[3]))
    f<-file.path(root,pair[3])
    stopifnot(file.exists(f),identical(digest(file=f,algo="sha256",serialize=FALSE),m[[pair[2]]]))
  }
  x<-read.csv(file.path(root,"w01_source_membership.csv"),colClasses="character",check.names=FALSE)
  stopifnot(identical(names(x),c("record_id","intersection_key")),nrow(x)==as.integer(p$canonical_records),
    !anyNA(x),all(nzchar(x$record_id)),all(nzchar(x$intersection_key)),!anyDuplicated(x$record_id))
  cat("PASS: W01 reporting snapshot verified against published canonical:",p$github_run_id,";",nrow(x),"records\n")
  invisible(TRUE)
}
if(sys.nframe()==0L){
  a<-commandArgs(TRUE);stopifnot(length(a)==2L)
  validate_w01_source_snapshot(a[1],a[2])
}
