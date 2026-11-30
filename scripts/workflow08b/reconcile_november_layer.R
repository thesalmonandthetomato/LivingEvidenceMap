#!/usr/bin/env Rscript
# One-time November recovery. Preserve original November decisions, valid paid
# supplemental results, and live human work. No model or provider API calls.
library(jsonlite)
library(digest)
library(googlesheets4)
source("scripts/workflow08b/w04_citation_policy.R")
sha<-function(p)digest(file=p,algo="sha256",serialize=FALSE)
readj<-function(p)lapply(readLines(p,warn=FALSE,encoding="UTF-8"),fromJSON,simplifyVector=FALSE)
writej<-function(z,p){con<-file(p,"wt",encoding="UTF-8");on.exit(close(con));for(x in z)writeLines(toJSON(x,auto_unbox=TRUE,null="null",na="null",digits=NA),con,useBytes=TRUE)}
rid<-function(z)as.character(z$record_id)
decision<-function(z)as.character(z$screening$decision)
map<-function(z){ids<-vapply(z,rid,character(1));stopifnot(!anyDuplicated(ids),all(nzchar(ids)));setNames(z,ids)}
tabs<-c("queue_w04_resolution_active","decisions_w04_resolution","w04_resolution_abstract_edits")
ss<-Sys.getenv("LEM_GOOGLE_SHEET_ID")
gs4_auth(path=Sys.getenv("LEM_GOOGLE_SERVICE_ACCOUNT_JSON"),cache=FALSE)
snapshot<-function()setNames(lapply(tabs,function(t)read_sheet(ss,sheet=t,col_types="c")),tabs)
run<-Sys.getenv("GITHUB_RUN_ID")
stopifnot(grepl("^[0-9]+$",run))
state<-fromJSON("docs/current_run/current_run_status.json",simplifyVector=FALSE)
stopifnot(identical(state$update_id,"w00-run-45130154568"),identical(as.character(state$workflow_runs$W04),"46310197791"))
receipt<-fromJSON("docs/workflow08b/w04_reductions/46310197791.json")
oldsha<-receipt$reduced_queue_sha256
live<-snapshot()
stopifnot(identical(live,snapshot()))
q<-live[[tabs[1]]];q<-q[order(as.integer(q$case_index)),]
stopifnot(nrow(q)==209L,all(q$queue_sha256==oldsha),
 identical(digest(paste0(paste(q$case_json,collapse="\n"),"\n"),algo="sha256",serialize=FALSE),oldsha))
qmap<-map(lapply(q$case_json,fromJSON,simplifyVector=FALSE))
d<-live[[tabs[2]]];e<-live[[tabs[3]]]
d<-d[which(d$queue_sha256==oldsha),,drop=FALSE];e<-e[which(e$queue_sha256==oldsha),,drop=FALSE]
check_human<-function(x){
 stopifnot(all(x$record_id%in%names(qmap)),all(x$review_case_id==vapply(qmap[x$record_id],function(z)z$review_case_id,character(1))))
}
check_human(d);check_human(e)
stopifnot(all(d$decision%in%c("retain","exclude")))
latest<-function(x,stamp){x<-x[order(x[[stamp]],seq_len(nrow(x)),decreasing=TRUE),,drop=FALSE];x[!duplicated(x$record_id),,drop=FALSE]}
dactive<-latest(d,"resolved_at_utc");eactive<-latest(e,"saved_at_utc")
protected<-union(d$record_id,e$record_id)
oldpath<-"source/final/workflow04_final/workflow04_final_screening_layer.jsonl"
stopifnot(identical(sha(oldpath),receipt$source_layer_sha256))
old<-map(readj(oldpath))
reuse<-map(readj("corrected_prepare/reused_workflow04_layer.jsonl"))
fresh<-readLines("corrected_prepare/screen_queue_record_ids.txt")
stopifnot(!anyDuplicated(c(names(reuse),fresh)),setequal(c(names(reuse),fresh),names(old)))
historic<-read.csv("source/prepared/outputs/workflow04_prepare/screen_queue_manifest.csv",colClasses="character")
expected<-read.csv("corrected_prepare/screen_queue_manifest.csv",colClasses="character")
stopifnot(!anyDuplicated(historic$record_id),!anyDuplicated(expected$record_id),identical(expected$record_id,fresh))
mi<-match(fresh,historic$record_id)
stopifnot(!anyNA(mi),all(expected$screening_input_sha256==historic$screening_input_sha256[mi]))
dir.create("recovery",showWarnings=FALSE)
writej(unname(old[fresh]),"recovery/valid_paid_results.jsonl")
# Use standard merge (with strict citation cohort policy) for the corrected base.
can<-"source/prepared/inputs/current/canonical_lean.jsonl"
w03<-"source/prepared/inputs/current/publication_status.jsonl"
out<-"outputs/workflow04_final"
rc<-system2("Rscript",c("scripts/updater/workflow_04_merge_incremental.R",
 "--canonical",can,"--workflow03-status",w03,
 "--reused-layer","corrected_prepare/reused_workflow04_layer.jsonl",
 "--new-consensus","recovery/valid_paid_results.jsonl",
 "--prepare-manifest","corrected_prepare/prepare_manifest.json",
 "--citation-policy","true","--output-dir",out))
