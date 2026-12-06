const esc=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export function normalizeKB(input){
  if(typeof input!=='string')return null;
  const match=/^(?:KB)?([1-9][0-9]{0,9})$/i.exec(input.trim());
  return match?'KB'+match[1]:null;
}
export async function lookupKB(input,target,execution,collect,status){
  const normalizedKB=normalizeKB(input);
  if(!normalizedKB)return {status:'InvalidInput',coverage:'NotQueried',error:'Enter a positive KB number of 1 to 10 digits, with or without KB (no leading zeroes).'};
  try{
    const state=await collect('kbLookup',{kbNumber:normalizedKB,target,execution},status);
    const result=state.result;
    if(!['Found','NotFound','InvalidInput','UnableToVerify'].includes(result?.status))throw Error('The lookup returned no recognized result.');
    return {...result,jobId:state.id};
  }catch(error){return {normalizedKB,status:'UnableToVerify',coverage:'Unavailable',error:error.message,coverageNote:'Collection did not establish installed-update evidence. Review the saved job status before retrying.'};}
}
export function renderKBResult(result,target){
  const labels={Found:'Found in installed hotfix inventory',NotFound:'No match in the queried inventory',InvalidInput:'Invalid input',UnableToVerify:'Unable to verify'};
  const matches=Array.isArray(result.matches)?result.matches:[];
  return `<h3>${esc(labels[result.status]??labels.UnableToVerify)}${result.normalizedKB?' · '+esc(result.normalizedKB):''}</h3><p>Selected target: ${esc(target??'Unavailable')}</p>`+
    (result.source?`<p>Evidence source computer: ${esc(result.source)}</p>`:'')+
    `<p>Inventory: ${esc(result.inventorySource??'Get-HotFix / Win32_QuickFixEngineering')} · Coverage: ${esc(result.coverage??'Unavailable')}${result.inventoryCount!=null?' · '+esc(result.inventoryCount)+' records':''}</p>`+
    (result.queriedAtUtc?`<p>Queried at (UTC): ${esc(result.queriedAtUtc)}</p>`:'')+
    matches.map(m=>`<p>${esc(m.kbId)} · ${esc(m.description)} · Installed on: ${esc(m.installedOn??m.installationDateNote??'Date unavailable')}</p>`).join('')+
    (result.error?`<p>${esc(result.error)}</p>`:'')+
    (result.coverageNote?`<p class="muted">${esc(result.coverageNote)}</p>`:'')+
    (result.jobId?`<p>Collection job: ${esc(result.jobId)}</p>`:'');
}
