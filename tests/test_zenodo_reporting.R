# Offline regression checks for retry policy and local status reporting.
library(httr2)
source("scripts/updater/zenodo_get.R")
local({
  req <- request("https://example.invalid")
  simulate <- function(codes,expected,ok){
    file <- tempfile()
    calls <- 0L
    delays <- numeric()
    mock <- function(req,path) {
      calls <<- calls+1L
      stopifnot(!file.exists(path))
      writeLines("body",path)
      if(codes[calls]==0L)stop(structure(list(message="offline"),class=c("httr2_failure","error","condition")))
      structure(list(status_code=as.integer(codes[calls]),headers=list()),class="httr2_response")
    }
    result <- try(zenodo_get(req,file,mock,function(x)delays<<-c(delays,x)),silent=TRUE)
    stopifnot(identical(delays,expected),calls==length(codes),inherits(result,"try-error")!=ok)
    unlink(file)
  }
  simulate(c(0,504,503,429,200),c(5,10,20,40),TRUE)
  simulate(rep(504,5),c(5,10,20,40),FALSE)
  simulate(403,numeric(),FALSE)
  simulate(404,numeric(),FALSE)
  cat("PASS: retry limits, transient errors, permanent errors, partial downloads\n")
})