stopifnot(rc==0L)
layerpath<-file.path(out,"workflow04_final_screening_layer.jsonl")
layer<-map(readj(layerpath))
# Human work on a reusable record must survive. Keep that record in the
# resolution contract, with its original authoritative decision embedded;
# migrate the actual human decision (never fabricate one for edit-only cases).
exception<-intersect(protected,names(reuse))
conflicts<-intersect(exception,dactive$record_id)
conflicts<-conflicts[vapply(conflicts,function(id)decision(reuse[[id]])!=dactive$decision[match(id,dactive$record_id)],logical(1))]
for(id in exception){
 z<-old[[id]]
 stopifnot(identical(decision(z),"uncertain"))
 z$screening$november_reconciliation<-list(authoritative_original_screening=reuse[[id]]$screening,
 reason="preserve_human_work_on_redundantly_screened_record",human_decision_conflict=id%in%conflicts)
 layer[[id]]<-z
}
ids<-names(layer)
dec<-vapply(layer,decision,character(1))
stopifnot(all(dec%in%c("retain","exclude","uncertain")),setequal(ids,names(old)))
uncertain<-ids[dec=="uncertain"]
stopifnot(all(protected%in%uncertain))
writej(unname(layer),layerpath)
reviewpath<-file.path(out,"workflow04_human_review_queue.jsonl")
writej(unname(layer[uncertain]),reviewpath)
inc<-ids[dec=="retain"];exc<-ids[dec=="exclude"]
ip<-file.path(out,"workflow04_included_record_ids.txt");ep<-file.path(out,"workflow04_excluded_record_ids.txt")
writeLines(inc,ip,useBytes=TRUE);writeLines(exc,ep,useBytes=TRUE)
# Rebuild included canonical from the same complete input objects.
canonical<-readj(can)
cids<-vapply(canonical,function(z)as.character(z$identity$record_id),character(1))
stopifnot(!anyDuplicated(cids),all(ids%in%cids))
writej(canonical[match(inc,cids)],file.path(out,"workflow04_included_canonical.jsonl"))
sp<-file.path(out,"summary.json");s<-fromJSON(sp,simplifyVector=FALSE)
s$status<-"HUMAN_REVIEW_REQUIRED";s$final_retain<-length(inc);s$final_exclude<-length(exc);s$unresolved<-length(uncertain)
s$inclusion_rate<-length(inc)/length(ids)
s$complete_layer_sha256<-sha(layerpath);s$included_record_ids_sha256<-sha(ip);s$excluded_record_ids_sha256<-sha(ep)
s$reconciliation<-list(original_november_w04="45968696491",supplemental_paid_run="46310197791",redundantly_screened=length(setdiff(historic$record_id,fresh)),human_protected_reuse=length(exception),human_conflicts=length(conflicts),additional_paid_screening=0L)
write_json(s,sp,auto_unbox=TRUE,pretty=TRUE,null="null")
stopifnot(length(inc)+length(exc)+length(uncertain)==length(ids),length(uncertain)>0L)
file.copy("source/prepared/outputs/workflow04_prepare/prompt_provenance.json",file.path(out,"prompt_provenance.json"),overwrite=TRUE)
rc<-system2("Rscript",c("scripts/updater/workflow_04_build_resolution_queue.R","--canonical",can,"--human-review",reviewpath,"--output-dir","outputs/workflow04_resolution","--source-run-id",run))
stopifnot(rc==0L)
manifest<-fromJSON("outputs/workflow04_resolution/workflow04_resolution_queue_manifest.json")
newsha<-manifest$queue_sha256
newbatch<-paste0("w04-resolution-",run,"-",substr(newsha,1,12))
stopifnot(newsha!=oldsha,manifest$records==length(uncertain))
# Migrate complete existing human histories to the new queue identity. New
# row IDs are deterministic; old rows and old batch are left intact.
migrate<-function(x,idcol,supcol=NULL){
 if(!nrow(x))return(x)
 oldids<-x[[idcol]]
 stopifnot(!anyNA(oldids),!anyDuplicated(oldids),all(nzchar(oldids)))
 newids<-vapply(oldids,function(id)paste0("w08b-recovery-",digest(paste(newsha,id,sep=":"),algo="sha256",serialize=FALSE)),character(1))
 if(!is.null(supcol)&&supcol%in%names(x)){
   m<-match(x[[supcol]],oldids);x[[supcol]][!is.na(m)]<-newids[m[!is.na(m)]]
 }
 x[[idcol]]<-newids;x$queue_sha256<-newsha
 if("batch_id"%in%names(x))x$batch_id<-newbatch
 x
}
migration<-list(decisions=migrate(d,"decision_id","supersedes_decision_id"),edits=migrate(e,"edit_id","supersedes_edit_id"))
saveRDS(list(live=live,migration=migration,oldsha=oldsha,newsha=newsha,newbatch=newbatch),"recovery/transition.rds")
audit<-list(status="PASS",source_run_id=run,queue_sha256=newsha,eligible=length(ids),reused=length(reuse),legitimate_paid_results=length(fresh),redundant_paid_records=length(setdiff(historic$record_id,fresh)),retained=length(inc),excluded=length(exc),unresolved=length(uncertain),saved_decisions=length(unique(d$record_id)),saved_edits=length(unique(e$record_id)),outstanding=length(setdiff(uncertain,dactive$record_id)),human_protected_reuse=length(exception),human_conflicts=length(conflicts),conflict_record_ids=as.list(conflicts),additional_paid_calls=0L,transition_sha256=sha("recovery/transition.rds"))
write_json(audit,"recovery/receipt.json",auto_unbox=TRUE,pretty=TRUE)
cat(toJSON(audit,auto_unbox=TRUE,pretty=TRUE),"\n")
