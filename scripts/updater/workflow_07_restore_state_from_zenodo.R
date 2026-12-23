#!/usr/bin/env Rscript
source("scripts/updater/zenodo_get.R")
suppressPackageStartupMessages({library(httr2);library(jsonlite);library(digest)})

args<-commandArgs(trailingOnly=TRUE)
arg<-function(flag,default=NULL){i<-match(flag,args);if(is.na(i))return(default);if(i==length(args))stop(sprintf("Missing value after %s",flag),call.=FALSE);args[[i+1L]]}
pointer<-arg("--pointer");output_dir<-arg("--output-dir")
if(is.null(pointer)||is.null(output_dir))stop("Required: --pointer --output-dir",call.=FALSE)
if(!file.exists(pointer))stop(sprintf("Workflow 07 pointer not found: %s",pointer),call.=FALSE)
x<-fromJSON(pointer,simplifyVector=FALSE)
if(!identical(x$status,"published")||!identical(x$workflow,"07")||!identical(x$state,"topic_coding_and_qc"))stop("Invalid Workflow 07 pointer",call.=FALSE)
token<-Sys.getenv("ZENODO_ACCESS_TOKEN");if(!nzchar(token))stop("ZENODO_ACCESS_TOKEN is not set",call.=FALSE)
dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)

files<-x$archive_files
if(is.data.frame(files))files<-lapply(seq_len(nrow(files)),function(i)as.list(files[i,,drop=FALSE]))
if(is.list(files)&&!is.null(files$filename))files<-list(files)
archives<-Filter(function(z)grepl("\\.tar\\.gz$",as.character(z$filename)),files)
if(length(archives)!=1L)stop("Expected exactly one Workflow 07 archive tar.gz",call.=FALSE)
a<-archives[[1L]];fn<-as.character(a$filename)
url<-paste0("https://zenodo.org/api/records/",x$zenodo_record_id,"/files/",URLencode(fn,reserved=TRUE),"/content")
dest<-file.path(output_dir,fn)
if(!verified_handoff(x,a,dest,"workflow07-topic-handoff-")){
  message("Restoring published archive from Zenodo")
  request(url)|>req_headers(Authorization=paste("Bearer",token))|>req_timeout(1800)|>zenodo_get(path=dest)
}
if(!identical(tolower(digest(file=dest,algo="sha256",serialize=FALSE)),tolower(as.character(a$sha256))))stop("Workflow 07 archive checksum mismatch",call.=FALSE)
utils::untar(dest,exdir=output_dir)
records<-list.files(output_dir,pattern="^workflow07_records\\.csv$",recursive=TRUE,full.names=TRUE)
scores<-list.files(output_dir,pattern="^workflow07_topic_pathway_scores\\.csv$",recursive=TRUE,full.names=TRUE)
if(length(records)!=1L||length(scores)!=1L)stop("Restored W07 archive lacks unique records/scores files",call.=FALSE)
if(!identical(tolower(digest(file=records[[1]],algo="sha256",serialize=FALSE)),tolower(as.character(x$workflow07_records_sha256))))stop("Restored W07 records SHA mismatch",call.=FALSE)
if(!identical(tolower(digest(file=scores[[1]],algo="sha256",serialize=FALSE)),tolower(as.character(x$workflow07_topic_pathway_scores_sha256))))stop("Restored W07 scores SHA mismatch",call.=FALSE)
cat(sprintf("PASS: restored Workflow 07 state from Zenodo record %s; records=%d\n",x$zenodo_record_id,as.integer(x$records)))
