#!/usr/bin/env Rscript
suppressPackageStartupMessages({
  library(jsonlite)
  library(digest)
  library(readr)
  library(httr2)
})

args <- commandArgs(trailingOnly=TRUE)
arg <- function(flag,default=NULL){
  i <- match(flag,args)
  if(is.na(i)) return(default)
  if(i==length(args)) stop(sprintf("Missing value after %s",flag),call.=FALSE)
  args[[i+1L]]
}
`%||%` <- function(x,y) if(is.null(x)) y else x
clean <- function(x){
  if(is.null(x)||!length(x)) return("")
  z<-trimws(as.character(x[[1L]])); if(is.na(z)||!nzchar(z)) "" else z
}
read_jsonl <- function(path){
  x<-readLines(path,warn=FALSE,encoding="UTF-8"); x<-x[nzchar(trimws(x))]
  lapply(x,function(z)fromJSON(z,simplifyVector=FALSE))
}
status_path <- arg("--status","docs/current_run/current_run_status.json")
ids_path <- arg("--record-ids","docs/current_run/current_run_record_ids.txt")
force_stage <- toupper(arg("--force-stage",""))
stage_status <- tolower(arg("--stage-status","complete"))
if(!stage_status %in% c("start","complete","waiting_human")) stop("--stage-status must be start, complete or waiting_human",call.=FALSE)
changed_file <- arg("--changed-files","")
pointer_path <- arg("--pointer","")
w00_run_id <- arg("--w00-run-id","")
changed <- if(nzchar(changed_file) && file.exists(changed_file)) {
  trimws(readLines(changed_file,warn=FALSE))
} else character()
changed <- changed[nzchar(changed)]

load_status <- function(){
  if(!file.exists(status_path)) return(NULL)
  fromJSON(status_path,simplifyVector=FALSE)
}
save_status <- function(x){
  dir.create(dirname(status_path),recursive=TRUE,showWarnings=FALSE)
  x$last_updated_at_utc <- format(Sys.time(),tz="UTC",format="%Y-%m-%dT%H:%M:%SZ")
  writeLines(toJSON(x,auto_unbox=TRUE,pretty=TRUE,null="null",na="null",digits=NA),status_path,useBytes=TRUE)
}
progress <- function(done,current=NULL){
  labs<-c("W00","W01","W02","W03","W04","W05","W06","W07","W08","W09","W10")
  setNames(lapply(seq_along(labs),function(i){
    st<-if(i<=done)"complete" else if(!is.null(current)&&i==current)"active" else "pending"
    list(status=st)
  }),labs)
}
latest_row <- function(path){
  x<-read.csv(path,stringsAsFactors=FALSE,check.names=FALSE)
  if(!nrow(x)) stop("Registry is empty: ",path,call.=FALSE)
  x[nrow(x),,drop=FALSE]
}
authoritative_w08 <- function(){
  reg<-read.csv("docs/workflow08/zenodo_registry.csv",stringsAsFactors=FALSE,check.names=FALSE)
  hit<-reg[as.character(reg$status)=="authoritative",,drop=FALSE]
  if(nrow(hit)!=1L) stop(sprintf("Expected one authoritative W08 row, found %d",nrow(hit)),call.=FALSE)
  p<-sprintf("docs/workflow08/zenodo/run-%s.json",as.character(hit$source_run_id[[1L]]))
  x<-fromJSON(p,simplifyVector=FALSE)
  list(pointer=p,run_id=as.character(x$source_github_run_id),records=as.integer(x$canonical_records),
       sha256=as.character(x$final_canonical_jsonl_sha256))
}

