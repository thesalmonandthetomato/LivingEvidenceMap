#!/usr/bin/env Rscript
# Integrated orchestration simulation, using real production decision functions.
# Scientific stage outputs are deliberately synthetic; no service credentials.
suppressPackageStartupMessages({library(jsonlite);library(digest)})
repo<-normalizePath(".")
source("scripts/workflow08b/resolve_processing_baseline.R")
source("scripts/workflow08b/pin_processing_baseline.R")
source("scripts/workflow08b/w04_citation_policy.R")
source("scripts/workflow08b/ensure_w09_handoff.R")
source("scripts/workflow08b/ensure_w10_handoff.R")
# The active run may be mid-month. Use one completed release for every fixture input.
summary_path <- "docs/reporting/workflow_09/data/workflow_inputs"
published02 <- fromJSON(file.path(summary_path,"w02_summary.json"))
published08 <- fromJSON(file.path(summary_path,"w08_summary.json"))
registry<-fromJSON("docs/workflow08b/monthly_checkpoint_registry.json",simplifyVector=FALSE)
# Discovery can finish before adjudication and publication. Build the
# simulation registry as it stood at the verified published W08 release.
published_checkpoint <- Filter(function(z)
 identical(z$status,"verified_archive") &&
 identical(z$post_chasing_w08_source_run_id,published08$source_run_id) &&
 identical(z$post_chasing_w08_sha256,published08$metrics$final_canonical_sha256),
 registry$checkpoints)
stopifnot(length(published_checkpoint)==1L,nzchar(published08$source_run_id),
          nzchar(published08$metrics$final_canonical_sha256))
registry$latest_completed_month <- published_checkpoint[[1]]$month
registry$checkpoints <- Filter(function(z) z$month<=registry$latest_completed_month,registry$checkpoints)
month<-format(seq(as.Date(paste0(registry$latest_completed_month,"-01")),by="month",length.out=2)[2],"%Y-%m")
previous <- Filter(function(z) identical(z$month,registry$latest_completed_month),registry$checkpoints)
stopifnot(length(previous)==1L,identical(previous[[1]]$status,"verified_archive"),
          identical(published02$status,"complete"),identical(published08$status,"complete"),
          identical(published08$source_run_id,previous[[1]]$post_chasing_w08_source_run_id),
          identical(published08$metrics$final_canonical_sha256,previous[[1]]$post_chasing_w08_sha256))
