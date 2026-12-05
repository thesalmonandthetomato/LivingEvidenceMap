(function build(){
 const fs=require('node:fs'),crypto=require('node:crypto'),vm=require('node:vm'),path=require('node:path');
 const [input,out]=process.argv.slice(2); if(!input||!out||path.resolve(input)===path.resolve(out))throw Error('Usage: node builder.cjs INPUT_DIR OUTPUT_DIR');
 const read=f=>fs.readFileSync(path.join(input,f),'utf8');
 const hash=f=>crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
 const assert=(x,m)=>{if(!x)throw Error(m)};
 const parse=(f,p)=>{let s=read(f).trim();assert(s.startsWith(p)&&s.endsWith(';'),'unexpected wrapper '+f);return JSON.parse(s.slice(p.length,-1))};
 const data=parse('dashboard-data.js','window.LIVING_EVIDENCE_MAP_DASHBOARD_DATA='),idx=parse('dashboard-search-index.js','window.LIVING_EVIDENCE_MAP_ABSTRACT_INDEX=');
 const rows=data.records,n=rows.length;assert(n>0&&n===Number(data.metrics.total_records),'unexpected record count');
 assert(new Set(rows.map(r=>String(r.record_id))).size===n,'duplicate record ID');
 assert(idx.record_ids.length===n&&rows.every((r,i)=>String(r.record_id)===String(idx.record_ids[i])),'search order mismatch');
 assert(rows.every(r=>!Object.hasOwn(r,'abstract')),'unexpected full abstract');
 assert(!fs.existsSync(out),'preview directory already exists');
 fs.mkdirSync(path.join(out,'blocks'),{recursive:true});
 const put=(f,s)=>fs.writeFileSync(path.join(out,f),s);
 const fields=['record_id','title','year','authors','journal','volume','pages','species','countries','iso3','topic_paths','topics'];
 // Keep only fields needed for charts, exact global sort/filter, and title searching.
 const compact=rows.map((r,i)=>Object.fromEntries([...fields.filter(k=>Object.hasOwn(r,k)).map(k=>[k,r[k]]),['_previewRow',i]]));
 assert(compact.length===n&&compact.every((r,i)=>fields.every(k=>JSON.stringify(r[k])===JSON.stringify(rows[i][k]))),'compact metadata parity failed');
 const meta={...data,records:compact};
 put('dashboard-meta.js','window.LIVING_EVIDENCE_MAP_DASHBOARD_DATA='+JSON.stringify(meta)+';');
 for(let i=0;i<n;i+=500){
   const block=rows.slice(i,i+500); const f='blocks/'+Math.floor(i/500)+'.json';put(f,JSON.stringify(block));
   assert(JSON.stringify(JSON.parse(fs.readFileSync(path.join(out,f),'utf8')))===JSON.stringify(block),'block parity failed '+f);
 }
 let html=read('index.html');
 const replace=(a,b)=>{assert(html.includes(a),'missing HTML marker '+a.slice(0,90));html=html.replace(a,b)};
 replace('<script src="./dashboard-data.js"></script><script src="./dashboard-search-index.js"></script>','<script src="./dashboard-meta.js"></script>');
 // Preserve existing report URLs and analytics in production.
 
 
 
 // Use the original comparison, filter, and row rendering code, but fetch details only for visible records.
 const support=`let previewVisible=false,previewSeq=0,previewSearchSeq=0,previewWorker=null;const previewBlocks=new Map();
 function previewBlock(i){const b=Math.floor(i/500);if(!previewBlocks.has(b)){const p=fetch('./blocks/'+b+'.json').then(r=>{if(!r.ok)throw Error('HTTP '+r.status);return r.json()}).catch(e=>{previewBlocks.delete(b);throw e});previewBlocks.set(b,p);if(previewBlocks.size>24)previewBlocks.delete(previewBlocks.keys().next().value);}return previewBlocks.get(b);}
 function previewActivate(){previewVisible=true;table();}
 function previewObserve(){if('IntersectionObserver' in window){const obs=new IntersectionObserver(es=>{if(es.some(e=>e.isIntersecting)){obs.disconnect();previewActivate();}},{rootMargin:'600px'});obs.observe(document.getElementById('database'));}else previewActivate();}
 function previewQuery(q){if(!previewWorker)previewWorker=new Worker('./search-worker.js');return new Promise((resolve,reject)=>{const id=++previewSearchSeq;const handler=e=>{if(e.data.id!==id)return;previewWorker.removeEventListener('message',handler);if(e.data.error)reject(Error(e.data.error));else resolve(new Set(e.data.ids));};previewWorker.addEventListener('message',handler);previewWorker.addEventListener('error',reject,{once:true});previewWorker.postMessage({id,q,records:D.records.map(r=>({record_id:r.record_id,title:r.title}))});});}
 `;
 replace('function table(){let a=recordsFor()',support+'async function table(){const seq=++previewSeq;if(!previewVisible){dbCount.textContent="Database loads when you scroll here.";return;}let a=recordsFor()');
 replace('const z=a.slice((state.page-1)*state.size,state.page*state.size);tbody.innerHTML=z.map','const selected=a.slice((state.page-1)*state.size,state.page*state.size);dbCount.textContent="Loading matching records…";prev.disabled=true;next.disabled=true;let z;try{z=await Promise.all(selected.map(async r=>{const block=await previewBlock(r._previewRow);const item=block[r._previewRow%500];if(!item||String(item.record_id)!==String(r.record_id))throw Error("Record mismatch");return item;}));}catch(e){if(seq===previewSeq){tbody.innerHTML="";dbCount.textContent="Unable to load records: "+e.message;}return;}if(seq!==previewSeq)return;tbody.innerHTML=z.map');
 // Activate on chart clicks and filter interaction, as well as near-table scroll.
 replace('function setFilter(x,doJump=true){Object.assign','function setFilter(x,doJump=true){previewVisible=true;previewSearchSeq++;Object.assign');
 replace('window.figureFilter=function(next){state.species','window.figureFilter=function(next){previewVisible=true;previewSearchSeq++;state.species');
 replace('map();heat();tree();table()}','map();heat();tree();table();previewObserve()}');
 // Extract original exact Boolean implementation; worker lazily loads original published search index.
 const begin=html.indexOf('function booleanSearchEngine(query){'),end=html.indexOf('function applyBooleanSearch(){',begin);
 assert(begin>=0&&end>begin,'Boolean markers missing');
 const engine=html.slice(begin,end);
 put('search-worker.js',`const window=self;let D;let loaded=false;\n${engine}\nself.onmessage=e=>{const {id,q,records}=e.data;try{if(!loaded){importScripts('./dashboard-search-index.js');loaded=true;}D={records};self.postMessage({id,ids:[...booleanSearchEngine(q)]});}catch(err){self.postMessage({id,error:String(err.message||err)});}};`);
 // Immutable copy of the already-public index, never load at startup.
 fs.copyFileSync(path.join(input,'dashboard-search-index.js'),path.join(out,'dashboard-search-index.js'));
 replace('function applyBooleanSearch(){','async function applyBooleanSearch(){');
 replace('const hits=q?booleanSearchEngine(q):null;','previewVisible=true;const expected=previewSearchSeq+1;let hits=null;if(q){err.textContent="Loading/searching full abstract index…";hits=await previewQuery(q);if(expected!==previewSearchSeq)return;}else{previewSearchSeq++;}');
 // Populate year control if production code has not done so.
 replace('syncHeatLevels();kpis.innerHTML','[...new Set(D.records.map(r=>Number(r.year)).filter(y=>Number.isInteger(y)&&y>1800))].sort((a,b)=>b-a).forEach(y=>tableYear.add(new Option(String(y),String(y))));tableYear.onchange=()=>setFilter({year:tableYear.value==="__all__"?null:Number(tableYear.value)});syncHeatLevels();kpis.innerHTML');
 // Prevent radial filter path from leaving a pending search active.
 html=html.replace('state.topic=topic;state.page=1;syncControls();table();','previewVisible=true;previewSearchSeq++;state.topic=topic;state.page=1;syncControls();table();');
 put('index.html',html);
 for(const m of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/g)){if(!/\bsrc=/.test(m[1]))new vm.Script(m[2]);}
 new vm.Script(fs.readFileSync(path.join(out,'search-worker.js'),'utf8'));
 assert(!html.includes('<script src="./dashboard-search-index.js">'),'index eagerly loaded');
 assert(!html.includes('<script src="./dashboard-data.js">'),'data eagerly loaded');
 const metaBytes=fs.statSync(path.join(out,'dashboard-meta.js')).size;
 assert(metaBytes<fs.statSync(path.join(input,'dashboard-data.js')).size,'metadata not smaller');
 const original={};for(const f of ['index.html','dashboard-data.js','dashboard-search-index.js'])original[f]=hash(path.join(input,f));
 assert(original['dashboard-search-index.js']===hash(path.join(out,'dashboard-search-index.js')),'index changed');
 const files=fs.readdirSync(out,{recursive:true,withFileTypes:true}).filter(x=>x.isFile()).map(x=>path.relative(out,path.join(x.parentPath||x.path,x.name))).sort();
 const manifest={schema:'w10-paginated-dashboard-v1',source_commit:process.env.SOURCE_SHA||process.env.GITHUB_SHA||null,source_run:process.env.GITHUB_RUN_ID||null,records:n,block_size:500,blocks:Math.ceil(n/500),startup_metadata_bytes:metaBytes,source_hashes:original,files:files.map(f=>({path:f,bytes:fs.statSync(path.join(out,f)).size,sha256:hash(path.join(out,f))})),validation:'Exact record blocks, matching IDs and search index hash, inline JS syntax.'};
 put('dashboard-manifest.json',JSON.stringify(manifest,null,2));console.log(JSON.stringify({records:n,blocks:manifest.blocks,startup_metadata_bytes:metaBytes}));
})();
