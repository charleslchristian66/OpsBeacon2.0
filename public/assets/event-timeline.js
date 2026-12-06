// An occurrence belongs to a computer and log record, independent of provider or Event ID.
export function occurrenceIdentity(event){
  if(event?.server!=null&&event?.log!=null&&event?.recordId!=null){
    return JSON.stringify([String(event.server).toLowerCase(),String(event.log).toLowerCase(),String(event.recordId)]);
  }
  return event?.key;
}
export function sameOccurrence(a,b){
  const identity=occurrenceIdentity(a);
  return identity!=null&&identity===occurrenceIdentity(b);
}
export function investigationTimeline(events,anchor){
  const unique=new Map();
  for(const event of events??[]){unique.set(occurrenceIdentity(event)??event,event);}
  // Keep the evidence already selected even if a capped query or log rollover omits it.
  if(anchor)unique.set(occurrenceIdentity(anchor)??anchor,anchor);
  return [...unique.values()].sort((a,b)=>Date.parse(a.timestamp)-Date.parse(b.timestamp)||String(occurrenceIdentity(a)).localeCompare(String(occurrenceIdentity(b))));
}
