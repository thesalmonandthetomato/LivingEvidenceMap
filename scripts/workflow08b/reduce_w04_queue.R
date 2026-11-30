#!/usr/bin/env Rscript
suppressPackageStartupMessages({library(jsonlite);library(digest);library(googlesheets4)})
source("scripts/workflow08b/w04_citation_policy.R")
a<-commandArgs(TRUE);stopifnot(length(a)==4L)
run<-a[1];final<-a[2];canonical<-a[3];out<-a[4]
stopifnot(grepl("^[0-9]+$",run))
s<-fromJSON("docs/current_run/current_run_status.json",simplifyVector=FALSE)
stopifnot(identical(as.character(s$workflow_runs$W04),run),identical(s$progress$current_stage,"W04"))
lean<-fromJSON(file.path("docs/compaction/zenodo",paste0("run-",s$workflow_runs$W02,".json")))
# W04 overlays cumulative human abstract corrections on the W02 checkpoint.
# Verify the actual immutable W04 input against BOTH W04 output manifests.
source_summary<-fromJSON(file.path(final,"workflow04_final/summary.json"),simplifyVector=FALSE)
source_manifest<-fromJSON(file.path(final,"workflow04_resolution/workflow04_resolution_queue_manifest.json"),simplifyVector=FALSE)
actual_sha<-digest(file=canonical,algo="sha256",serialize=FALSE)
stopifnot(identical(lean$status,"published"),
  identical(source_summary$canonical_input_sha256,actual_sha),
  identical(source_manifest$canonical_sha256,actual_sha),
  identical(source_summary$complete_layer_sha256,digest(file=file.path(final,"workflow04_final/workflow04_final_screening_layer.jsonl"),algo="sha256",serialize=FALSE)),
  as.integer(source_summary$canonical_records)==as.integer(lean$canonical_records))
cat("PASS: exact W04 screening input and layer checksums verified\n")
ids<-character();con<-file(canonical,"rt")
repeat{
  lines<-readLines(con,n=2000L,warn=FALSE);if(!length(lines))break
  ids<-c(ids,vapply(lines,function(x)as.character(fromJSON(x,simplifyVector=FALSE)$identity$record_id),character(1)))
}
close(con)
cohort<-citation_cohort(ids)
qpath<-file.path(final,"workflow04_resolution/workflow04_resolution_queue.jsonl")
manifest<-fromJSON(file.path(final,"workflow04_resolution/workflow04_resolution_queue_manifest.json"),simplifyVector=FALSE)
oldsha<-digest(file=qpath,algo="sha256",serialize=FALSE)
stopifnot(identical(manifest$queue_sha256,oldsha),identical(manifest$source_run_id,run))
lines<-readLines(qpath,warn=FALSE);rows<-lapply(lines,fromJSON,simplifyVector=FALSE)
rids<-vapply(rows,function(z)as.character(z$record_id),character(1))
stopifnot(!anyDuplicated(rids),length(lines)==as.integer(manifest$records))
auto<-vapply(rows,citation_rule_exclude,logical(1),cohort=cohort)
stopifnot(any(auto),any(!auto))
cat("Original cases:",length(rows),"citation cohort cases:",sum(rids%in%cohort),"automated exclusions:",sum(auto),"remaining review:",sum(!auto),"\n")
# Never discard human decisions or abstract edits already saved on the old batch.
ss<-Sys.getenv("LEM_GOOGLE_SHEET_ID");gs4_auth(path=Sys.getenv("LEM_GOOGLE_SERVICE_ACCOUNT_JSON"),cache=FALSE)
live<-read_sheet(ss,sheet="queue_w04_resolution_active",col_types="c")
stopifnot(nrow(live)==length(rows),all(live$queue_sha256==oldsha))
live<-live[order(as.integer(live$case_index)),,drop=FALSE]
stopifnot(identical(as.character(live$case_json),lines))
for(tab in intersect(c("decisions_w04_resolution","w04_resolution_abstract_edits"),sheet_names(ss))){
  d<-read_sheet(ss,sheet=tab,col_types="c")
  if(nrow(d)){stopifnot("queue_sha256"%in%names(d));if(any(d$queue_sha256==oldsha,na.rm=TRUE))stop("Existing human decisions or abstract edits; refusing to replace queue")}
}
dir.create(out,recursive=TRUE,showWarnings=FALSE)
newq<-file.path(out,"queue.jsonl")
writeLines(lines[!auto],newq,useBytes=TRUE)
newsha<-digest(file=newq,algo="sha256",serialize=FALSE)
manifest$records<-sum(!auto);manifest$queue_sha256<-newsha
write_json(manifest,file.path(out,"manifest.json"),auto_unbox=TRUE,pretty=TRUE)
receipt<-list(schema="w04-citation-policy-reduction-v1",source_run_id=run,original_queue_sha256=oldsha,
  reduced_queue_sha256=newsha,source_layer_sha256=digest(file=file.path(final,"workflow04_final/workflow04_final_screening_layer.jsonl"),algo="sha256",serialize=FALSE),
  original_cases=length(rows),citation_cohort_cases=sum(rids%in%cohort),automated_exclusions=sum(auto),remaining_review=sum(!auto))
write_json(receipt,file.path(out,"receipt.json"),auto_unbox=TRUE,pretty=TRUE)
cat(toJSON(receipt,auto_unbox=TRUE,pretty=TRUE),"\n")