root<-tempfile("monthly-simulation-");dir.create(root)
local({
 old<-getwd();on.exit({setwd(old);unlink(root,recursive=TRUE)},add=TRUE)
 setwd(root)
 put<-function(p,x){dir.create(dirname(p),recursive=TRUE,showWarnings=FALSE);write_json(x,p,auto_unbox=TRUE,pretty=TRUE,null="null")}
 get<-function(p)fromJSON(p,simplifyVector=FALSE)
 hash<-function(p)digest(file=p,algo="sha256",serialize=FALSE)
 reject<-function(x)stopifnot(inherits(tryCatch(force(x),error=identity),"error"))
 call<-function(script,args,ok=TRUE){
  out<-suppressWarnings(system2("Rscript",c(shQuote(file.path(repo,"scripts/workflow08b",script)),shQuote(args)),stdout=TRUE,stderr=TRUE))
  rc<-attr(out,"status");if(is.null(rc))rc<-0L
  if((rc==0L)!=ok)stop(paste(out,collapse="\n"))
 }
 sha<-function(x)digest(x,algo="sha256",serialize=FALSE)
 put("registry.json",registry)
 call("resolve_previous_checkpoint.R",c("registry.json",month,"previous.json"))
 stopifnot(get("previous.json")$previous_month==registry$latest_completed_month)
 baseline<-list()
 for(stage in c("W01","W02","W04","W05","W06","W07","W08")){
  sum<-fromJSON(file.path(repo,"docs/reporting/workflow_09/data/workflow_inputs",paste0(tolower(stage),"_summary.json")))
  key<-paste0("workflow",substring(stage,2),"_pointer")
  baseline[[key]]<-sum$pointer_path
 }
 baseline$lean_pointer<-paste0("docs/compaction/zenodo/run-",published02$source_run_id,".json")
 for(p in baseline){dir.create(dirname(p),recursive=TRUE,showWarnings=FALSE);stopifnot(file.copy(file.path(repo,p),p))}
 for(scenario in c("supplemental","no_candidates")){
  id<-paste0("w00-run-fixture-",scenario)
  sp<-"docs/current_run/current_run_status.json"
  marker<-paste0("docs/workflow08b/routing/",id,".json")
  st<-list(branch="workflow01-final-architecture",update_id=id,search=list(search_date=paste0(month,"-19")),baseline=baseline,workflow_runs=list(),progress=list(completed_through=0L))
  put(sp,st);stopifnot(identical(resolve_processing_baseline(),baseline))
  # Simulate completed scientific outputs at W00-W08 with immutable fixture pointers.
  for(i in 0:8){
   stage<-sprintf("W%02d",i);run<-as.character(900000+i)
   st$workflow_runs[[stage]]<-run;st$progress$completed_through<-i+1L
   st$progress[[stage]]<-list(status="complete")
   if(i%in%c(2,4,5,6,7,8)){
    dir<-if(i==2)"compaction" else tolower(paste0("workflow",sprintf("%02d",i)))
    p<-sprintf("docs/%s/zenodo/run-%s.json",dir,run)
    put(p,list(status="published",source_github_run_id=run))
    put(sprintf("docs/reporting/workflow_09_inputs/current/%s_summary.json",tolower(stage)),list(update_id=id,status="complete",source_run_id=run,pointer_path=p,pointer_sha256=hash(p)))
   }
   put(sp,st)
  }
  original<-list(update_id=id,update_month=month,w08_run_id="900008",w01_run_id="900001",w08_canonical_sha256=sha(paste0(id,"original")))
  release<-original
  put("release.json",original)
  route<-function(g,expected){call("route_after_w08.R",c("release.json","registry.json",marker,g,"decision.json"));stopifnot(get("decision.json")$transition==expected)}
  event<-function(e,extra=character(),ok=TRUE)call("record_routing_event.R",c(e,"release.json",marker,extra),ok)
  route("original","start_first_citation_generation");event("init");event("init",ok=FALSE)
  route("original","await_existing_citation_generation");event("candidates_started")
  if(scenario=="supplemental"){
   # Hold at human review; no supplemental or publication route yet.
   call("route_after_w08.R",c("release.json","registry.json",marker,"supplemental","decision.json"),FALSE)
   st$workflow_runs$W01<-"910001";put(sp,st)
   pin_processing_baseline(st,get(marker))
   event("supplemental_w01_started","910001")
   b<-resolve_processing_baseline()
   stopifnot(b$workflow04_pointer=="docs/workflow04/zenodo/run-900004.json",b$workflow08_pointer=="docs/workflow08/zenodo/run-900008.json")
   row<-function(id,v,human=NULL,technical=FALSE)list(record_id=id,screening=list(decision="uncertain",votes=as.list(v),human_adjudication=human,technical_failure_present=technical))
   stopifnot(citation_rule_exclude(row("new",c("retain","uncertain","uncertain")),"new"),
    !citation_rule_exclude(row("old",rep("uncertain",3)),"new"),
    !citation_rule_exclude(row("new",rep("uncertain",3),list(decision="retain")),"new"),
    !citation_rule_exclude(row("new",rep("uncertain",3),technical=TRUE),"new"))
   release$w08_run_id<-"910008";release$w01_run_id<-"910001";release$w08_canonical_sha256<-sha(paste0(id,"supplemental"))
   st$workflow_runs$W08<-release$w08_run_id
   put("release.json",release);route("supplemental","publish_final_w09_w10")
  }else{
   event("no_supplemental");route("original","publish_final_w09_w10")
  }
  event("completed");route(if(scenario=="supplemental")"supplemental" else "original","already_published")
  reg<-registry;reg$checkpoints<-c(reg$checkpoints,list(list(month=month,status="verified_archive",post_chasing_w08_source_run_id=release$w08_run_id,post_chasing_w08_sha256=release$w08_canonical_sha256)))
  st$progress$completed_through<-9L
  d<-w09_handoff(st,release,get(marker),reg);stopifnot(d$action=="dispatch")
  stopifnot(w09_handoff(st,release,get(marker),reg,list(list(displayTitle=d$title,status="in_progress")))$action=="await")
  st$progress$completed_through<-10L;st$progress$W09<-list(status="complete");st$workflow_runs$W09<-"920009"
  p<-list(status="published",source_github_run_id=release$w08_run_id,final_canonical_jsonl_sha256=release$w08_canonical_sha256)
  q<-list(source_run_id=release$w08_run_id,metrics=list(final_canonical_sha256=release$w08_canonical_sha256))
  stopifnot(w09_handoff(st,release,get(marker),reg)$action=="complete")
  d<-w10_handoff(st,release,p,q);stopifnot(d$action=="dispatch")
  stopifnot(w10_handoff(st,release,p,q,list(list(displayTitle=d$title,status="completed",conclusion="failure")))$action=="dispatch")
  st$progress$completed_through<-11L;st$progress$W10<-list(status="complete")
  stopifnot(w10_handoff(st,release,p,q)$action=="complete")
  cat("PASS: integrated monthly orchestration scenario",scenario,month,"\n")
 }
})
cat("PASS: synthetic scientific stage outputs; real baseline, routing, policy and publication guards; no external writes\n")
