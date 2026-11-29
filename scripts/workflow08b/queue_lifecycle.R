# W08b queue lifecycle: never replace an unconsumed queue.
queue_identity <- function(q) {
  stopifnot(nrow(q)>0L,all(c("batch_id","queue_sha256","case_index","review_case_id","case_json") %in% names(q)),
    !anyNA(q$case_index),!anyDuplicated(q$review_case_id),
    length(unique(q$batch_id))==1L,length(unique(q$queue_sha256))==1L)
  q <- q[order(as.integer(q$case_index)),,drop=FALSE]
  stopifnot(identical(as.integer(q$case_index),seq_len(nrow(q))))
  sha <- digest::digest(paste0(paste(q$case_json,collapse="\n"),"\n"),algo="sha256",serialize=FALSE)
  stopifnot(identical(as.character(q$queue_sha256[[1]]),sha))
  list(batch=as.character(q$batch_id[[1]]),sha=sha)
}
queue_receipt <- function(id) file.path("docs/workflow08b/resolved_queues",paste0(id$sha,".json"))
queue_consumed <- function(id) {
  p <- queue_receipt(id)
  if(!file.exists(p)) return(FALSE)
  z <- jsonlite::fromJSON(p)
  stopifnot(identical(z$queue_sha256,id$sha),identical(z$batch_id,id$batch),
    identical(z$status,"resolved"),grepl("^[0-9]+$",z$w01_run_id),grepl("^[0-9]+$",z$review_zenodo_id))
  w <- jsonlite::fromJSON(file.path("docs/deduplication/zenodo",paste0("run-",z$w01_run_id,".json")))
  stopifnot(w$status=="published",as.character(w$github_run_id)==z$w01_run_id,
    identical(w$canonical_jsonl_sha256,z$canonical_sha256))
  TRUE
}
queue_event <- function(ss,id,status,archive="",run="",output="") {
  tab <- "workflow_batch_status"
  cols <- c("event_id","stage","batch_id","queue_sha256","status","event_at_utc","workflow_run_id","source_run_id","output_sha256","message")
  event <- paste0("w08b-",substr(digest::digest(paste(id$sha,status,sep="|"),algo="sha256",serialize=FALSE),1,32))
  if(!tab %in% googlesheets4::sheet_names(ss)) {
    googlesheets4::sheet_write(as.data.frame(setNames(rep(list(character()),length(cols)),cols)),ss=ss,sheet=tab)
  }
  x <- googlesheets4::read_sheet(ss,sheet=tab,col_types="c")
  stopifnot(all(cols %in% names(x)))
  if(event %in% x$event_id) return(invisible(TRUE))
  row <- data.frame(event_id=event,stage="08b",batch_id=id$batch,queue_sha256=id$sha,status=status,
    event_at_utc=format(Sys.time(),"%Y-%m-%dT%H:%M:%SZ",tz="UTC"),
    workflow_run_id=as.character(run),source_run_id=as.character(archive),
    output_sha256=output,message=paste("W08b",status),stringsAsFactors=FALSE)
  googlesheets4::sheet_append(ss,data=row,sheet=tab)
  stopifnot(event %in% googlesheets4::read_sheet(ss,sheet=tab,col_types="c")$event_id)
}
install_queue <- function(ss,q) {
  id <- queue_identity(q)
  qt <- "queue_w08b_dedup_active"; dt <- "decisions_w08b_dedup"
  if(queue_consumed(id)) stop("Refusing to reactivate a consumed queue")
  if(qt %in% googlesheets4::sheet_names(ss)){
    old <- googlesheets4::read_sheet(ss,sheet=qt,col_types="c")
    if(nrow(old)){
      prior <- queue_identity(old)
      if(!identical(prior,id)){
        if(!queue_consumed(prior)) stop("Different unresolved queue; refusing replacement")
        z <- jsonlite::fromJSON(queue_receipt(prior))
        queue_event(ss,prior,"consumed",z$review_zenodo_id,z$w01_run_id,z$canonical_sha256)
        googlesheets4::sheet_write(q,ss=ss,sheet=qt)
      }
    } else googlesheets4::sheet_write(q,ss=ss,sheet=qt)
  } else googlesheets4::sheet_write(q,ss=ss,sheet=qt)
  if(!dt %in% googlesheets4::sheet_names(ss)){
    blank <- as.data.frame(setNames(rep(list(character()),8),c("decision_id","review_case_id","decision","target_w01_id","rationale","reviewer","decided_at_utc","queue_sha256")))
    googlesheets4::sheet_write(blank,ss=ss,sheet=dt)
  }
  stopifnot(identical(queue_identity(googlesheets4::read_sheet(ss,sheet=qt,col_types="c")),id))
  queue_event(ss,id,"published")
  invisible(id)
}
