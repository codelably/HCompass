// Only normalized test outcomes are retained. Test names, stack text and assertion values never go to the client.
const fs=require('node:fs');
const path=require('node:path');
const {randomUUID}=require('node:crypto');
const {folder,digest}=require('./workstation-files.cjs');
const hex=/^[a-f0-9]{64}$/;
const key=/^\d{13}-[a-f0-9]{64}$/;
const failed=row=>row.kind==='Failure'||row.kind==='Error';
const check=value=>{if(!value)throw Error('Invalid test history');};

function compare(current,base){
  const index=rows=>{
    const map=new Map();
    for(const r of rows)if(r.key)map.set(r.key,map.has(r.key)?null:r);
    return map;
  };
  const before=index(base??[]),after=index(current);
  const totals={fixed:0,regressed:0,persistent:0,added:0,removed:0,uncertain:0};
  const rows=[],fixedIndices=[];
  for(const [i,row] of current.entries()){
    const prev=before.get(row.key);
    let status='baseline';
    if(base){
      if(!row.key || !after.get(row.key) || prev===null)status='uncertain';
      else if(!prev)status='added';
      else if(failed(prev) && row.kind==='Success')status='fixed';
      else if(prev.kind==='Success' && failed(row))status='regressed';
      else if(failed(prev) && failed(row))status='persistent';
      else if(prev.kind==='Ignore' || row.kind==='Ignore')status='uncertain';
      else status='unchanged';
      if(status==='fixed' && fixedIndices.length<8)fixedIndices.push(i+1);
      if(Object.hasOwn(totals,status))totals[status]++;
    }
    if(failed(row))rows.push({index:i+1,kind:row.kind==='Failure'?'assertion':'test',status,site:row.site});
  }
  if(base)for(const prev of base) {
    if(!prev.key || !before.get(prev.key)){if(!after.has(prev.key))totals.uncertain++;}
    else if(!after.has(prev.key))totals.removed++;
  }
  return {totals,rows,fixedIndices};
}

function history(root,plan,head){
  check(hex.test(plan) && /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(head));
  const dir=['.hcompass','workstation','reviews','cases',plan,head].reduce((base,n)=>folder(base,n,true),root);
  function list(){
    return fs.readdirSync(dir).filter(n=>/^\d{13}-[a-f0-9]{64}\.(?:base|change)\.json$/.test(n)).sort().reverse();
  }
  function latestBase(){
    return list().find(n=>n.endsWith('.base.json'))?.slice(0,78)??'';
  }
  function save({cases,change='',base='',ended,phase='',attempt=0}){
    check(Array.isArray(cases) && cases.length && (!change || hex.test(change)) && (!base || key.test(base)));
    const text=JSON.stringify({plan,head,change,base,ended,phase,attempt,nonce:randomUUID(),cases});
    const id=Date.now()+'-'+digest(text);
    const file=path.join(dir,id+(change?'.change':'.base')+'.json');
    const tmp=file+'.tmp';
    fs.writeFileSync(tmp,text,{flag:'wx',mode:0o600});
    fs.renameSync(tmp,file);
    return id;
  }
  function read(name){
    const file=path.join(dir,name);
    const info=fs.lstatSync(file);
    check(info.isFile() && info.nlink===1 && info.size<=64*1024*1024);
    const raw=fs.readFileSync(file,'utf8');
    check(digest(raw)===name.slice(14,78));
    const data=JSON.parse(raw);
    check(data.plan===plan && data.head===head && Array.isArray(data.cases) &&
      (data.change?hex.test(data.change):data.change==='') && (!data.base||key.test(data.base)) &&
      name.endsWith(data.change?'.change.json':'.base.json') && new Date(data.ended).toISOString()===data.ended &&
      ['','test','install','build','integrity','cleanup'].includes(data.phase));
    return data;
  }
  function page(query,files){
    const all=list(),ids=all.map(f=>f.slice(0,78));
    if(!ids.length)return {empty:true};
    const pos=query.run?ids.indexOf(query.run):0;
    check(pos>=0 && Number.isInteger(query.offset) && query.offset>=0);
    const data=read(all[pos]);
    const baseline=data.base && all.includes(data.base+'.base.json')?read(data.base+'.base.json'):undefined;
    const {totals,rows,fixedIndices}=compare(data.cases,baseline?.cases);
    const allowed=new Map(files.map(f=>[digest(f.name),f]));
    const items=rows.slice(query.offset,query.offset+8).map(({index,kind,status,site})=>{
      const item={index,kind,status};
      if(site){
        const [id,sha,line,col]=site.trim().split(' ');
        const file=allowed.get(id);
        if(file && file.sha256===sha && /^[1-9]\d{0,5}$/.test(line) && /^[1-9]\d{0,5}$/.test(col)){
          item.source={name:file.name,line:+line,column:+col};
        }
      }
      return item;
    });
    check(query.offset===0 || items.length);
    return {run:ids[pos],position:pos+1,count:all.length,newer:ids[pos-1],older:ids[pos+1],
      change:data.change,ended:data.ended,phase:data.phase,retried:data.attempt===1,
      base:baseline?data.base:'',baseEnded:baseline?.ended,totals,fixedIndices,passed:data.cases.filter(r=>r.kind==='Success').length,
      skipped:data.cases.filter(r=>r.kind==='Ignore').length,failed:rows.length,offset:query.offset,items};
  }
  return {latestBase,save,page};
}
module.exports={history,compare};