published_release_baseline <- function(){
  root <- "docs/reporting/workflow_09/data/workflow_inputs"
  stages <- c("W00","W01","W02","W03","W04","W05","W06","W07","W08")
  summaries <- setNames(lapply(stages,function(stage){
    p <- file.path(root,paste0(tolower(stage),"_summary.json"))
    if(!file.exists(p)) stop("Published-release baseline summary missing: ",p,call.=FALSE)
    x <- fromJSON(p,simplifyVector=FALSE)
    if(!identical(as.character(x$stage),stage) || !identical(as.character(x$status),"complete")) {
      stop("Published-release baseline summary is not complete: ",p,call.=FALSE)
    }
    pointer <- clean(x$pointer_path)
    if(stage != "W00" && (!nzchar(pointer) || !file.exists(pointer))) stop("Published-release baseline pointer missing: ",pointer,call.=FALSE)
    list(run_id=clean(x$source_run_id),pointer=pointer,update_id=clean(x$update_id),metrics=x$metrics)
  }),stages)

  auth <- authoritative_w08()
  if(!identical(summaries$W08$run_id,auth$run_id) || !identical(summaries$W08$pointer,auth$pointer)) {
    stop("Latest completed reporting release does not match the authoritative W08 baseline",call.=FALSE)
  }

  lean_pointer <- sprintf("docs/compaction/zenodo/run-%s.json",summaries$W02$run_id)
  if(!file.exists(lean_pointer)) stop("Published-release post-W02 lean pointer missing: ",lean_pointer,call.=FALSE)

  list(
    release_update_id=summaries$W08$update_id,
    workflow01_source_run_id=summaries$W01$run_id,
    workflow01_pointer=summaries$W01$pointer,
    workflow02_source_run_id=summaries$W02$run_id,
    workflow02_pointer=summaries$W02$pointer,
    lean_pointer=lean_pointer,
    workflow04_source_run_id=summaries$W04$run_id,
    workflow04_pointer=summaries$W04$pointer,
    workflow05_source_run_id=summaries$W05$run_id,
    workflow05_pointer=summaries$W05$pointer,
    workflow06_source_run_id=summaries$W06$run_id,
    workflow06_pointer=summaries$W06$pointer,
    workflow07_source_run_id=summaries$W07$run_id,
    workflow07_pointer=summaries$W07$pointer,
    workflow08_pointer=auth$pointer,
    workflow08_source_run_id=auth$run_id,
    canonical_records=auth$records,
    canonical_sha256=auth$sha256,
    # Keep the final comparison separate until W08 replaces the stage counts.
    final_annotation_counts=list(
      geography=list(with=as.integer(summaries$W08$metrics$geography_with),
                     without=as.integer(summaries$W08$metrics$geography_without)),
      topics=list(with=as.integer(summaries$W08$metrics$topic_with),
                  without=as.integer(summaries$W08$metrics$topic_without))
    ),
    previous_counts=list(
      search_results={
        flow_path <- "docs/reporting/workflow_09/flow_counts.json"
        if(!file.exists(flow_path)) stop("Cumulative W09 search totals unavailable: ",flow_path,call.=FALSE)
        flow <- fromJSON(flow_path,simplifyVector=FALSE)
        n <- as.integer(flow$counts$combined_search_results)
        if(length(n)!=1L || is.na(n) || n<0L) stop("Invalid cumulative W09 search total",call.=FALSE)
        n
      },
      deduplicated_records=as.integer(summaries$W01$metrics$canonical_records),
      enriched_records=as.integer(summaries$W02$metrics$enriched_records),
      retraction_exclusions=as.integer(summaries$W03$metrics$retraction_exclusions),
      screened_include=as.integer(summaries$W04$metrics$retained),
      screened_exclude=as.integer(summaries$W04$metrics$excluded),
      species_records=as.integer(summaries$W05$metrics$records),
      geography=list(
        with=as.integer(summaries$W06$metrics$resolved),
        without=as.integer(summaries$W06$metrics$records - summaries$W06$metrics$resolved)
      ),
      topics=list(
        with=as.integer(summaries$W07$metrics$records - summaries$W07$metrics$zero_topic_records),
        without=as.integer(summaries$W07$metrics$zero_topic_records)
      )
    )
  )
}
stage_from_changed <- function(){
  if(nzchar(force_stage)) return(force_stage)
  if(any(grepl("^docs/search_record/(?:[^/]+/)*(full_search|fortnightly_update|monthly_update|ad_hoc)/.*\\.json$",changed,perl=TRUE))) return("W00")
  if("docs/deduplication/zenodo_registry.csv" %in% changed) return("W01")
  if("docs/enrichment/zenodo_registry.csv" %in% changed) return("W02")
  if("docs/publication_status/zenodo_registry.csv" %in% changed) return("W03")
  if("docs/workflow04/zenodo_registry.csv" %in% changed) return("W04")
  if("docs/workflow05/zenodo_registry.csv" %in% changed) return("W05")
  if("docs/workflow06/zenodo_registry.csv" %in% changed) return("W06")
  if("docs/workflow07/zenodo_registry.csv" %in% changed) return("W07")
  if("docs/workflow08/zenodo_registry.csv" %in% changed) return("W08")
  ""
}
# Only trust a local result when the release receipt identifies its bytes.
local_result <- function(path,sha){
  if(!file.exists(path)||!nzchar(clean(sha))) return(FALSE)
  ok<-identical(digest(file=path,algo="sha256",serialize=FALSE),tolower(clean(sha)))
  if(ok) message("Verified local reporting input: ",path)
  else message("::warning::Local reporting input did not match the release, restoring verified archive")
  ok
}
published_counts <- function(p,fields){
  if(!identical(p$status,"published")||!all(fields %in% names(p)))return(FALSE)
  all(vapply(p[fields],function(n)is.numeric(n)&&length(n)==1L&&is.finite(n)&&n>=0&&n==floor(n),logical(1)))
}
cohort_ids <- function(){
  if(!file.exists(ids_path)) return(character())
  x<-trimws(readLines(ids_path,warn=FALSE));unique(x[nzchar(x)])
}
set_run <- function(s,stage,run_id,done,current,label){
  s$progress<-progress(done,current)
  s$progress$current_stage<-stage
  s$progress$completed_through<-done
  s$progress$active_position<-if(is.null(current))NULL else current
  s$progress$status_label<-label
  s$workflow_runs[[stage]]<-as.character(run_id)
  s
}
stage<-stage_from_changed()
if(!nzchar(stage)){
  cat("No relevant live-status stage detected; no-op.\n")
  quit(status=0)
}

