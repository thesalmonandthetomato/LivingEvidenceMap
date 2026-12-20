# Run from the repository root. No credentials or pair-decision inputs required.
root <- tempfile("canonical_fixture_")
dir.create(root)
prev <- file.path(root,"prev")
delta <- file.path(root,"delta")
dir.create(file.path(prev,"canonical"),recursive=TRUE)
dir.create(delta)
record <- function(id,value) sprintf('{"identity":{"record_id":"%s"},"value":"%s"}',id,value)
writeLines(c(record("A","keep"),record("B","old"),record("C","retire")),
           file.path(prev,"canonical","records.jsonl"))
writeLines(c(record("B","new"),record("D","add")),file.path(delta,"canonical_upserts.jsonl"))
writeLines("C",file.path(delta,"canonical_retired_ids.txt"))
want <- c(record("A","keep"),record("B","new"),record("D","add"))
expected <- file.path(root,"expected")
writeLines(want,expected)
replay <- function(name,hash){
  jsonlite::write_json(list(schema="living-evidence-map-workflow01-delta-v1",
    target=list(canonical_jsonl_sha256=hash)),file.path(delta,"delta_manifest.json"),auto_unbox=TRUE)
  system2("Rscript",c("scripts/updater/workflow_01_replay_delta.R","--canonical-only",
    "--previous-root",prev,"--delta-dir",delta,"--output-root",file.path(root,name)),
    stdout=file.path(root,"stdout"),stderr=file.path(root,"stderr"))
}
stopifnot(replay("good",digest::digest(file=expected,algo="sha256",serialize=FALSE))==0L,
          identical(readLines(file.path(root,"good","canonical","records.jsonl")),want),
          replay("bad",strrep("0",64))!=0L,
          any(grepl("SHA-256 does not match target",readLines(file.path(root,"stderr")))))
unlink(root,recursive=TRUE)
message("PASS: canonical-only merge and rejection of incorrect checksum")
