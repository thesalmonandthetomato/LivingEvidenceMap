#!/usr/bin/env Rscript
suppressPackageStartupMessages({library(jsonlite);library(digest)})
source("scripts/workflow08b/resolve_processing_baseline.R")
s<-fromJSON("docs/current_run/current_run_status.json",simplifyVector=FALSE)
stopifnot(s$update_id=="w00-run-45130154568",s$progress$completed_through==11L)
root<-"docs/reporting/workflow_09/data/workflow_inputs"
stages<-sprintf("W%02d",0:8)
summaries<-setNames(lapply(stages,function(stage){
 x<-fromJSON(file.path(root,paste0(tolower(stage),"_summary.json")),simplifyVector=FALSE)
 stopifnot(x$stage==stage,x$status=="complete",x$update_id==s$update_id,
   as.character(x$source_run_id)==as.character(s$workflow_runs[[stage]]))
 if(stage!="W00"){
   p<-fromJSON(x$pointer_path,simplifyVector=FALSE)
   id<-if(is.null(p$source_github_run_id))p$github_run_id else p$source_github_run_id
   stopifnot(p$status=="published",as.character(id)==as.character(x$source_run_id))
 }
 x
}),stages)
# Exercise the actual baseline-selection function, without running the observer.
expr<-parse("scripts/updater/workflow_current_run_status_observer.R")
env<-new.env(parent=globalenv())
env$clean<-function(x){if(is.null(x)||!length(x))"" else as.character(x)[1L]}
env$fromJSON<-jsonlite::fromJSON
for(e in expr)if(is.call(e)&&identical(e[[1]],as.name("<-"))&&
  as.character(e[[2]])[1]%in%c("authoritative_w08","published_release_baseline"))eval(e,env)
b<-env$published_release_baseline()
stopifnot(b$release_update_id==s$update_id,b$canonical_records==29411L,
 b$canonical_sha256=="8c6ec3868c2e758e532e526c2afab9f9b1880dd97561224134998b2cc9e088aa")
for(stage in c("W01","W02","W04","W05","W06","W07","W08"))
 stopifnot(b[[paste0("workflow",substring(stage,2),"_pointer")]]==summaries[[stage]]$pointer_path)
stopifnot(fromJSON(b$lean_pointer)$status=="published")
tmp<-tempfile("december-");dir.create(tmp)
s$update_id<-"w00-run-december-test";s$search$search_date<-"2026-12-19";s$baseline<-b
write_json(s,file.path(tmp,"status.json"),auto_unbox=TRUE)
stopifnot(identical(resolve_processing_baseline("status.json",tmp),b))
unlink(tmp,recursive=TRUE)
# Ensure the registry commit no longer discards W10's active state.
w10<-readLines(".github/workflows/workflow_10_dashboard.yml")
stopifnot(!any(grepl("git restore --worktree -- docs/current_run/current_run_status.json",w10,fixed=TRUE)),
 any(grepl("Persist current-run W10 start",w10,fixed=TRUE)))
cat("PASS: exact final November baseline selected by actual December baseline function\n")