if(stage=="W00"){
  path_re <- "^docs/search_record/(?:[^/]+/)*(full_search|fortnightly_update|monthly_update|ad_hoc)/.*\\.json$"
  if(nzchar(w00_run_id)){
    all_json <- list.files("docs/search_record",pattern="\\.json$",recursive=TRUE,full.names=TRUE)
    ps <- all_json[grepl(path_re,all_json,perl=TRUE)]
  } else {
    ps <- changed[grepl(path_re,changed,perl=TRUE)]
  }
  recs<-list()
  for(p in ps){
    z<-tryCatch(fromJSON(p,simplifyVector=FALSE),error=function(e)NULL)
    if(is.null(z)||!identical(as.character(z$schema_version),"1.2")||is.null(z$reported_search_results)) next
    parent_id<-clean((z$github%||%list())$parent_workflow_run_id)
    if(!nzchar(parent_id)) parent_id<-clean(z$github$parent_workflow_run_id)
    if(nzchar(w00_run_id) && !identical(parent_id,w00_run_id)) next
    recs[[length(recs)+1L]]<-z
  }
  if(!length(recs)) stop("W00 archive contained no matching v1.2 search records",call.=FALSE)
  parents<-vapply(recs,function(z)clean((z$github%||%list())$parent_workflow_run_id),character(1))
  if(any(!nzchar(parents))) stop("W00 search record is missing github.parent_workflow_run_id",call.=FALSE)
  parent<-if(nzchar(w00_run_id)) w00_run_id else names(sort(table(parents),decreasing=TRUE))[[1L]]
  recs<-recs[parents==parent]
  baseline<-published_release_baseline()
  source("scripts/reporting/distinct_source_results.R")
  baseline$previous_counts$gross_search_results <- baseline$previous_counts$search_results
  baseline$previous_counts$search_results <- distinct_source_results(expected_run=baseline$workflow01_source_run_id)
  update_total<-sum(vapply(recs,function(z)as.integer(z$reported_search_results),integer(1)))
  # Include manual RIS expansion events as separate W00 search results.
  manual_sources <- list()
  catalogue <- fromJSON("config/workflow01_source_catalogue.json",simplifyVector=FALSE)
  if(all(vapply(recs,function(z)identical(clean(z$run_type),"expansion"),logical(1))) && length(catalogue$pending_manual_expansions)){
    for(source in names(catalogue$pending_manual_expansions)){
      registry_path <- clean(catalogue$pending_manual_expansions[[source]]$registry)
      if(!nzchar(registry_path) || !file.exists(registry_path)) stop("Missing manual RIS expansion registry: ",source,call.=FALSE)
      registry <- fromJSON(registry_path,simplifyVector=FALSE)
      if(!identical(clean(registry$database$short_name),source)) stop("Manual RIS expansion source mismatch: ",source,call.=FALSE)
      n <- as.integer(registry$search$reported_results)
      if(length(n)!=1L || is.na(n) || n<0L) stop("Invalid manual RIS search result count: ",source,call.=FALSE)
      manual_sources[[source]] <- list(reported_search_results=n,successfully_downloaded_results=n,
        zenodo_doi=clean(registry$staging$reserved_doi),acquisition_method="ris_upload")
    }
  }
  update_total <- update_total + sum(vapply(manual_sources,function(z)z$reported_search_results,integer(1)))
  prior_total<-as.integer(baseline$previous_counts$gross_search_results)
  if(is.na(prior_total) || prior_total < 0L) stop("Published-release W00 baseline search-results total is invalid",call.=FALSE)
  total<-prior_total + update_total
  # Preserve citation-chasing hits across ordinary database search updates.
  # The previous published flow contains the cumulative independent source rows.
  previous_flow<-fromJSON("docs/reporting/workflow_09/flow_counts.json",simplifyVector=FALSE)
  previous_sources<-previous_flow$counts$source_searches
  if(!length(previous_sources))stop("Previous W09 source-hit register is missing")
  previous_cc<-sum(vapply(previous_sources,function(z)
    if(identical(as.character(z$code),"citation_chasing"))as.integer(z$hits) else 0L,integer(1)))
  db_rows<-Filter(function(z)!identical(as.character(z$code),"citation_chasing"),previous_sources)
  db_counts<-setNames(vapply(db_rows,function(z)as.integer(z$hits),integer(1)),
                     vapply(db_rows,function(z)as.character(z$code),character(1)))
  if(anyDuplicated(names(db_counts))||anyNA(db_counts)||
     sum(db_counts)+previous_cc!=prior_total)
    stop("Historical W00 database/CC source-hit counts do not reconcile")
  for(z in recs){
    src_code<-as.character(z$source)
    if(!nzchar(src_code))stop("W00 source event has no source code")
    if(!src_code%in%names(db_counts))db_counts[src_code]<-0L
    db_counts[src_code]<-db_counts[src_code]+as.integer(z$reported_search_results)
  }
  for(src_code in names(manual_sources)){
    if(!src_code%in%names(db_counts))db_counts[src_code]<-0L
    db_counts[src_code]<-db_counts[src_code]+as.integer(manual_sources[[src_code]]$reported_search_results)
  }
  if(sum(db_counts)+previous_cc!=total)stop("Updated W00 source hits do not reconcile")
  db_path<-"docs/reporting/workflow_09_inputs/current/w00_database_search_hits.csv"
  dir.create(dirname(db_path),recursive=TRUE,showWarnings=FALSE)
  write.csv(data.frame(source_code=names(db_counts),hits=as.integer(db_counts)),
            db_path,row.names=FALSE,quote=TRUE)
  dates<-as.Date(substr(vapply(recs,function(z)as.character(z$recorded_at_utc),character(1)),1,10))
  src<-setNames(lapply(recs,function(z)list(
    reported_search_results=as.integer(z$reported_search_results),
    successfully_downloaded_results=as.integer(z$successfully_downloaded_results)
  )),vapply(recs,function(z)as.character(z$source),character(1)))
  if(any(names(manual_sources) %in% names(src))) stop("Duplicate manual/API event source",call.=FALSE)
  src<-c(src,manual_sources)
  s<-list(
    schema="living-evidence-map-current-run-status-v1",
    update_id=paste0("w00-run-",parent),
    branch="workflow01-final-architecture",
    started_at_utc=format(Sys.time(),tz="UTC",format="%Y-%m-%dT%H:%M:%SZ"),
    last_updated_at_utc=NULL,
    baseline=baseline,
    search=list(workflow00_run_id=parent,search_date=as.character(max(dates,na.rm=TRUE)),
                search_results=NULL,gross_search_results=update_total,sources=src,
                 database_search_results=as.integer(sum(db_counts)),
                 citation_chasing_total_results=as.integer(previous_cc)),
    cohort=list(record_ids_path=ids_path,record_ids_sha256=NULL,deduplicated_records=NULL),
    counts=list(
      search_results=baseline$previous_counts$search_results,gross_search_results=total,
      deduplicated_records=baseline$previous_counts$deduplicated_records,
      enriched_records=baseline$previous_counts$enriched_records,
      retraction_exclusions=baseline$previous_counts$retraction_exclusions,
      screened_include=baseline$previous_counts$screened_include,
      screened_exclude=baseline$previous_counts$screened_exclude,
      species_records=baseline$previous_counts$species_records,
      geography=baseline$previous_counts$geography,
      topics=baseline$previous_counts$topics
    ),
    progress=progress(1L,2L),
    workflow_runs=list(W00=parent)
  )
  s$progress$current_stage<-"W00";s$progress$completed_through<-1L;s$progress$active_position<-2L
  s$progress$status_label<-"Search complete; awaiting deduplication"
  if(file.exists(ids_path)) unlink(ids_path)
  save_status(s)
  cat(sprintf("PASS: W00 live status initialised for %s with %d cumulative search results (+%d this update)\n",parent,total,update_total))
  quit(status=0)
}

