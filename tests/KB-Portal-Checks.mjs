// Browser-compatible checks; pass the portal's imported kb-lookup.js module.
export async function runKBPortalChecks({normalizeKB,lookupKB,renderKBResult}){
  const checks=[];
  function check(name,passed){if(!passed)throw Error('FAILED: '+name);checks.push({name,passed:true});}
  for(const input of ['KB5132688','5132688',' kb5132688 '])check('Normalize '+input,normalizeKB(input)==='KB5132688');
  for(const input of ['', 'KBabc', 'KB0', '05132688', '5132688x', '99999999999', '5132688\nextra'])check('Reject '+JSON.stringify(input),normalizeKB(input)===null);
  let calls=0,body;
  const collector=async(action,request)=>{calls++;body=request;check('Existing lookup action',action==='kbLookup');return {id:'test-job',result:{status:'Found',normalizedKB:request.kbNumber,source:request.target,coverage:'Collected',inventoryCount:1,matches:[{kbId:request.kbNumber,installedOn:'2026-11-11'}]}};};
  const invalid=await lookupKB('KBabc','LOCAL','local',collector,{});
  check('Invalid input starts no collection',invalid.status==='InvalidInput'&&calls===0&&invalid.coverage==='NotQueried');
  const found=await lookupKB('5132688','AUTHORIZED-SERVER','remote',collector,{});
  check('Selected remote target retained without fallback',body.target==='AUTHORIZED-SERVER'&&body.execution==='remote'&&body.kbNumber==='KB5132688');
  check('Found preserves evidence and job',found.source==='AUTHORIZED-SERVER'&&found.jobId==='test-job'&&found.matches[0].installedOn==='2026-11-11');
  const miss=await lookupKB('9999999999','LOCAL','local',async()=>({result:{status:'NotFound',coverage:'Collected',inventoryCount:0}}),{});
  check('No inventory match is distinct',miss.status==='NotFound'&&miss.coverage==='Collected');
  const failure=await lookupKB('5132688','REMOTE','remote',async()=>{throw Error('Access denied');},{});
  check('Worker or transport error cannot become absence',failure.status==='UnableToVerify'&&failure.coverage==='Unavailable'&&failure.error==='Access denied'&&!failure.source);
  const malformed=await lookupKB('5132688','LOCAL','local',async()=>({result:{}}),{});
  check('Missing result cannot become absence',malformed.status==='UnableToVerify');
  for(const status of ['Found','NotFound','InvalidInput','UnableToVerify']){
    const html=renderKBResult({status,coverage:'Collected',source:'<img src=x onerror=alert(1)>',error:'<script>bad</script>',matches:[{kbId:'KB5132688',description:'<b>untrusted</b>'}]},'<target>');
    check('Escapes all dynamic evidence for '+status,!html.includes('<img')&&!html.includes('<script>')&&!html.includes('<b>untrusted')&&html.includes('&lt;target&gt;'));
  }
  check('Missing date is explicit',renderKBResult({status:'Found',matches:[{kbId:'KB1'}]},'LOCAL').includes('Date unavailable'));
  return checks;
}
if(typeof process!=='undefined'&&process.versions?.node){
  const {readFileSync}=await import('node:fs');
  const source=readFileSync(new URL('../public/assets/kb-lookup.js',import.meta.url),'utf8');
  const module=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
  const checks=await runKBPortalChecks(module);
  console.log(JSON.stringify(checks,null,2));
}
