#!/usr/bin/env Rscript
# Offline regression: simulated monthly lineage, no external services.
library(jsonlite)
library(digest)
source("scripts/workflow08b/resolve_processing_baseline.R")
source("scripts/workflow08b/pin_processing_baseline.R")
source("scripts/workflow08b/w04_citation_policy.R")
root<-tempfile("w08b-fixture-")
dir.create(root)
local({
  wd<-getwd()
  on.exit({setwd(wd);unlink(root,recursive=TRUE)},add=TRUE)
  setwd(root)
  put<-function(p,x){dir.create(dirname(p),recursive=TRUE,showWarnings=FALSE);write_json(x,p,auto_unbox=TRUE,pretty=TRUE,null="null")}
  hash<-function(p)digest(file=p,algo="sha256",serialize=FALSE)
  reject<-function(expr)stopifnot(inherits(tryCatch(force(expr),error=identity),"error"))
  id<-"w00-run-600"
  sp<-"docs/current_run/current_run_status.json"
  rp<-paste0("docs/workflow08b/routing/",id,".json")
  pp<-paste0("docs/workflow08b/processing_baselines/",id,".json")
  kp<-paste0("docs/workflow08b/kpis/",id,".json")
  stages<-c("02","04","05","06","07","08")
  keys<-c("lean_pointer",paste0("workflow",stages[-1],"_pointer"))
  prior<-setNames(as.list(paste0("november-",keys)),keys)
  status<-list(update_id=id,search=list(search_date="2026-12-01"),workflow_runs=list(W01="601",W08="608"),baseline=prior)
  put(sp,status)
  stopifnot(identical(resolve_processing_baseline(),prior))
  route<-list(schema="workflow08b-monthly-routing-state-v1",update_id=id,update_month="2026-12",original_w01_run_id="601",original_w08_run_id="608",stage="candidates_started",same_update_required=TRUE,second_generation_forbidden=TRUE)
  put(rp,route)
  stopifnot(identical(resolve_processing_baseline(),prior))
  expected<-list()
  for(i in seq_along(stages)){
    stage<-stages[i]
    run<-as.character(600L+as.integer(stage))
    path<-sprintf("docs/%s/zenodo/run-%s.json",if(stage=="02")"compaction" else paste0("workflow",stage),run)
    put(path,list(status="published",source_github_run_id=run))
    put(sprintf("docs/reporting/workflow_09_inputs/current/w%s_summary.json",stage),list(update_id=id,status="complete",source_run_id=run,pointer_path=path,pointer_sha256=hash(path)))
    expected[[keys[i]]]<-path
  }
  status$workflow_runs$W01<-"701"
  put(sp,status)
  reject(resolve_processing_baseline())
  pin_processing_baseline(status,route)
  pin_processing_baseline(status,route)
  frozen<-hash(pp)
  route$stage<-"supplemental_w01_started"
  route$supplemental_w01_run_id<-"701"
  put(rp,route)
  stopifnot(identical(resolve_processing_baseline(),expected))
  stopifnot(identical(fromJSON(sp,simplifyVector=FALSE)$baseline,prior))
  put(kp,list(supplemental_w01_run_id="701"))
  # Mutable reporting summaries may advance; processing receipt must not.
  put("docs/reporting/workflow_09_inputs/current/w04_summary.json",list(update_id=id,status="complete",source_run_id="704"))
  stopifnot(identical(resolve_processing_baseline(),expected),identical(hash(pp),frozen))
  reject(pin_processing_baseline(status,route))
  pin<-fromJSON(pp,simplifyVector=FALSE)
  unlink(pp);reject(resolve_processing_baseline());put(pp,pin)
  bad<-pin;bad$pointers$workflow04_pointer<-NULL;put(pp,bad);reject(resolve_processing_baseline());put(pp,pin)
  bad<-route;bad$update_month<-"2026-11";put(rp,bad);reject(resolve_processing_baseline());put(rp,route)
  bad<-route;bad$supplemental_w01_run_id<-"999";put(rp,bad);reject(resolve_processing_baseline());put(rp,route)
  unlink(rp);reject(resolve_processing_baseline());put(rp,route)
  p<-expected$workflow04_pointer
  original<-readLines(p)
  cat(" ",file=p,append=TRUE)
  reject(resolve_processing_baseline())
  writeLines(original,p)
  stopifnot(identical(resolve_processing_baseline(),expected))
  route$stage<-"completed";put(rp,route);reject(resolve_processing_baseline())
  # January ordinary update sees only its own routing state.
  status$update_id<-"w00-run-800";status$search$search_date<-"2027-01-01"
  status$baseline<-expected;put(sp,status)
  stopifnot(identical(resolve_processing_baseline(),expected))
  cat("PASS: ordinary and supplemental monthly baselines, immutable receipt, and fail-closed cases\n")
})
row<-function(v,technical=FALSE,human=NULL,decision="uncertain",id="new")list(record_id=id,screening=list(decision=decision,votes=as.list(v),technical_failure_present=technical,human_adjudication=human))
for(v in list(c("exclude","uncertain","uncertain"),rep("uncertain",3),c("retain","exclude","uncertain"),c("retain","uncertain","uncertain")))stopifnot(citation_rule_exclude(row(v),"new"))
for(z in list(row(c("retain","retain","uncertain")),row(c("exclude","uncertain")),row(c("exclude","uncertain","error")),row(rep("uncertain",3),TRUE),row(rep("uncertain",3),human=list(decision="retain")),row(rep("uncertain",3),id="old")))stopifnot(!citation_rule_exclude(z,"new"))
cat("PASS: citation-only screening policy and human decision protection\n")