s<-load_status()
if(is.null(s)){
  cat(sprintf("No current_run_status.json exists; ignoring %s historical/provenance update.\n",stage))
  quit(status=0)
}

if(stage_status %in% c("start","waiting_human") && stage %in% sprintf("W%02d",1:8)){
  stage_num<-as.integer(sub("^W0?","",stage))
  labels<-list(
    W01=list(start="Deduplication in progress",waiting_human="Deduplication awaiting human review"),
    W02=list(start="Enrichment in progress",waiting_human="Enrichment awaiting human review"),
    W03=list(start="Retraction screening in progress",waiting_human="Retraction screening awaiting human review"),
    W04=list(start="Relevance screening in progress",waiting_human="Screening awaiting human review"),
    W05=list(start="Species coding in progress",waiting_human="Species coding awaiting human review"),
    W06=list(start="Geography coding in progress",waiting_human="Geography coding awaiting human review"),
    W07=list(start="Topic coding in progress",waiting_human="Topic coding awaiting human review"),
    W08=list(start="Final adjudication in progress",waiting_human="Final adjudication awaiting human review")
  )
  s$progress<-progress(stage_num,stage_num+1L)
  s$progress$current_stage<-stage
  s$progress$completed_through<-stage_num
  s$progress$active_position<-stage_num+1L
  s$progress$status_label<-labels[[stage]][[stage_status]]
  s$workflow_runs[[stage]]<-as.character(Sys.getenv("GITHUB_RUN_ID",""))
  save_status(s)
  cat(sprintf("PASS: %s live status marked %s\n",stage,stage_status))
  quit(status=0)
}

