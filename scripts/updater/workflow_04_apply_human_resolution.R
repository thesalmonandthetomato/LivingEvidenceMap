#!/usr/bin/env Rscript
suppressPackageStartupMessages({library(jsonlite);library(digest)})
args<-commandArgs(trailingOnly=TRUE)
arg<-function(flag,default=NULL){i<-match(flag,args);if(is.na(i))return(default);if(i==length(args))stop(sprintf("Missing value after %s",flag),call.=FALSE);args[[i+1L]]}
layer_path<-arg("--source-layer");canonical_path<-arg("--canonical");decisions_path<-arg("--decisions");source_summary_path<-arg("--source-summary");output_dir<-arg("--output-dir")
if(any(vapply(list(layer_path,canonical_path,decisions_path,source_summary_path,output_dir),is.null,logical(1))))stop("Required W04 human-resolution argument missing",call.=FALSE)
`%||%`<-function(x,y)if(is.null(x))y else x
scalar<-function(x){if(is.null(x)||!length(x))return("");z<-as.character(x[[1L]]);if(is.na(z))"" else trimws(z)}
textify<-function(x){
  if(is.null(x))return("")
  if(is.character(x))return(paste(x[nzchar(x)],collapse="; "))
  if(is.atomic(x))return(paste(as.character(x),collapse="; "))
  if(is.list(x))return(paste(Filter(nzchar,vapply(x,textify,character(1))),collapse="; "))
  as.character(x)
}
first_nonempty<-function(...){for(x in list(...)){z<-textify(x);if(nzchar(trimws(z)))return(trimws(z))};""}
screening_view<-function(r){
  c<-r$canonical%||%list()
  list(
    title=first_nonempty(c$title,r$title),
    abstract=first_nonempty(c$abstract,r[["abstract"]]),
    keywords=first_nonempty(c$keywords,r$keywords),
    journal_source_title=first_nonempty(c$source_title,c$journal,r$source_title,r$journal),
    affiliations=first_nonempty(c$affiliations,r$affiliations),
    funding=first_nonempty(c$funding,c$funders,r$funding,r$funders)
  )
}
screening_fingerprint<-function(r){
  digest(toJSON(screening_view(r),auto_unbox=TRUE,null="null",na="null",digits=NA),algo="sha256",serialize=FALSE)
}
readj<-function(p){x<-readLines(p,warn=FALSE,encoding="UTF-8");x<-x[nzchar(trimws(x))];lapply(x,function(z)fromJSON(z,simplifyVector=FALSE))}
writej<-function(rows,p){con<-file(p,"wt",encoding="UTF-8");on.exit(close(con));for(z in rows)writeLines(toJSON(z,auto_unbox=TRUE,null="null",na="null",digits=NA),con,useBytes=TRUE)}
layer<-readj(layer_path);canonical<-readj(canonical_path);decisions<-readj(decisions_path);src<-fromJSON(paste(readLines(source_summary_path,warn=FALSE,encoding="UTF-8"),collapse="\n"),simplifyVector=FALSE)
ids<-vapply(layer,function(z)scalar(z$record_id),character(1));if(any(!nzchar(ids))||anyDuplicated(ids))stop("Source W04 layer identity invariant failed",call.=FALSE)
uncertain_ids<-ids[vapply(layer,function(z)identical(scalar((z$screening%||%list())$decision),"uncertain"),logical(1))]
dids<-vapply(decisions,function(z)scalar(z$record_id),character(1));if(any(!nzchar(dids))||anyDuplicated(dids))stop("Human resolution decision identity invariant failed",call.=FALSE)
# A reduced citation-chasing queue is explicitly bound to the original run,
# source layer and reduced queue checksum by its committed policy receipt.
auto_ids<-character()
policy_receipt<-arg("--citation-policy-receipt","")
if(nzchar(policy_receipt)){
  source("scripts/workflow08b/w04_citation_policy.R")
  p<-fromJSON(policy_receipt,simplifyVector=FALSE)
  stopifnot(identical(p$schema,"w04-citation-policy-reduction-v1"),
    identical(p$source_layer_sha256,digest(file=layer_path,algo="sha256",serialize=FALSE)),
    identical(p$reduced_queue_sha256,Sys.getenv("QUEUE_SHA256")),
    identical(p$source_run_id,Sys.getenv("SOURCE_RUN_ID")))
  cohort<-citation_cohort(vapply(canonical,function(r)scalar((r$identity%||%list())$record_id),character(1)))
  auto<-vapply(layer,citation_rule_exclude,logical(1),cohort=cohort)
  auto_ids<-ids[auto]
  stopifnot(length(auto_ids)==as.integer(p$automated_exclusions),
    length(dids)==as.integer(p$remaining_review),
    !length(intersect(auto_ids,dids)),
    setequal(c(dids,auto_ids),uncertain_ids))
  layer[auto]<-lapply(layer[auto],citation_rule_apply)
}
if(!setequal(c(dids,auto_ids),uncertain_ids))stop(sprintf("Resolution decisions do not exactly cover uncertain W04 set: human=%d automated=%d uncertain=%d",length(dids),length(auto_ids),length(uncertain_ids)),call.=FALSE)
uncertain_ids<-setdiff(uncertain_ids,auto_ids)
dmap<-setNames(decisions,dids)
for(i in seq_along(layer)){
  id<-ids[[i]]
  if(!id%in%uncertain_ids)next
  d<-dmap[[id]];choice<-scalar(d$decision)
  if(!choice%in%c("retain","exclude"))stop(sprintf("Invalid human resolution for %s",id),call.=FALSE)
  layer[[i]]$screening$decision<-choice
  layer[[i]]$screening$decision_origin<-"human_adjudication_after_luna_uncertain"
  layer[[i]]$screening$requires_human_review<-FALSE
  layer[[i]]$screening$human_adjudication<-list(
    decision=choice,rationale=scalar(d$rationale),reviewer=scalar(d$reviewer),
    adjudicated_at_utc=scalar(d$adjudicated_at_utc)
  )
}
final_dec<-vapply(layer,function(z)scalar((z$screening%||%list())$decision),character(1))
if(any(!final_dec%in%c("retain","exclude")))stop("Human-resolved W04 layer still contains non-substantive decisions",call.=FALSE)
cids<-vapply(canonical,function(r)scalar((r$identity%||%list())$record_id),character(1));if(any(!nzchar(cids))||anyDuplicated(cids))stop("Canonical identity invariant failed",call.=FALSE)

