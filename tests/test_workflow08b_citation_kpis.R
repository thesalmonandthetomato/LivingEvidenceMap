# Offline, aggregate-only synthetic provenance fixture.
local({
  library(jsonlite);library(digest)
  script<-normalizePath("scripts/workflow08b/write_citation_kpis.R")
  oldwd<-getwd();td<-tempfile("citation-kpis-");dir.create(td)
  on.exit({setwd(oldwd);unlink(td,recursive=TRUE)},add=TRUE)
  setwd(td)
  j<-function(p,x){dir.create(dirname(p),recursive=TRUE,showWarnings=FALSE);writeLines(toJSON(x,auto_unbox=TRUE,pretty=TRUE,null="null"),p)}
  sha<-function(p)digest(file=p,algo="sha256",serialize=FALSE)
  run<-function(...)system2("Rscript",c(shQuote(script),shQuote(c(...))))
  cmd<-function(...)stopifnot(system2("git",c(...))==0L)
  status<-"docs/current_run/current_run_status.json"
  route<-"docs/workflow08b/routing/test-update.json"
  metrics<-"docs/workflow08b/kpis/test-update.json"
  base<-"docs/reporting/workflow_09_inputs/current"
  p1<-"docs/deduplication/zenodo/run-111.json"
  p2<-"docs/deduplication/zenodo/run-222.json"
  p8<-"docs/workflow08/zenodo/run-444.json"
  dir.create(base,recursive=TRUE)
  membership<-function(ids,id,hash){
    csv<-file.path(base,"w01_source_membership.csv")
    write.csv(data.frame(record_id=ids,intersection_key="lens"),csv,row.names=FALSE)
    j(file.path(base,"w01_source_manifest.json"),list(source_run_id=id,canonical_sha256=hash,w01_source_membership_sha256=sha(csv)))
  }
  j(status,list(update_id="test-update",workflow_runs=list(W01="111",W08="101")))
  j(route,list(update_id="test-update",original_w01_run_id="111",stage="citation_chasing_started"))
  j(p1,list(status="published",github_run_id="111",canonical_records=3L,canonical_jsonl_sha256="old"))
  membership(c("a","b","c"),"111","old")
  j("summary.json",list(new_clusters=2L,ambiguous_clusters=1L))
  cmd("init","-q");cmd("add",".");cmd("-c","user.name=KPI-test","-c","user.email=test@example.invalid","commit","-qm","baseline")
  stopifnot(run("provisional","summary.json","333")==0L)
  z<-fromJSON(metrics);stopifnot(z$new_candidates==2L,z$ambiguous_candidates==1L,is.null(z$included_articles))
  j(status,list(update_id="test-update",workflow_runs=list(W01="222",W08="101")))
  j(route,list(update_id="test-update",original_w01_run_id="111",supplemental_w01_run_id="222",stage="supplemental_w01_started"))
  j(p2,list(status="published",github_run_id="222",canonical_records=6L,canonical_jsonl_sha256="new",delta_canonical_retired_ids=0L))
  j("adapter.json",list(prior_records=3L,updated_records=6L,new_clusters=3L))
  oldenv<-Sys.getenv("W08B_DEDUP_RUN",unset=NA_character_)
  Sys.setenv(W08B_DEDUP_RUN="333")
  on.exit(if(is.na(oldenv))Sys.unsetenv("W08B_DEDUP_RUN") else Sys.setenv(W08B_DEDUP_RUN=oldenv),add=TRUE)
  stopifnot(run("dedup","adapter.json",p1)==0L)
  z<-fromJSON(metrics);stopifnot(z$new_candidates==3L,z$ambiguous_candidates==0L,z$candidate_status=="final",is.null(z$included_articles))
  membership(c("a","b","c","d","e","f"),"222","new")
  write.csv(data.frame(record_id=c("a","e")), "excluded.csv",row.names=FALSE)
  j(status,list(update_id="test-update",workflow_runs=list(W01="222",W08="444")))
  j(p8,list(status="published",source_github_run_id="444",source_canonical_population=6L,canonical_records=4L,excluded_records=2L,
    excluded_records_csv_sha256=sha("excluded.csv"),final_canonical_jsonl_sha256="final"))
  stopifnot(run("included","excluded.csv","444")==0L)
  z<-fromJSON(metrics);stopifnot(z$included_articles==2L,z$new_candidates==3L,z$final_w08_run_id=="444")
  # A change in historical eligibility is not counted as a citation inclusion.
  write.csv(data.frame(record_id=c("a","f")),"excluded.csv",row.names=FALSE)
  stopifnot(run("included","excluded.csv","444")!=0L,fromJSON(metrics)$included_articles==2L)
  cat("PASS: provisional and adjudicated citation candidates, exact new-ID inclusion count, corrupted partition rejected\n")
})