if(stage=="W01"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W01 pointer not found: ",ptr,call.=FALSE)
    p<-fromJSON(ptr,simplifyVector=FALSE)
    if(!as.character(p$state) %in% c("delta","final")) stop("W01 pointer is not final/delta",call.=FALSE)
    run_id<-as.character(p$github_run_id)
  } else {
    row<-latest_row("docs/deduplication/zenodo_registry.csv")
    if(!as.character(row$state[[1L]]) %in% c("delta","final")) stop("Latest W01 registry row is not final/delta",call.=FALSE)
    run_id<-as.character(row$github_run_id[[1L]])
    ptr<-sprintf("docs/deduplication/zenodo/run-%s.json",run_id)
    p<-fromJSON(ptr,simplifyVector=FALSE)
  }

  # KPI semantics are totals for the current update state, not only the newly
  # added manifestation cohort. This avoids coupling reporting to delta-key
  # reconstruction and matches the dashboard labels shown to the user.
  s$cohort$record_ids_sha256<-NULL
  s$cohort$deduplicated_records<-as.integer(p$canonical_records)
  # The W01 source snapshot calculates the search KPI after deduplication.
  s$counts$deduplicated_records<-as.integer(p$canonical_records)
  s<-set_run(s,"W01",run_id,2L,3L,"Deduplication complete; Workflow 02 enrichment in progress")
  save_status(s)
  cat(sprintf("PASS: W01 total current state = %d manifestations -> %d canonical records\n",
              as.integer(p$source_manifestations),as.integer(p$canonical_records)))
  quit(status=0)
}

if(stage=="W02"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W02 pointer not found: ",ptr,call.=FALSE)
    px<-fromJSON(ptr,simplifyVector=FALSE)
    run_id<-as.character(px$github_run_id)
  } else {
    row<-latest_row("docs/enrichment/zenodo_registry.csv");run_id<-as.character(row$github_run_id[[1L]])
    ptr<-sprintf("docs/enrichment/zenodo/run-%s.json",run_id)
  }
  px<-fromJSON(ptr,simplifyVector=FALSE)
  stopifnot(identical(as.character(px$github_run_id),run_id))
  input<-"outputs/workflow02_state/cumulative_patch.jsonl"
  if(!local_result(input,px$cumulative_patch_sha256)){
    out<-tempfile("w02_");dir.create(out)
    st<-system2("Rscript",c("scripts/updater/workflow_02_restore_state_from_zenodo.R","--pointer",ptr,"--output-dir",out))
    if(st!=0L) stop("Failed restoring W02 state",call.=FALSE)
    p<-list.files(out,pattern="^cumulative_patch\\.jsonl$",recursive=TRUE,full.names=TRUE)
    if(length(p)!=1L) stop("Restored W02 state lacks cumulative_patch.jsonl",call.=FALSE)
    input<-p[[1L]]
  }
  rr<-read_jsonl(input)
  enriched<-sum(vapply(rr,function(z){
    !is.null(z$title)||!is.null(z$abstract)||!is.null(z$author_keywords)
  },logical(1)))
  s$counts$enriched_records<-as.integer(enriched)
  s<-set_run(s,"W02",run_id,3L,4L,"Enrichment complete; awaiting retraction screening")
  save_status(s);cat(sprintf("PASS: W02 current-run enriched records = %d\n",enriched));quit(status=0)
}

