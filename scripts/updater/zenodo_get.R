# GET requests only. Keep authentication, integrity and schema errors fatal.
zenodo_get <- function(req,path=NULL,perform=httr2::req_perform,pause=Sys.sleep){
  req <- httr2::req_error(req,is_error=function(resp) FALSE)
  for(attempt in 1:5){
    if(!is.null(path) && file.exists(path) && unlink(path)!=0L)
      stop("Cannot clear incomplete Zenodo download")
    response <- tryCatch(perform(req,path=path),
      httr2_failure=function(e) NULL,curl_error=function(e) NULL)
    code <- if(is.null(response)) 0L else httr2::resp_status(response)
    if(code>=200L && code<300L) return(response)
    if(attempt==5L || !code %in% c(0L,408L,429L,500L,502L,503L,504L))
      stop(sprintf("Zenodo GET failed after %d attempt(s), HTTP %d (0 = connection failure)",attempt,code),call.=FALSE)
    delay <- 5*2^(attempt-1)
    if(!is.null(response)){
      after <- suppressWarnings(as.numeric(httr2::resp_header(response,"retry-after")))
      if(length(after)==1L && is.finite(after)) delay <- max(delay,after)
    }
    message("Zenodo GET HTTP ",code,". Retrying in ",delay," seconds")
    pause(delay)
  }
}

# An Actions artifact is just a transport. Only use the exact published archive.
verified_handoff <- function(pointer,archive,dest,prefix){
  run <- as.character(pointer$publication_github_run_id)
  sha <- as.character(archive$sha256)
  filename <- as.character(archive$filename)
  if(length(run)!=1L || !grepl("^[0-9]+$",run) ||
     length(sha)!=1L || !grepl("^[a-fA-F0-9]{64}$",sha) ||
     length(filename)!=1L || !grepl("^[A-Za-z0-9_.-]+[.]tar[.]gz$",filename) ||
     !nzchar(Sys.getenv("GH_TOKEN")) || !nzchar(Sys.which("gh"))) return(FALSE)
  tmp <- tempfile("verified-handoff-")
  dir.create(tmp)
  on.exit(unlink(tmp,recursive=TRUE))
  tryCatch({
    status <- system2("gh",c("run","download",run,"--repo","thesalmonandthetomato/LivingEvidenceMap",
        "--name",paste0(prefix,run),"--dir",shQuote(tmp)),timeout=240)
    if(status!=0L) return(FALSE)
    files <- list.files(tmp,recursive=TRUE,full.names=TRUE)
    hit <- files[basename(files)==filename]
    if(length(hit)!=1L || !identical(digest::digest(file=hit,algo="sha256",serialize=FALSE),tolower(sha)))
      return(FALSE)
    if(!file.copy(hit,dest,overwrite=TRUE)) return(FALSE)
    message("PASS: verified GitHub handoff archive ",filename)
    TRUE
  },error=function(e) FALSE)
}
