// Browser-compatible checks for the shared live/saved/export timeline path.
export function runEventTimelineChecks({investigationTimeline,sameOccurrence,renderInvestigation,investigationDocument}){
  const checks=[];
  const check=(name,passed)=>{if(!passed)throw Error('FAILED: '+name);checks.push({name,passed:true});};
  for(const log of ['Application','System']){
    const anchor={server:'COMPUTER',log,recordId:36451,eventId:1022,provider:'.NET Runtime',key:'legacy-anchor',timestamp:'2026-12-05T01:46:12Z',severity:'Error',message:'Selected evidence'};
    const before={...anchor,key:'before',recordId:36450,timestamp:'2026-12-05T01:42:15Z'};
    const after={...anchor,key:'after',recordId:36452,timestamp:'2026-12-05T01:48:06Z'};
    const otherLog={...anchor,key:'other-log',log:log==='System'?'Application':'System'};
    const otherComputer={...anchor,key:'other-computer',server:'OTHER'};
    const duplicate={...anchor,key:'different-provider-key',provider:'Renamed provider',server:'computer',log:log.toLowerCase(),recordId:'36451'};
    const events=[after,duplicate,before,anchor,otherLog,otherComputer,after];
    const timeline=investigationTimeline(events,anchor);
    check(log+': deduplicates occurrence independently of provider/key',timeline.length===5&&timeline.filter(e=>sameOccurrence(e,anchor)).length===1);
    check(log+': same Event ID, other logs and computers stay separate',timeline.includes(before)&&timeline.includes(after)&&timeline.includes(otherLog)&&timeline.includes(otherComputer));
    check(log+': anchor retains original selected evidence',timeline.find(e=>sameOccurrence(e,anchor))===anchor);
    const missing=investigationTimeline([after,before],anchor);
    check(log+': missing capped anchor restored at chronological position',missing.length===3&&missing[0]===before&&missing[1]===anchor&&missing[2]===after);
    const report={Mode:'live',SchemaVersion:'2.0.0',AssessmentId:'test',Target:'COMPUTER',Execution:{actualSource:'COMPUTER'}};
    const inv={id:'test',anchor,window:{start:'2026-12-04T23:46:12Z',end:'2026-12-05T03:46:12Z'},timeline:[after,before],totalMatching:5001,truncated:true,coverage:[{scope:'Selected event occurrence',reason:'Earlier evidence retained; follow-up omitted record.'}],searches:[{node:'COMPUTER',log,status:'Not Assessed',error:'Access denied'}],collectedAt:'2026-12-05T02:00:00Z',interpretation:'Timing does not establish cause.'};
    const original=JSON.stringify(inv);
    for(const [format,html] of [['saved',renderInvestigation(report,inv)],['HTML export',investigationDocument(report,inv)]]){
      const body=html.split('Timeline · oldest first')[1];
      check(log+': '+format+' highlights summary and timeline once each',(html.match(/class="report-timeline selected-event"/g)??[]).length===2&&(body.match(/Selected occurrence/g)??[]).length===1);
      check(log+': '+format+' retains chronological neighbors',body.indexOf('Record 36450')<body.indexOf('Record 36451')&&body.indexOf('Record 36451')<body.indexOf('Record 36452'));
      check(log+': '+format+' retains gaps and truncation',html.includes('incomplete')&&html.includes('Access denied')&&html.includes('Earlier evidence retained'));
    }
    check(log+': rendering preserves stored evidence',JSON.stringify(inv)===original);
  }
  check('Missing identities do not match unrelated events',!sameOccurrence({},{}));
  return checks;
}
