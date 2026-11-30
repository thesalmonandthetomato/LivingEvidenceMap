#!/usr/bin/env Rscript
# Keep monthly reporting baseline immutable. Pin same-update processing inputs
# before any supplemental stages can overwrite their live pointers.
suppressPackageStartupMessages(library(jsonlite))
# Handoff jobs install jsonlite only. Use the runner's SHA-256 utility
# when digest is absent; never skip or weaken checksum verification.
processing_baseline_sha256 <- function(path){
  stopifnot(file.exists(path))
  if(requireNamespace("digest",quietly=TRUE))
    return(digest::digest(file=path,algo="sha256",serialize=FALSE))
  exe<-Sys.which("sha256sum")
  if(!nzchar(exe))stop("No SHA-256 verifier available")
  out<-system2(exe,c("--",shQuote(path)),stdout=TRUE,stderr=TRUE)
  stopifnot(is.null(attr(out,"status")),length(out)==1L,grepl("^[0-9a-f]{64}  ",out))
  substr(out,1L,64L)
}
resolve_processing_baseline <- function(status_path="docs/current_run/current_run_status.json",root="."){
  readj<-function(p)fromJSON(file.path(root,p),simplifyVector=FALSE)
  s<-readj(status_path);id<-s$update_id
  stopifnot(length(id)==1L,grepl("^[A-Za-z0-9._-]+$",id))
  route_path<-paste0("docs/workflow08b/routing/",id,".json")
  pin_path<-paste0("docs/workflow08b/processing_baselines/",id,".json")
  kpi_path<-paste0("docs/workflow08b/kpis/",id,".json")
  kpi<-if(file.exists(file.path(root,kpi_path)))readj(kpi_path) else NULL
  supplemental_known<-!is.null(kpi$supplemental_w01_run_id) && nzchar(as.character(kpi$supplemental_w01_run_id))
  if(!file.exists(file.path(root,route_path))){
    if(supplemental_known || file.exists(file.path(root,pin_path)))stop("W08b lineage exists but routing marker is missing")
    return(s$baseline)
  }
  route<-readj(route_path)
  stopifnot(identical(route$schema,"workflow08b-monthly-routing-state-v1"),
    identical(route$update_id,id),
    identical(route$update_month,substr(s$search$search_date,1L,7L)),
    isTRUE(route$same_update_required),isTRUE(route$second_generation_forbidden))
  if(!identical(route$stage,"supplemental_w01_started")){
    if(!route$stage%in%c("citation_chasing_started","candidates_started","completed_without_supplemental","completed"))
      stop("Unrecognised W08b routing stage")
    if(supplemental_known || !is.null(route$supplemental_w01_run_id) ||
       !identical(as.character(s$workflow_runs$W01),as.character(route$original_w01_run_id)))
      stop("Supplemental lineage exists outside active supplemental processing; refusing monthly fallback")
    return(s$baseline)
  }
  stopifnot(identical(route$update_id,id),identical(route$supplemental_w01_run_id,s$workflow_runs$W01))
  pin<-readj(pin_path)
  stopifnot(identical(pin$schema,"w08b-processing-baseline-v1"),identical(pin$update_id,id),
    identical(pin$original_w08_run_id,route$original_w08_run_id),identical(pin$original_w01_run_id,route$original_w01_run_id))
  required<-c("lean_pointer","workflow04_pointer","workflow05_pointer","workflow06_pointer","workflow07_pointer","workflow08_pointer")
  stopifnot(setequal(required,names(pin$pointers)),!anyDuplicated(names(pin$pointers)))
  for(n in names(pin$pointers)){
    p<-pin$pointers[[n]]
    directory<-if(n=="lean_pointer")"compaction" else sub("_pointer$","",n)
    stopifnot(grepl(paste0("^docs/",directory,"/zenodo/run-[0-9]+\\.json$"),p$path))
    z<-readj(p$path)
    stopifnot(identical(as.character(z$source_github_run_id),sub("^.*run-([0-9]+)\\.json$","\\1",p$path)))
    stopifnot(identical(p$sha256,processing_baseline_sha256(file.path(root,p$path))),identical(readj(p$path)$status,"published"))
  }
  out<-lapply(pin$pointers,function(p)p$path)
  stopifnot(identical(readj(out$workflow08_pointer)$source_github_run_id,route$original_w08_run_id))
  out
}
if(sys.nframe()==0L){
  a<-commandArgs(TRUE);stopifnot(length(a)==1L)
  b<-resolve_processing_baseline()
  stopifnot(a[[1]]%in%names(b),length(b[[a[[1]]]])==1L)
  cat(b[[a[[1]]]])
}
