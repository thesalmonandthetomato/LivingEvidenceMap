#!/usr/bin/env Rscript
# Keep monthly reporting baseline immutable. Pin same-update processing inputs
# before any supplemental stages can overwrite their live pointers.
suppressPackageStartupMessages({library(jsonlite);library(digest)})
resolve_processing_baseline <- function(status_path="docs/current_run/current_run_status.json",root="."){
  readj<-function(p)fromJSON(file.path(root,p),simplifyVector=FALSE)
  s<-readj(status_path);id<-s$update_id
  stopifnot(length(id)==1L,grepl("^[A-Za-z0-9._-]+$",id))
  route_path<-paste0("docs/workflow08b/routing/",id,".json")
  if(!file.exists(file.path(root,route_path)))return(s$baseline)
  route<-readj(route_path)
  if(!identical(route$stage,"supplemental_w01_started"))return(s$baseline)
  stopifnot(identical(route$update_id,id),identical(route$supplemental_w01_run_id,s$workflow_runs$W01))
  pin<-readj(paste0("docs/workflow08b/processing_baselines/",id,".json"))
  stopifnot(identical(pin$schema,"w08b-processing-baseline-v1"),identical(pin$update_id,id),
    identical(pin$original_w08_run_id,route$original_w08_run_id),identical(pin$original_w01_run_id,route$original_w01_run_id))
  for(n in names(pin$pointers)){
    p<-pin$pointers[[n]];stopifnot(identical(p$sha256,digest(file=file.path(root,p$path),algo="sha256",serialize=FALSE)),identical(readj(p$path)$status,"published"))
  }
  required<-c("lean_pointer","workflow04_pointer","workflow05_pointer","workflow06_pointer","workflow07_pointer","workflow08_pointer")
  stopifnot(all(required%in%names(pin$pointers)))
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
