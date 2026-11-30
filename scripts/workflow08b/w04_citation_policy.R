# Citation-chasing-only W04 policy, version 1. Never use DOI or provider
# identity to infer acquisition route. Only new canonical work IDs qualify.
citation_cohort <- function(canonical_ids, root="."){
  j<-function(p)jsonlite::fromJSON(file.path(root,p),simplifyVector=FALSE)
  s<-j("docs/current_run/current_run_status.json")
  id<-as.character(s$update_id)
  stopifnot(grepl("^[A-Za-z0-9._-]+$",id))
  p<-file.path("docs/workflow08b/routing",paste0(id,".json"))
  if(!file.exists(file.path(root,p)))return(character())
  route<-j(p)
  if(!identical(route$stage,"supplemental_w01_started"))return(character())
  k<-j(file.path("docs/workflow08b/kpis",paste0(id,".json")))
  old<-as.character(route$original_w01_run_id);new<-as.character(route$supplemental_w01_run_id)
  stopifnot(identical(route$update_id,id),identical(k$update_id,id),
    identical(k$candidate_status,"final"),identical(k$original_w01_run_id,old),
    identical(k$supplemental_w01_run_id,new),identical(as.character(s$workflow_runs$W01),new),
    grepl("^[0-9]+$",old),grepl("^[0-9]+$",new))
  p1<-j(paste0("docs/deduplication/zenodo/run-",old,".json"))
  p2<-j(paste0("docs/deduplication/zenodo/run-",new,".json"))
  stopifnot(identical(p1$status,"published"),identical(p2$status,"published"),
    identical(as.character(p2$previous_github_run_id),old),as.integer(p2$delta_canonical_retired_ids)==0L,
    !anyNA(canonical_ids),all(nzchar(canonical_ids)),!anyDuplicated(canonical_ids),
    length(canonical_ids)==as.integer(p2$canonical_records))
  commit<-as.character(k$baseline_membership_commit)
  stopifnot(grepl("^[0-9a-f]{40}$",commit))
  tmp<-tempfile();dir.create(tmp);on.exit(unlink(tmp,recursive=TRUE))
  for(f in c("w01_source_manifest.json","w01_source_membership.csv")){
    rc<-system2("git",c("-C",shQuote(root),"show",paste0(commit,":docs/reporting/workflow_09_inputs/current/",f)),stdout=file.path(tmp,f))
    stopifnot(rc==0L)
  }
  m<-jsonlite::fromJSON(file.path(tmp,"w01_source_manifest.json"))
  csv<-file.path(tmp,"w01_source_membership.csv")
  stopifnot(identical(as.character(m$source_run_id),old),identical(m$canonical_sha256,p1$canonical_jsonl_sha256),
    identical(m$w01_source_membership_sha256,digest::digest(file=csv,algo="sha256",serialize=FALSE)))
  prior<-read.csv(csv,colClasses="character")$record_id
  stopifnot(length(prior)==as.integer(p1$canonical_records),!anyNA(prior),!anyDuplicated(prior),all(prior%in%canonical_ids))
  cohort<-setdiff(canonical_ids,prior)
  stopifnot(length(cohort)==as.integer(k$new_candidates))
  cohort
}
citation_rule_exclude <- function(row,cohort){
  s<-row$screening
  if(!as.character(row$record_id)%in%cohort||!identical(s$decision,"uncertain")||
     !identical(s$technical_failure_present,FALSE)||!is.null(s$human_adjudication))return(FALSE)
  v<-as.character(unlist(s$votes,use.names=FALSE))
  length(v)==3L&&!anyNA(v)&&all(v%in%c("retain","exclude","uncertain"))&&
    (any(v=="exclude")||all(v=="uncertain"))
}
citation_rule_apply <- function(row){
  row$screening$model_decision_before_citation_rule<-row$screening$decision
  row$screening$model_decision_origin_before_citation_rule<-row$screening$decision_origin
  row$screening$decision<-"exclude"
  row$screening$decision_origin<-"citation_chasing_strict_relevance_v1"
  row$screening$requires_human_review<-FALSE
  row$screening$citation_chasing_rule<-list(version="1",basis="Uncertain three-model consensus with at least one exclusion vote or three uncertain votes; newly introduced citation-chasing publication only")
  row
}