if(stage=="W03"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W03 pointer not found: ",ptr,call.=FALSE)
    px<-fromJSON(ptr,simplifyVector=FALSE)
    run_id<-as.character(px$source_github_run_id)
  } else {
    row<-latest_row("docs/publication_status/zenodo_registry.csv");run_id<-as.character(row$source_github_run_id[[1L]])
    ptr<-sprintf("docs/publication_status/zenodo/run-%s.json",run_id)
  }
  px<-fromJSON(ptr,simplifyVector=FALSE)
  stopifnot(identical(as.character(px$source_github_run_id),run_id))
  if(published_counts(px,c("records","exclude_from_workflow04"))){
    message("Using published W03 receipt for reporting")
    stopifnot(px$exclude_from_workflow04<=px$records); n<-px$exclude_from_workflow04
  } else {
    input<-"outputs/workflow03/publication_status.jsonl"
    if(!local_result(input,px$publication_status_sha256)){
      out<-tempfile("w03_");dir.create(out)
      st<-system2("Rscript",c("scripts/updater/workflow_03_restore_state_from_zenodo.R","--pointer",ptr,"--output-dir",out))
      if(st!=0L) stop("Failed restoring W03 state",call.=FALSE)
      input<-file.path(out,"publication_status.jsonl")
    }
    rr<-read_jsonl(input)
    n<-sum(vapply(rr,function(z)isTRUE(z$publication_status$exclude_from_workflow04),logical(1)))
  }
  s$counts$retraction_exclusions<-as.integer(n)
  s<-set_run(s,"W03",run_id,4L,5L,"Retraction screening complete; awaiting relevance screening")
  save_status(s);cat(sprintf("PASS: W03 current-run retraction/withdrawal exclusions = %d\n",n));quit(status=0)
}

if(stage=="W04"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W04 pointer not found: ",ptr,call.=FALSE)
    px<-fromJSON(ptr,simplifyVector=FALSE)
    run_id<-as.character(px$source_github_run_id)
  } else {
    row<-latest_row("docs/workflow04/zenodo_registry.csv");run_id<-as.character(row$source_github_run_id[[1L]])
    ptr<-sprintf("docs/workflow04/zenodo/run-%s.json",run_id)
  }
  px<-fromJSON(ptr,simplifyVector=FALSE)
  stopifnot(identical(as.character(px$source_github_run_id),run_id))
  if(published_counts(px,c("records","retained","excluded","unresolved"))){
    message("Using published W04 receipt for reporting")
    stopifnot(px$retained+px$excluded+px$unresolved==px$records); s$counts$screened_include<-px$retained; s$counts$screened_exclude<-px$excluded
  } else {
    input<-"outputs/workflow04_final/workflow04_final_screening_layer.jsonl"
    if(!local_result(input,px$workflow04_final_screening_layer_sha256)){
      out<-tempfile("w04_");dir.create(out)
      st<-system2("Rscript",c("scripts/updater/workflow_04_restore_state_from_zenodo.R","--pointer",ptr,"--output-dir",out))
      if(st!=0L) stop("Failed restoring W04 state",call.=FALSE)
      p<-list.files(out,pattern="^workflow04_final_screening_layer\\.jsonl$",recursive=TRUE,full.names=TRUE)
      if(length(p)!=1L) stop("Restored W04 state lacks final screening layer",call.=FALSE)
      input<-p[[1L]]
    }
    rr<-read_jsonl(input)
    dec<-vapply(rr,function(z)clean((z$screening%||%list())$decision),character(1))
    s$counts$screened_include<-sum(dec=="retain");s$counts$screened_exclude<-sum(dec=="exclude")
  }
  s<-set_run(s,"W04",run_id,5L,6L,"Screening complete; awaiting species coding")
  save_status(s);cat(sprintf("PASS: W04 current-run screening include=%d exclude=%d\n",s$counts$screened_include,s$counts$screened_exclude));quit(status=0)
}

