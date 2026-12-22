# Offline synthetic regression; no provider calls or production data.
library(jsonlite)
library(data.table)
root<-tempfile("w08b-text-test-");dir.create(root);on.exit(unlink(root,recursive=TRUE),add=TRUE)
long<-paste(rep("This investigation measured growth and survival in salmon populations under experimental conditions with repeated sampling and independent observations",5),collapse=" ")
boiler<-paste("HAL is a multi-disciplinary open access archive for the deposit and dissemination of scientific research documents, whether they are published or not.",long)
short<-"This brief abstract should not match any publication solely on the basis of this short text."
make<-function(id,title,ab,doi="")list(identity=list(lens_id=id),canonical=list(title=title,abstract=ab,doi=doi,year=2020L))
history<-function(id,title,ab,doi="")list(identity=list(record_id=id),canonical=list(title=title,abstract=ab,doi=doi,year=2020L),manifestations=list())
l<-list(make("a","Atlantic <i>salmon</i> &amp; trout",""),make("b","Independent study A",boiler),make("c","Independent study C",short),make("d","Independent study D",long),make("e","Full-width ＳＡＬＭＯＮ — growth",""),make("f","Unchanged DOI rule","", "10.1234/test"),make("g","Independent study G",long))
h<-list(history("h1","Atlantic salmon & trout",""),history("h2","Independent study B",boiler),history("h3","Independent study E",short),history("h4","Independent study F",long),history("h5","Full-width SALMON - growth",""),history("h6","Different DOI title","", "10.1234/test"))
write_jsonl<-function(z,p)writeLines(vapply(z,function(v)as.character(toJSON(v,auto_unbox=TRUE)),character(1)),p)
paths<-file.path(root,c("lens.jsonl","oa.jsonl","hist.jsonl","lens.csv","oa.csv","out"))
write_jsonl(l,paths[1]);file.create(paths[2]);write_jsonl(h,paths[3])
fwrite(data.table(provider="lens",related_provider_id=letters[1:7],seed_record_id="s",direction="forward"),paths[4])
fwrite(data.table(provider=character(),related_provider_id=character(),seed_record_id=character(),direction=character()),paths[5])
status<-system2("Rscript",c("scripts/workflow08b/deduplicate_citations.R",shQuote(paths)))
stopifnot(status==0L)
x<-fread(file.path(paths[6],"identity_crosswalk.csv"))
stopifnot(x[provider_id=="a",matched_w01_ids]=="h1",x[provider_id=="e",matched_w01_ids]=="h5",x[provider_id=="f",matched_w01_ids]=="h6",
 all(x[provider_id%in%c("b","c","d","g"),status]=="new_candidate"),uniqueN(x[provider_id%in%c("b","c","d","g"),cluster])==4L)
cat("PASS: HTML/entity and Unicode equivalence, short abstracts, boilerplate, incompatible shared abstracts, unchanged DOI matching\n")

# Check both input block boundaries, late historical IDs and payload alignment.
extra<-lapply(1:501,function(i)make(paste0("x",i),paste("Extra title",i),""))
late<-history("late","Unrelated historical title","")
late$manifestations<-list(list(source="lens",source_record_id="x501"))
write_jsonl(c(l,extra),paths[1])
write_jsonl(c(h,rep(list(history("unused","","")),300),list(late)),paths[3])
stopifnot(system2("Rscript",c("scripts/workflow08b/deduplicate_citations.R",shQuote(paths)))==0L)
y<-fread(file.path(paths[6],"identity_crosswalk.csv"))
out<-readLines(file.path(paths[6],"new_representative_records.jsonl"))
ids<-vapply(out,function(line)fromJSON(line)$identity$lens_id,character(1),USE.NAMES=FALSE)
stopifnot(nrow(y)==508L,y[provider_id=="x501",matched_w01_ids]=="late",
          identical(ids,y[status=="new_candidate",provider_id]),
          fromJSON(file.path(paths[6],"summary.json"))$historical_w01_records==307)
cat("PASS: W08b multi-block history, provider identities and representative payloads\n")
