#!/usr/bin/env Rscript
# Execute the actual workflow shell blocks in disposable local fixtures.
# No production checkout changes, remote GitHub writes or provider calls.
extract_block<-function(path,step){
 x<-readLines(path,warn=FALSE);i<-grep(paste0("      - name: ",step),x,fixed=TRUE)
 stopifnot(length(i)==1L)
 tail<-x[seq.int(i+1L,length(x))]
 j<-grep("^        run: [|]",tail)[1L];stopifnot(!is.na(j))
 z<-tail[seq.int(j+1L,length(tail))]
 stopat<-which(nzchar(trimws(z)) & !grepl("^          ",z))[1L]
 if(!is.na(stopat))z<-z[seq_len(stopat-1L)]
 paste(sub("^          ","",z),collapse="\n")
}
run<-function(cmd,args=character(),ok=TRUE){
 out<-suppressWarnings(system2(cmd,args,stdout=TRUE,stderr=TRUE));status<-attr(out,"status")
 if(is.null(status))status<-0L
 if((status==0L)!=ok)stop(paste(out,collapse="\n"))
 invisible(out)
}
retry<-extract_block(".github/workflows/workflow_07_production.yml","Download and verify zero-topic preparation (retry incomplete transfers)")
registry<-extract_block(".github/workflows/workflow_10_dashboard.yml","Commit internal output registry archive")
root<-tempfile("handoff-recovery-");dir.create(root)
local({
 wd<-getwd();old<-Sys.getenv(c("PATH","GITHUB_RUN_ID","GITHUB_REPOSITORY","GH_TEST_MODE"),unset=NA_character_)
 on.exit({setwd(wd);for(k in names(old))if(is.na(old[[k]]))Sys.unsetenv(k)else do.call(Sys.setenv,setNames(list(old[[k]]),k));unlink(root,recursive=TRUE)},add=TRUE)
 setwd(root);dir.create("bin")
 writeLines(c("#!/bin/bash","set -eu",'n=0; if [ -f attempts ]; then n=$(cat attempts); fi','n=$((n+1)); echo "$n" > attempts','while [ "$#" -gt 0 ]; do if [ "$1" = --dir ]; then dest="$2"; shift; fi; shift; done','mkdir -p "$dest/workflow07_zero_prepare"','if [ "$n" -eq 1 ]; then echo partial > "$dest/partial"; exit 0; fi','if [ "$GH_TEST_MODE" = success ]; then printf "record_id\\nwork-test\\n" > "$dest/workflow07_zero_prepare/zero_topic_rescreen_queue.csv"; fi'),"bin/gh")
 writeLines(c("#!/bin/bash","exit 0"),"bin/sleep")
 Sys.chmod(c("bin/gh","bin/sleep"),"0755")
 Sys.setenv(PATH=paste(file.path(root,"bin"),old[["PATH"]],sep=":"),GITHUB_RUN_ID="123",GITHUB_REPOSITORY="fixture/repo",GH_TEST_MODE="success")
 writeLines(retry,"retry.sh")
 run("bash","retry.sh")
 stopifnot(readLines("attempts")=="2",file.exists("topic/workflow07_zero_prepare/zero_topic_rescreen_queue.csv"),!file.exists("topic/partial"))
 unlink(c("topic","attempts"),recursive=TRUE)
 Sys.setenv(GH_TEST_MODE="fail")
 run("bash","retry.sh",ok=FALSE)
 stopifnot(readLines("attempts")=="4",!file.exists("topic"))
 cat("PASS: actual W07 download block retries incomplete success and fails closed after exhaustion\n")
 # Test the actual W10 registry shell block with a local bare remote, a
 # competing non-status commit, an active status change and untracked output.
 dir.create("git-fixture");setwd("git-fixture")
 run("git",c("init","--bare","remote.git"))
 run("git",c("init","-b","workflow01-final-architecture","work"))
 setwd("work")
 run("git",c("config","user.name","Fixture"));run("git",c("config","user.email","fixture@example.invalid"))
 dir.create("docs/current_run",recursive=TRUE)
 status<-"docs/current_run/current_run_status.json"
 jsonlite::write_json(list(search=list(search_date="2026-12-19"),progress=list(current_stage="W09")),status,auto_unbox=TRUE)
 writeLines("base","base.txt")
 run("git",c("add","."));run("git",c("commit","-m","baseline"))
 run("git",c("remote","add","origin","../remote.git"))
 run("git",c("push","-u","origin","workflow01-final-architecture"))
 run("git",c("clone","--branch","workflow01-final-architecture","../remote.git","../concurrent"))
 setwd("../concurrent")
 run("git",c("config","user.name","Fixture"));run("git",c("config","user.email","fixture@example.invalid"))
 writeLines("other","other.txt");run("git",c("add","other.txt"));run("git",c("commit","-m","concurrent"));run("git",c("push","origin","workflow01-final-architecture"))
 setwd("../work")
 jsonlite::write_json(list(search=list(search_date="2026-12-19"),progress=list(current_stage="W10")),status,auto_unbox=TRUE)
 dir.create("internal/output_registry/archive/2026-12-19",recursive=TRUE)
 writeLines("registry","internal/output_registry/archive/2026-12-19/registry.txt")
 writeLines("generated","dashboard-output.txt")
 script<-file.path(root,"registry.sh");writeLines(registry,script)
 run("bash",shQuote(script))
 remote<-run("git",c("show","origin/workflow01-final-architecture:docs/current_run/current_run_status.json"))
 stopifnot(jsonlite::fromJSON(paste(remote,collapse="\n"))$progress$current_stage=="W10",
   file.exists("dashboard-output.txt"),file.exists("other.txt"))
 # Repeat when registry contents have not changed: start still gets pushed.
 jsonlite::write_json(list(search=list(search_date="2026-12-19"),progress=list(current_stage="W10",run_id="456")),status,auto_unbox=TRUE)
 run("bash",shQuote(script))
 remote<-run("git",c("show","origin/workflow01-final-architecture:docs/current_run/current_run_status.json"))
 stopifnot(jsonlite::fromJSON(paste(remote,collapse="\n"))$progress$run_id=="456",file.exists("dashboard-output.txt"))
 cat("PASS: actual W10 registry block preserves active state and generated outputs across rebase and unchanged registry\n")
})