if(stage=="W05"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W05 pointer not found: ",ptr,call.=FALSE)
    px<-fromJSON(ptr,simplifyVector=FALSE)
    run_id<-as.character(px$source_github_run_id)
  } else {
    row<-latest_row("docs/workflow05/zenodo_registry.csv");run_id<-as.character(row$source_github_run_id[[1L]])
    ptr<-sprintf("docs/workflow05/zenodo/run-%s.json",run_id)
    px<-fromJSON(ptr,simplifyVector=FALSE)
  }
  s$counts$species_records<-as.integer(px$records)
  s<-set_run(s,"W05",run_id,6L,7L,"Species coding complete; awaiting geography coding")
  save_status(s);cat(sprintf("PASS: W05 current-run species records = %d\n",s$counts$species_records));quit(status=0)
}

if(stage=="W06"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W06 pointer not found: ",ptr,call.=FALSE)
    px<-fromJSON(ptr,simplifyVector=FALSE)
    run_id<-as.character(px$source_github_run_id)
  } else {
    row<-latest_row("docs/workflow06/zenodo_registry.csv");run_id<-as.character(row$source_github_run_id[[1L]])
    ptr<-sprintf("docs/workflow06/zenodo/run-%s.json",run_id)
  }
  px<-fromJSON(ptr,simplifyVector=FALSE)
  stopifnot(identical(as.character(px$source_github_run_id),run_id))
  if(published_counts(px,c("records","resolved_n","none_n","unresolved_n"))){
    message("Using published W06 receipt for reporting")
    stopifnot(px$resolved_n+px$none_n+px$unresolved_n==px$records); with<-px$resolved_n; without<-px$records-with
  } else {
    input<-"outputs/workflow06_final/workflow06_geography_layer.csv"
    if(!local_result(input,px$workflow06_geography_layer_sha256)){
      out<-tempfile("w06_");dir.create(out)
      st<-system2("Rscript",c("scripts/updater/workflow_06_restore_state_from_zenodo.R","--pointer",ptr,"--output-dir",out))
      if(st!=0L) stop("Failed restoring W06 state",call.=FALSE)
      p<-list.files(out,pattern="^workflow06_geography_layer\\.csv$",recursive=TRUE,full.names=TRUE)
      input<-p[[1L]]
    }
    g<-read.csv(input,stringsAsFactors=FALSE,check.names=FALSE)
    with<-sum(as.character(g$geography_status)=="RESOLVED");without<-nrow(g)-with
  }
  s$counts$geography<-list(with=as.integer(with),without=as.integer(without))
  s<-set_run(s,"W06",run_id,7L,8L,"Geography coding complete; awaiting topic coding")
  save_status(s);cat(sprintf("PASS: W06 current-run geography With=%d Without=%d\n",with,without));quit(status=0)
}

if(stage=="W07"){
  if(nzchar(pointer_path)){
    ptr<-pointer_path
    if(!file.exists(ptr)) stop("W07 pointer not found: ",ptr,call.=FALSE)
    px<-fromJSON(ptr,simplifyVector=FALSE)
    run_id<-as.character(px$source_github_run_id)
  } else {
    row<-latest_row("docs/workflow07/zenodo_registry.csv");run_id<-as.character(row$source_github_run_id[[1L]])
    ptr<-sprintf("docs/workflow07/zenodo/run-%s.json",run_id)
  }
  px<-fromJSON(ptr,simplifyVector=FALSE)
  stopifnot(identical(as.character(px$source_github_run_id),run_id))
  if(published_counts(px,c("records","zero_topic_records"))){
    message("Using published W07 receipt for reporting")
    stopifnot(px$zero_topic_records<=px$records); without<-px$zero_topic_records; with<-px$records-without
  } else {
    input<-"outputs/workflow07_state/workflow07_topic_record_qc.csv"
    if(!local_result(input,px$workflow07_topic_record_qc_sha256)){
      out<-tempfile("w07_");dir.create(out)
      st<-system2("Rscript",c("scripts/updater/workflow_07_restore_state_from_zenodo.R","--pointer",ptr,"--output-dir",out))
      if(st!=0L) stop("Failed restoring W07 state",call.=FALSE)
      p<-list.files(out,pattern="^workflow07_topic_record_qc\\.csv$",recursive=TRUE,full.names=TRUE)
      input<-p[[1L]]
    }
    q<-read.csv(input,stringsAsFactors=FALSE,check.names=FALSE)
    tc<-suppressWarnings(as.integer(q$topic_count_retained));tc[is.na(tc)]<-0L
    with<-sum(tc>0L);without<-sum(tc==0L)
  }
  s$counts$topics<-list(with=as.integer(with),without=as.integer(without))
  s<-set_run(s,"W07",run_id,8L,9L,"Topic coding complete; awaiting final adjudication")
  save_status(s);cat(sprintf("PASS: W07 current-run topics With=%d Without=%d\n",with,without));quit(status=0)
}

