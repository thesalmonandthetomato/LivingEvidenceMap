const window=self;let D;let loaded=false;
function booleanSearchEngine(query){
  const index=window.LIVING_EVIDENCE_MAP_ABSTRACT_INDEX;
  if(!index||!Array.isArray(index.record_ids)||index.record_ids.length!==D.records.length)throw Error('The full-abstract index is missing or out of sync with the database.');
  for(let i=0;i<D.records.length;i++)if(String(index.record_ids[i])!==String(D.records[i].record_id))throw Error('Search index and database record order differ.');
  const titleTokens=D.records.map(r=>String(r.title||'').toLocaleLowerCase().match(/[\p{L}\p{N}]+/gu)||[]);
  const all=new Set(index.record_ids.map(String));
  const lex=query.match(/"[^"]*"|\(|\)|\bAND\b|\bOR\b|\bNOT\b|[^\s()"]+/gi)||[];
  if(!lex.length)return all;
  const tokens=[];
  const kind=x=>x==='('?'OPEN':x===')'?'CLOSE':/^(AND|OR|NOT)$/i.test(x)?x.toUpperCase():'TERM';
  for(let i=0;i<lex.length;i++){
    const k=kind(lex[i]), prev=tokens.length?kind(tokens[tokens.length-1]):null;
    if(prev&&(['TERM','CLOSE'].includes(prev))&&(['TERM','OPEN','NOT'].includes(k)))tokens.push('AND');
    tokens.push(lex[i]);
  }
  let pos=0;
  const union=(a,b)=>new Set([...a,...b]),intersect=(a,b)=>new Set([...a].filter(x=>b.has(x))),minus=(a)=>new Set([...all].filter(x=>!a.has(x)));
  const canonical=s=>String(s).toLocaleLowerCase().replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu,'');
  const postings=Object.entries(index.postings||{});
  const matchTerm=(value)=>{
    const quoted=value.startsWith('"')&&value.endsWith('"');
    const terms=(quoted?value.slice(1,-1):value).toLocaleLowerCase().match(/[\p{L}\p{N}]+\*?/gu)||[];
    if(!terms.length)throw Error('Empty search term or phrase.');
    const wildcard=(t,k)=>k.endsWith('*')?t.startsWith(k.slice(0,-1)):t===k;
    const result=new Set();
    const abstractMaps=terms.map(t=>{
      const matches=postings.filter(([word])=>wildcard(canonical(word),t));
      const byRecord=new Map();
      for(const [word,rows] of matches)for(const [num,positions] of Object.entries(rows)){
        const arr=byRecord.get(num)||new Set();
        for(const p of (Array.isArray(positions)?positions:[positions]))arr.add(Number(p));
        byRecord.set(num,arr);
      }
      return byRecord;
    });
    index.record_ids.forEach((id,i)=>{
      const title=titleTokens[i];
      const inTitle=title.some((_,at)=>terms.every((t,j)=>(!quoted || at+j<title.length) && wildcard(title[at+j]||'',t)));
      const hits=abstractMaps[0].get(String(i));
      const inAbstract=hits&&[...hits].some(at=>terms.every((t,j)=>abstractMaps[j].get(String(i))?.has(at+j)));
      if(inTitle||inAbstract)result.add(String(id));
    });
    return result;
  };
  const primary=()=>{
    const x=tokens[pos++];
    if(!x)throw Error('Expected a search term.');
    if(x==='('){const out=or();if(tokens[pos++]!==')')throw Error('Missing closing parenthesis.');return out;}
    if(kind(x)!=='TERM')throw Error('Expected a search term.');
    return matchTerm(x);
  };
  const not=()=>kind(tokens[pos]||'')==='NOT'?(pos++,minus(not())):primary();
  const and=()=>{let v=not();while(kind(tokens[pos]||'')==='AND'){pos++;v=intersect(v,not());}return v;};
  const or=()=>{let v=and();while(kind(tokens[pos]||'')==='OR'){pos++;v=union(v,and());}return v;};
  const matched=or();
  if(pos!==tokens.length)throw Error('Unexpected search syntax near '+tokens[pos]+'.');
  return matched;
}

self.onmessage=e=>{const {id,q,records}=e.data;try{if(!loaded){importScripts('./dashboard-search-index.js');loaded=true;}D={records};self.postMessage({id,ids:[...booleanSearchEngine(q)]});}catch(err){self.postMessage({id,error:String(err.message||err)});}};