abstract_edit_n<-0L
human_abstract_corrections<-list()
for(d in decisions){
  edited<-scalar(d$edited_abstract)
  if(!nzchar(edited))next
  id<-scalar(d$record_id)
  j<-match(id,cids)
  li<-match(id,ids)
  if(is.na(j))stop(sprintf("W04 abstract edit refers to unknown canonical record: %s",id),call.=FALSE)
  if(is.na(li))stop(sprintf("W04 abstract edit refers to record absent from screening layer: %s",id),call.=FALSE)
  if(is.null(canonical[[j]]$canonical) || !is.list(canonical[[j]]$canonical)) canonical[[j]]$canonical<-list()
  canonical[[j]]$canonical[["abstract"]]<-edited
  if(is.null(canonical[[j]]$abstract_enrichment) || !is.list(canonical[[j]]$abstract_enrichment)) canonical[[j]]$abstract_enrichment<-list()
  canonical[[j]]$abstract_enrichment$human_w04_resolution_edit<-list(
    source="human_w04_model_uncertainty_resolution",
    reviewer=scalar(d$abstract_edit_reviewer),
    saved_at_utc=scalar(d$abstract_edit_saved_at_utc),
    edit_id=scalar(d$abstract_edit_id)
  )

  # The human decision is made against the edited abstract. Persist the
  # post-edit fingerprint in the companion screening layer so a future update
  # compares against the bibliographic state actually adjudicated by the human.
  if(is.null(layer[[li]]$screening) || !is.list(layer[[li]]$screening)) layer[[li]]$screening<-list()
  view<-screening_view(canonical[[j]])
  old_fp<-scalar(layer[[li]]$screening$screening_input_sha256)
  new_fp<-screening_fingerprint(canonical[[j]])
  layer[[li]]$screening$screening_input_sha256<-new_fp
  layer[[li]]$screening$input_title_present<-nzchar(trimws(view$title))
  layer[[li]]$screening$input_abstract_present<-nzchar(trimws(view$abstract))
  layer[[li]]$screening$human_edit_fingerprint_refresh<-list(
    prior_screening_input_sha256=if(nzchar(old_fp))old_fp else NULL,
    refreshed_screening_input_sha256=new_fp,
    reason="human_w04_abstract_edit"
  )

  # Persist every human-entered abstract correction, including corrections on
  # records ultimately excluded at W04. Use DOI and title as stable recovery
  # identities because corrected W01 clustering can legitimately change work_id.
  cc<-canonical[[j]]$canonical%||%list()
  human_abstract_corrections[[length(human_abstract_corrections)+1L]]<-list(
    schema="living-evidence-map-w04-human-abstract-correction-v1",
    record_id_at_edit=id,
    decision=scalar(d$decision),
    doi=if(nzchar(scalar(cc$doi)))scalar(cc$doi) else NULL,
    title=first_nonempty(cc$title,canonical[[j]]$title),
    edited_abstract=edited,
    abstract_edit_id=scalar(d$abstract_edit_id),
    abstract_edit_reviewer=scalar(d$abstract_edit_reviewer),
    abstract_edit_saved_at_utc=scalar(d$abstract_edit_saved_at_utc),
    screening_input_sha256_after_edit=new_fp
  )
  abstract_edit_n<-abstract_edit_n+1L
}
cmap<-setNames(canonical,cids)
included_ids<-ids[final_dec=="retain"];excluded_ids<-ids[final_dec=="exclude"]
if(length(setdiff(ids,cids)))stop("W04 layer contains IDs absent from canonical",call.=FALSE)
dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)
writej(layer,file.path(output_dir,"workflow04_final_screening_layer.jsonl"))
writej(human_abstract_corrections,file.path(output_dir,"workflow04_human_abstract_corrections.jsonl"))
file.create(file.path(output_dir,"workflow04_human_review_queue.jsonl"))
writeLines(included_ids,file.path(output_dir,"workflow04_included_record_ids.txt"),useBytes=TRUE)
writeLines(excluded_ids,file.path(output_dir,"workflow04_excluded_record_ids.txt"),useBytes=TRUE)
writej(unname(cmap[included_ids]),file.path(output_dir,"workflow04_included_canonical.jsonl"))
summary<-list(
 schema="living-evidence-map-workflow04-final-screening-v3",status="PASS",
 mode=as.character(src$mode%||%"update"),canonical_records=length(canonical),
 workflow03_excluded=as.integer(src$workflow03_excluded),workflow03_eligible=length(ids),
 reused_records=as.integer(src$reused_records),newly_screened_records=as.integer(src$newly_screened_records),
 new_record_ids=as.integer(src$new_record_ids),changed_screening_input=as.integer(src$changed_screening_input),
 final_retain=length(included_ids),final_exclude=length(excluded_ids),unresolved=0L,
 inclusion_rate=if(length(ids))length(included_ids)/length(ids)else NA_real_,
 canonical_input_sha256=digest(file=canonical_path,algo="sha256",serialize=FALSE),
 complete_layer_sha256=digest(file=file.path(output_dir,"workflow04_final_screening_layer.jsonl"),algo="sha256",serialize=FALSE),
 included_record_ids_sha256=digest(file=file.path(output_dir,"workflow04_included_record_ids.txt"),algo="sha256",serialize=FALSE),
 excluded_record_ids_sha256=digest(file=file.path(output_dir,"workflow04_excluded_record_ids.txt"),algo="sha256",serialize=FALSE),
 human_resolution_records=length(decisions),
 citation_chasing_rule_exclusions=length(auto_ids)+as.integer(src$citation_chasing_rule_exclusions%||%0L),
 human_abstract_edits=abstract_edit_n,
 human_abstract_corrections_sha256=digest(file=file.path(output_dir,"workflow04_human_abstract_corrections.jsonl"),algo="sha256",serialize=FALSE),
 generated_at_utc=format(Sys.time(),tz="UTC",format="%Y-%m-%dT%H:%M:%SZ")
)
writeLines(toJSON(summary,auto_unbox=TRUE,pretty=TRUE,null="null",na="null"),file.path(output_dir,"summary.json"),useBytes=TRUE)
cat(sprintf("PASS: applied %d W04 human resolutions; retain=%d exclude=%d unresolved=0\n",length(decisions),length(included_ids),length(excluded_ids)))