if(stage=="W08"){
  reg<-read.csv("docs/workflow08/zenodo_registry.csv",stringsAsFactors=FALSE,check.names=FALSE)
  hit<-reg[as.character(reg$status)=="authoritative",,drop=FALSE]
  if(nrow(hit)!=1L) stop("Expected exactly one authoritative W08 row",call.=FALSE)
  run_id<-as.character(hit$source_run_id[[1L]])
  ptr<-sprintf("docs/workflow08/zenodo/run-%s.json",run_id)
  px<-fromJSON(ptr,simplifyVector=FALSE)
  stopifnot(identical(as.character(px$source_github_run_id),run_id))
  input<-"outputs/workflow08/living_evidence_map_canonical_final.jsonl"
  if(!local_result(input,px$final_canonical_jsonl_sha256)){
    out<-tempfile("w08_");dir.create(out)
    canon<-file.path(out,"canonical.jsonl")
    st<-system2("Rscript",c("scripts/updater/workflow_10_restore_canonical_from_zenodo.R","--pointer",ptr,"--output",canon))
    if(st!=0L) stop("Failed restoring W08 canonical",call.=FALSE)
    input<-canon
  }
  rr<-read_jsonl(input)
  gw<-sum(vapply(rr,function(z)identical(clean((z$geography%||%list())$status),"RESOLVED"),logical(1)))
  tw<-sum(vapply(rr,function(z)length((z$topics%||%list())$path_ids%||%character())>0L,logical(1)))
  # Older status files already use final W08 baselines.
  final <- s$baseline$final_annotation_counts
  if(!is.null(final)){
    s$baseline$previous_counts$geography <- final$geography
    s$baseline$previous_counts$topics <- final$topics
  }
  s$counts$geography<-list(with=as.integer(gw),without=as.integer(length(rr)-gw))
  s$counts$topics<-list(with=as.integer(tw),without=as.integer(length(rr)-tw))
  s<-set_run(s,"W08",run_id,9L,10L,"Final adjudication complete; awaiting report build")
  save_status(s);cat(sprintf("PASS: W08 final current-run geography With=%d Without=%d; topics With=%d Without=%d\n",gw,length(rr)-gw,tw,length(rr)-tw));quit(status=0)
}

if(stage=="W09"){
  if(stage_status=="start"){
    s<-set_run(s,"W09",Sys.getenv("GITHUB_RUN_ID",""),9L,10L,"Report build in progress")
    save_status(s);cat("PASS: W09 current-run progress started\n");quit(status=0)
  }
  s<-set_run(s,"W09",Sys.getenv("GITHUB_RUN_ID",""),10L,11L,"Report complete; awaiting dashboard build")
  save_status(s);cat("PASS: W09 current-run progress complete\n");quit(status=0)
}

if(stage=="W10"){
  current_stage <- clean((s$progress %||% list())$current_stage)
  completed_now <- suppressWarnings(as.integer((s$progress %||% list())$completed_through %||% NA_integer_))

  # W10 is also run independently for dashboard validation/preview work. Such
  # runs must never jump an in-progress update from an earlier workflow to
  # "complete". Only the sequential W09 -> W10 production handoff may advance
  # live current-run status.
  eligible_w10 <- current_stage %in% c("W09","W10") &&
    !is.na(completed_now) && completed_now >= 10L
  if(!eligible_w10){
    cat(sprintf(
      "No-op: W10 status update ignored because current run is at %s (completed_through=%s), not the W09/W10 handoff.\n",
      if(nzchar(current_stage)) current_stage else "<unknown>",
      if(is.na(completed_now)) "NA" else as.character(completed_now)
    ))
    quit(status=0)
  }

  if(stage_status=="start"){
    s<-set_run(s,"W10",Sys.getenv("GITHUB_RUN_ID",""),10L,11L,"Report complete; dashboard build in progress")
    save_status(s);cat("PASS: W10 current-run progress started\n");quit(status=0)
  }
  if(!identical(current_stage,"W10")){
    stop("W10 completion refused because current-run status was not first marked W10 active",call.=FALSE)
  }
  s<-set_run(s,"W10",Sys.getenv("GITHUB_RUN_ID",""),11L,NULL,"Current update complete")
  save_status(s);cat("PASS: W10 current-run progress complete\n");quit(status=0)
}

stop("Unsupported stage: ",stage,call.=FALSE)
