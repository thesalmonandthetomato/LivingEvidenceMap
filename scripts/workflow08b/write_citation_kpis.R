#!/usr/bin/env Rscript
# Aggregate-only current-update citation-chasing metrics. Never use raw provider
# hit counts or differences between final included totals.
suppressPackageStartupMessages({library(jsonlite);library(digest)})
a<-commandArgs(TRUE)
if(!length(a))stop("Usage: write_citation_kpis.R provisional summary.json dedup_run | dedup adapter.json previous_w01_pointer | included exclusions.csv w08_run")
mode<-a[[1L]]
s<-fromJSON("docs/current_run/current_run_status.json",simplifyVector=FALSE)
update<-as.character(s$update_id)
stopifnot(grepl("^[A-Za-z0-9._-]+$",update))
route_path<-file.path("docs/workflow08b/routing",paste0(update,".json"))
# This is a reporting hook only; ordinary W08 runs have no supplemental cohort.
if(!file.exists(route_path)){cat("No monthly citation-chasing route; KPI unchanged\n");quit(status=0)}
route<-fromJSON(route_path,simplifyVector=FALSE)
stopifnot(identical(as.character(route$update_id),update))
out<-file.path("docs/workflow08b/kpis",paste0(update,".json"))
dir.create(dirname(out),recursive=TRUE,showWarnings=FALSE)
read_pointer<-function(stage,id){
 stopifnot(grepl("^[0-9]+$",id))
 p<-if(stage=="W01")file.path("docs/deduplication/zenodo",paste0("run-",id,".json")) else file.path("docs/workflow08/zenodo",paste0("run-",id,".json"))
 z<-fromJSON(p,simplifyVector=FALSE)
 stopifnot(identical(z$status,"published"))
 if(stage=="W01")stopifnot(identical(as.character(z$github_run_id),id)) else stopifnot(identical(as.character(z$source_github_run_id),id))
 z
}
n<-function(x){stopifnot(length(x)==1L,is.numeric(x),is.finite(x),x>=0,x==floor(x));as.integer(x)}
old_id<-as.character(route$original_w01_run_id)
old<-read_pointer("W01",old_id)
base<-"docs/reporting/workflow_09_inputs/current"
read_membership<-function(man,csv,pointer,id){
 m<-fromJSON(man,simplifyVector=FALSE)
 stopifnot(identical(as.character(m$source_run_id),id),
   identical(m$canonical_sha256,pointer$canonical_jsonl_sha256),
   identical(m$w01_source_membership_sha256,digest(file=csv,algo="sha256",serialize=FALSE)))
 ids<-read.csv(csv,stringsAsFactors=FALSE,colClasses="character")$record_id
 stopifnot(length(ids)==n(pointer$canonical_records),!anyNA(ids),all(nzchar(ids)),!anyDuplicated(ids))
 ids
}
write_out<-function(z){
 tmp<-paste0(out,".tmp")
 writeLines(toJSON(z,auto_unbox=TRUE,pretty=TRUE,null="null"),tmp)
 stopifnot(file.rename(tmp,out))
}
if(mode=="provisional"){
 stopifnot(length(a)==3L,identical(as.character(s$workflow_runs$W01),old_id),grepl("^[0-9]+$",a[3]))
 d<-fromJSON(a[2])
 fresh<-n(d$new_clusters);amb<-n(d$ambiguous_clusters)
 z<-list(schema="w08b-citation-kpis-v1",update_id=update,original_w01_run_id=old_id,
   dedup_run_id=a[3],new_candidates=fresh,ambiguous_candidates=amb,
   candidate_status=if(amb==0L&&fresh==0L)"final" else "provisional",
   included_articles=if(amb==0L&&fresh==0L)0L else NULL,final_w08_run_id=NULL)
 if(file.exists(out)){
   prior<-fromJSON(out,simplifyVector=FALSE)
   if(identical(prior$candidate_status,"final")){cat("Final citation KPI already recorded; unchanged\n");quit(status=0)}
 }
 write_out(z)
}else if(mode=="dedup"){
 stopifnot(length(a)==3L)
 previous<-fromJSON(a[3],simplifyVector=FALSE)
 stopifnot(identical(as.character(previous$github_run_id),old_id))
 new_id<-as.character(s$workflow_runs$W01)
 stopifnot(new_id!=old_id,identical(as.character(route$supplemental_w01_run_id),new_id))
 cur<-read_pointer("W01",new_id)
 adapter<-fromJSON(a[2])
 stopifnot(n(adapter$prior_records)==n(old$canonical_records),
   n(adapter$updated_records)==n(cur$canonical_records),
   n(adapter$new_clusters)==n(cur$canonical_records)-n(old$canonical_records),
   n(cur$delta_canonical_retired_ids)==0L)
 # Pin an already-published compact membership snapshot, not a new list of records.
 commit<-system2("git",c("rev-parse","HEAD"),stdout=TRUE)
 stopifnot(length(commit)==1L,grepl("^[0-9a-f]{40}$",commit))
 read_membership(file.path(base,"w01_source_manifest.json"),file.path(base,"w01_source_membership.csv"),old,old_id)
 z<-list(schema="w08b-citation-kpis-v1",update_id=update,original_w01_run_id=old_id,
   supplemental_w01_run_id=new_id,baseline_membership_commit=commit,
   dedup_run_id=Sys.getenv("W08B_DEDUP_RUN"),new_candidates=n(adapter$new_clusters),
   ambiguous_candidates=0L,candidate_status="final",included_articles=NULL,final_w08_run_id=NULL)
 write_out(z)
}else if(mode=="included"){
 stopifnot(length(a)==3L)
 if(!route$stage%in%c("supplemental_w01_started","completed")){cat("Original W08; citation inclusion pending\n");quit(status=0)}
 if(!file.exists(out)){cat("Citation KPI cohort not recorded\n");quit(status=0)}
 z<-fromJSON(out,simplifyVector=FALSE)
 if(!identical(z$candidate_status,"final")||is.null(z$supplemental_w01_run_id)){cat("Citation KPI cohort not final\n");quit(status=0)}
 new_id<-as.character(z$supplemental_w01_run_id)
 stopifnot(identical(z$update_id,update),identical(z$original_w01_run_id,old_id),
   identical(as.character(route$supplemental_w01_run_id),new_id),
   identical(as.character(s$workflow_runs$W01),new_id),
   identical(as.character(s$workflow_runs$W08),a[3]))
 cur<-read_pointer("W01",new_id);final<-read_pointer("W08",a[3])
 stopifnot(identical(final$excluded_records_csv_sha256,digest(file=a[2],algo="sha256",serialize=FALSE)),
   n(final$source_canonical_population)==n(cur$canonical_records))
 commit<-as.character(z$baseline_membership_commit)
 stopifnot(grepl("^[0-9a-f]{40}$",commit))
 tmp<-tempfile();dir.create(tmp)
 for(f in c("w01_source_manifest.json","w01_source_membership.csv")){
   rc<-system2("git",c("show",paste0(commit,":",base,"/",f)),stdout=file.path(tmp,f))
   stopifnot(rc==0L)
 }
 prior_ids<-read_membership(file.path(tmp,"w01_source_manifest.json"),file.path(tmp,"w01_source_membership.csv"),old,old_id)
 cur_ids<-read_membership(file.path(base,"w01_source_manifest.json"),file.path(base,"w01_source_membership.csv"),cur,new_id)
 stopifnot(all(prior_ids%in%cur_ids))
 new_ids<-setdiff(cur_ids,prior_ids)
 stopifnot(length(new_ids)==n(z$new_candidates))
 excluded<-read.csv(a[2],stringsAsFactors=FALSE,colClasses="character")$record_id
 stopifnot(length(excluded)==n(final$excluded_records),!anyNA(excluded),!anyDuplicated(excluded),all(excluded%in%cur_ids),
   length(cur_ids)-length(excluded)==n(final$canonical_records))
 z$included_articles<-length(setdiff(new_ids,excluded))
 z$final_w08_run_id<-a[3]
 z$final_w08_sha256<-final$final_canonical_jsonl_sha256
 write_out(z);unlink(tmp,recursive=TRUE)
}else stop("Unknown KPI mode")
cat("PASS: citation-chasing KPI aggregates recorded for ",update,"\n",sep="")
