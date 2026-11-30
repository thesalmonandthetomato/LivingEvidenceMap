# Pin completed same-update stage manifests, not mutable current status pointers.
pin_processing_baseline <- function(status,route){
  stopifnot(identical(status$update_id,route$update_id))
  pointers<-list()
  for(stage in c("W02","W04","W05","W06","W07","W08")){
    m<-jsonlite::fromJSON(sprintf("docs/reporting/workflow_09_inputs/current/%s_summary.json",tolower(stage)),simplifyVector=FALSE)
    stopifnot(identical(m$update_id,route$update_id),identical(m$status,"complete"))
    p<-if(stage=="W02")sprintf("docs/compaction/zenodo/run-%s.json",m$source_run_id) else m$pointer_path
    h<-digest::digest(file=p,algo="sha256",serialize=FALSE)
    if(stage!="W02")stopifnot(identical(h,m$pointer_sha256))
    z<-jsonlite::fromJSON(p,simplifyVector=FALSE)
    stopifnot(identical(z$status,"published"),identical(as.character(z$source_github_run_id),as.character(m$source_run_id)))
    key<-if(stage=="W02")"lean_pointer" else paste0("workflow",substring(stage,2),"_pointer")
    pointers[[key]]<-list(path=p,sha256=h)
  }
  stopifnot(identical(jsonlite::fromJSON(pointers$workflow08_pointer$path)$source_github_run_id,route$original_w08_run_id))
  x<-list(schema="w08b-processing-baseline-v1",update_id=route$update_id,original_w08_run_id=route$original_w08_run_id,original_w01_run_id=route$original_w01_run_id,pointers=pointers)
  p<-sprintf("docs/workflow08b/processing_baselines/%s.json",route$update_id)
  dir.create(dirname(p),recursive=TRUE,showWarnings=FALSE)
  if(file.exists(p))stopifnot(identical(jsonlite::fromJSON(p,simplifyVector=FALSE),x)) else jsonlite::write_json(x,p,auto_unbox=TRUE,pretty=TRUE)
}
