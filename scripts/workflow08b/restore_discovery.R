#!/usr/bin/env Rscript
# Restore restricted W08b Zenodo checkpoint, verify SHA-256, derive a private
# retry input from its own seed ledger. No W01 reconstruction needed.
suppressPackageStartupMessages({library(jsonlite);library(httr2);library(digest)})
`%||%`<-function(x,y)if(is.null(x))y else x
# Retry only transient GET failures. Never reuse partial archive bytes.
checkpoint_get <- function(req, path=NULL, perform=httr2::req_perform, pause=Sys.sleep) {
  req <- httr2::req_error(req, is_error=function(resp) FALSE)
  for (attempt in 1:5) {
    if (!is.null(path) && file.exists(path) && unlink(path)!=0L)
      stop("Cannot clear incomplete checkpoint download")
    response <- tryCatch(perform(req, path=path),
                         httr2_failure=function(e) NULL,
                         curl_error=function(e) NULL)
    status <- if (is.null(response)) 0L else httr2::resp_status(response)
    if (status==200L) return(response)
    reason <- if (status==0L) "connection failure" else paste("HTTP",status)
    if (attempt==5L || !status %in% c(0,408,429,500,502,503,504))
      stop("Zenodo checkpoint request failed after ",attempt," attempt(s): ",reason)
    delay <- 5 * 2^(attempt-1)
    if (!is.null(response)) {
      retry <- suppressWarnings(as.numeric(httr2::resp_header(response,"retry-after")))
      if (length(retry)==1L && is.finite(retry)) delay <- max(delay,retry)
    }
    message("Zenodo checkpoint ",reason,", retrying in ",delay," seconds")
    pause(delay)
  }
}
a<-commandArgs(trailingOnly=TRUE)
if(length(a)!=2L)stop("Usage: restore_discovery.R <zenodo-record-id> <output-dir>")
record<-a[[1]];out<-a[[2]]
if(!grepl("^[0-9]+$",record))stop("Invalid immutable checkpoint record")
if(dir.exists(out)&&length(list.files(out,all.files=TRUE,no..=TRUE)))stop("Refusing to overwrite checkpoint directory")
dir.create(out,recursive=TRUE,showWarnings=FALSE)
token<-Sys.getenv("ZENODO_ACCESS_TOKEN","");if(!nzchar(token))stop("Missing ZENODO_ACCESS_TOKEN")
api<-paste0("https://zenodo.org/api/deposit/depositions/",record)
response<-request(api)|>req_headers(Authorization=paste("Bearer",token))|>req_timeout(90)|>checkpoint_get()
dep<-resp_body_json(response,simplifyVector=FALSE)
expected<-tolower(Sys.getenv("W08B_EXPECTED_ARCHIVE_SHA",""))
draft<-!isTRUE(dep$submitted)
if(draft){
 if(!identical(Sys.getenv("W08B_ALLOW_DRAFT_RESTORE"),"1")||
    !grepl("^[a-f0-9]{64}$",expected)||
    !identical(dep$metadata$access_right,"restricted"))
   stop("Draft restoration requires explicit authorisation and exact checkpoint SHA256")
}
files<-Filter(function(x)grepl("^w08b-discovery-run-.*[.]tar[.]gz$",as.character(x$filename)),dep$files)
if(draft)files<-Filter(function(x)endsWith(as.character(x$filename),paste0("-",expected,".tar.gz")),files)
if(length(files)!=1L)stop("Expected one W08b checkpoint tarball")
fn<-as.character(files[[1]]$filename)
archive<-tempfile(fileext=".tar.gz")
url<-paste0(sub("/$","",as.character(dep$links$bucket)),"/",URLencode(fn,reserved=TRUE))
res<-request(url)|>req_headers(Authorization=paste("Bearer",token))|>req_timeout(1800)|>
 checkpoint_get(path=archive)
if(resp_status(res)!=200L)stop("Checkpoint download HTTP ",resp_status(res))
actual<-tolower(digest(file=archive,algo="sha256",serialize=FALSE))
if(nzchar(expected)&&(!grepl("^[a-f0-9]{64}$",expected)||!identical(actual,expected)))stop("Continuation archive SHA256 does not match published receipt")
checksum<-tolower(as.character(files[[1]]$checksum %||% files[[1]]$checksum_md5 %||% ""))
if(nzchar(checksum)&&grepl("^[a-f0-9]{32}$",checksum))checksum<-paste0("md5:",checksum)
if(!nzchar(checksum)){
  # Legacy depositions can omit file checksums in their list representation.
  # Cross-check with the API file detail, then fail closed if still absent.
  detail<-files[[1]]$links$self %||% ""
  if(nzchar(as.character(detail))){
    rr<-request(as.character(detail)) |> req_headers(Authorization=paste("Bearer",token)) |>
      req_timeout(60) |> checkpoint_get()
    dd<-resp_body_json(rr,simplifyVector=FALSE)
    checksum<-tolower(as.character(dd$checksum %||% dd$checksum_md5 %||% ""))
    if(grepl("^[a-f0-9]{32}$",checksum))checksum<-paste0("md5:",checksum)
  }
}
if(!grepl("^md5:[a-f0-9]{32}$",checksum))stop("Published Zenodo archive MD5 checksum missing")
if(!identical(tolower(digest(file=archive,algo="md5",serialize=FALSE)),sub("^md5:","",checksum)))stop("Published Zenodo checkpoint integrity mismatch")
members<-utils::untar(archive,list=TRUE)
if(!length(members)||any(grepl("^/|(^|/)\\.\\.(/|$)",members)))stop("Unsafe archive member paths")
utils::untar(archive,exdir=out)
ledger<-file.path(out,"lens_seed_status.jsonl")
if(!file.exists(ledger))stop("Missing seed journal")
entries<-lapply(readLines(ledger,warn=FALSE),function(z)fromJSON(z,simplifyVector=FALSE))
current<-list()
for(x in entries)current[[as.character(x$record_id)]]<-x
if(!length(current))stop("Checkpoint contains no seed records")
rows<-lapply(current,function(x)data.frame(record_id=x$record_id,
 lens_id=x$lens_id,doi="",preferred_route="lens",
 identifier_conflict=FALSE,stringsAsFactors=FALSE))
d<-do.call(rbind,rows);d<-d[order(d$record_id),,drop=FALSE]
write.csv(d,file.path(out,"checkpoint_seed_crosswalk.csv"),row.names=FALSE,quote=TRUE)
cat("PASS: recovered checksum-verified Zenodo checkpoint ",record,"; completed=",
 sum(vapply(current,function(x)identical(x$status,"complete"),logical(1))),
 "; incomplete=",sum(vapply(current,function(x)!identical(x$status,"complete"),logical(1))),"\n",sep="")
