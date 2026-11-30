#!/usr/bin/env Rscript
library(jsonlite)
library(digest)
library(googlesheets4)
source("scripts/workflow08b/w04_citation_policy.R")
sha<-function(p)digest(file=p,algo="sha256",serialize=FALSE)
readj<-function(p)lapply(readLines(p,warn=FALSE,encoding="UTF-8"),fromJSON,simplifyVector=FALSE)
writej<-function(z,p){con<-file(p,"wt",encoding="UTF-8");on.exit(close(con));for(x in z)writeLines(toJSON(x,auto_unbox=TRUE,null="null",na="null",digits=NA),con,useBytes=TRUE)}
rid<-function(z)as.character(z$record_id)
decision<-function(z)as.character(z$screening$decision)
run<-Sys.getenv("GITHUB_RUN_ID")
stopifnot(grepl("^[0-9]+$",run))
s<-fromJSON("docs/current_run/current_run_status.json",simplifyVector=FALSE)
stopifnot(s$update_id=="w00-run-45130154568",s$workflow_runs$W04=="46412821213",s$progress$current_stage=="W04")
ss<-Sys.getenv("LEM_GOOGLE_SHEET_ID")
gs4_auth(path=Sys.getenv("LEM_GOOGLE_SERVICE_ACCOUNT_JSON"),cache=FALSE)
tabs<-c("queue_w04_resolution_active","decisions_w04_resolution","w04_resolution_abstract_edits")
snapshot<-function()setNames(lapply(tabs,function(tab)read_sheet(ss,sheet=tab,col_types="c")),tabs)
live<-snapshot();stopifnot(identical(live,snapshot()))
q<-live[[tabs[1]]];q<-q[order(as.integer(q$case_index)),]
qp<-"outputs/workflow04_resolution/workflow04_resolution_queue.jsonl"
mp<-"outputs/workflow04_resolution/workflow04_resolution_queue_manifest.json"
lp<-"outputs/workflow04_final/workflow04_final_screening_layer.jsonl"
sp<-"outputs/workflow04_final/summary.json"
m<-fromJSON(mp,simplifyVector=FALSE);summary<-fromJSON(sp,simplifyVector=FALSE)
oldsha<-sha(qp)
stopifnot(oldsha=="6c6cb752c747654878322735b14bf08da2db43b86b4f87944317651eb7ee4cbf",m$queue_sha256==oldsha,m$source_run_id=="46412821213",sha(lp)==summary$complete_layer_sha256,nrow(q)==184L,all(q$queue_sha256==oldsha),identical(as.character(q$case_json),readLines(qp,warn=FALSE)))
cases<-readj(qp);qids<-vapply(cases,rid,character(1));stopifnot(!anyDuplicated(qids))
d<-live[[tabs[2]]];e<-live[[tabs[3]]]
d<-d[which(d$queue_sha256==oldsha),,drop=FALSE];e<-e[which(e$queue_sha256==oldsha),,drop=FALSE]
stopifnot(all(d$record_id%in%qids),all(e$record_id%in%qids),all(d$decision%in%c("retain","exclude")))
for(x in list(d,e))stopifnot(all(x$review_case_id==vapply(cases[match(x$record_id,qids)],function(z)z$review_case_id,character(1))))
protected<-union(d$record_id,e$record_id)
layer<-readj(lp);ids<-vapply(layer,rid,character(1));stopifnot(!anyDuplicated(ids))
dec<-vapply(layer,decision,character(1));stopifnot(setequal(ids[dec=="uncertain"],qids))
# Explicit November-only instruction: assess every one of the 184 queue cases.
# Never override a human decision or pending human abstract edit.
ix<-match(qids,ids)
eligible<-vapply(layer[ix],citation_rule_exclude,logical(1),cohort=qids)
auto<-eligible & !qids%in%protected
for(i in ix[auto]){
 layer[[i]]<-citation_rule_apply(layer[[i]])
 layer[[i]]$screening$citation_chasing_rule$scope<-"November 2026 reconciled W08b queue; full-queue one-time review"
}
dec<-vapply(layer,decision,character(1))
stopifnot(all(dec%in%c("retain","exclude","uncertain")),all(protected%in%ids[dec=="uncertain"]))
dir.create("recovery",showWarnings=FALSE)
writej(layer,lp)
writej(layer[dec=="uncertain"],"outputs/workflow04_final/workflow04_human_review_queue.jsonl")
ep<-"outputs/workflow04_final/workflow04_excluded_record_ids.txt"
writeLines(ids[dec=="exclude"],ep,useBytes=TRUE)
stopifnot(setequal(readLines("outputs/workflow04_final/workflow04_included_record_ids.txt"),ids[dec=="retain"]))
summary$final_exclude<-sum(dec=="exclude");summary$unresolved<-sum(dec=="uncertain")
summary$complete_layer_sha256<-sha(lp);summary$excluded_record_ids_sha256<-sha(ep)
summary$citation_chasing_rule_exclusions<-as.integer(if(is.null(summary$citation_chasing_rule_exclusions))0 else summary$citation_chasing_rule_exclusions)+sum(auto)
summary$november_policy_v2<-list(assessed=length(qids),eligible=sum(eligible),auto_excluded=sum(auto),protected=sum(eligible & qids%in%protected))
write_json(summary,sp,auto_unbox=TRUE,pretty=TRUE,null="null")
# Keep the exact original case payload for remaining cases.
writeLines(q$case_json[!auto],qp,useBytes=TRUE)
newsha<-sha(qp);stopifnot(newsha!=oldsha,sum(!auto)>0L)
m$source_run_id<-run;m$records<-sum(!auto);m$queue_sha256<-newsha
m$human_review_sha256<-sha("outputs/workflow04_final/workflow04_human_review_queue.jsonl")
m$generated_at_utc<-format(Sys.time(),tz="UTC",format="%Y-%m-%dT%H:%M:%SZ")
write_json(m,mp,auto_unbox=TRUE,pretty=TRUE,null="null")
batch<-paste0("w04-resolution-",run,"-",substr(newsha,1,12))
migrate<-function(x,key,sup){
 if(!nrow(x))return(x)
 old<-x[[key]];stopifnot(!anyNA(old),!anyDuplicated(old))
 new<-unname(vapply(old,function(id)paste0("w08b-v2-",digest(paste(newsha,id,sep=":"),algo="sha256",serialize=FALSE)),character(1)))
 if(sup%in%names(x)){i<-match(x[[sup]],old);x[[sup]][!is.na(i)]<-new[i[!is.na(i)]]}
 x[[key]]<-new;x$queue_sha256<-newsha
 if("batch_id"%in%names(x))x$batch_id<-batch
 as.data.frame(lapply(x,function(v)unname(as.character(v))),stringsAsFactors=FALSE,check.names=FALSE)
}
migration<-list(decisions=migrate(d,"decision_id","supersedes_decision_id"),edits=migrate(e,"edit_id","supersedes_edit_id"))
saveRDS(list(live=live,migration=migration,oldsha=oldsha,newsha=newsha,newbatch=batch),"recovery/transition.rds")
receipt<-list(status="PASS",source_run_id=run,previous_source_run_id="46412821213",old_queue_sha256=oldsha,queue_sha256=newsha,assessed=184L,rule_matches=sum(eligible),automated_exclusions=sum(auto),protected_rule_matches=sum(eligible & qids%in%protected),saved_decisions=length(unique(d$record_id)),saved_edits=length(unique(e$record_id)),unresolved=sum(!auto),outstanding=length(setdiff(qids[!auto],d$record_id)),additional_paid_calls=0L,transition_sha256=sha("recovery/transition.rds"))
write_json(receipt,"recovery/receipt.json",auto_unbox=TRUE,pretty=TRUE)
cat(toJSON(receipt,auto_unbox=TRUE,pretty=TRUE),"\n")
