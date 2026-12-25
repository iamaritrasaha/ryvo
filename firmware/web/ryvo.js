/* --- june_nlu.js --- */
((G)=>{
"use strict";
const DEF=["Light","Fan","Spare 3","Spare 4","Spare 5","Spare 6","Spare 7","Spare 8"],ALL=[0,1,2,3,4,5,6,7];
const MON="January February March April May June July August September October November December".split(" ");
const DAY="Sunday Monday Tuesday Wednesday Thursday Friday Saturday".split(" ");
const ORD="first second third fourth fifth sixth seventh eighth".split(" "),OS="1st 2nd 3rd 4th 5th 6th 7th 8th".split(" "),NW="one two three four five six seven eight".split(" ");
const NUM={};NW.forEach((w,i)=>NUM[w]=NUM[ORD[i]]=NUM[OS[i]]=i+1);
const D={a:1,an:1};"one:1,two:2,three:3,four:4,five:5,six:6,seven:7,eight:8,nine:9,ten:10,eleven:11,twelve:12,fifteen:15,twenty:20,thirty:30,forty:40,fifty:50,sixty:60,ninety:90".split(",").forEach(p=>{p=p.split(":");D[p[0]]=+p[1]});
const TY={won:1,to:2,too:2,tree:3,free:3,for:4,ate:8};
const SW="(?:relays?|switch(?:es)?|channels?|sockets?|outlets?|plugs?)",U="(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)";
const DT=`(?:\\d+(?:\\.\\d+)?|${Object.keys(D).join("|")})`,DB=`(?:(?:one|1|an) and a half ${U}|an? ${U} and a half|(?:a )?(?:half|quarter) (?:of )?(?:an? )?(?:hour|hr|minute|min)|${DT} ?${U}(?: ?(?:,|and)? ?${DT} ?${U})*)`;
const NA=[...NW,...ORD,...OS].join("|"),R=(s,f)=>new RegExp(s,f);
const R_RNG=R(`\\b${SW} (\\d+) ?(?:to|through|-) ?(\\d+)\\b`,"g");
const R_TYP=R(`\\b${SW} (won|to|too|tree|free|for|ate)\\b(?! (?:on|off|be|the|me|now|later|bed|work)\\b)(?! ${DT} ?${U}\\b)`,"g");
const R_ORD=R(`\\b(${ORD.join("|")}|${OS.join("|")}) ${SW}\\b`,"g");
const R_LST=R(`\\b${SW} ((?:\\d+|${NA})(?: ?(?:,|and|&| ) ?(?:\\d+|${NA}))*)`,"g");
const R_ALL=R(`\\b(?:everything|all (?:of them|(?:8|eight)(?: ${SW})?|(?:the )?${SW}|on|off)|every (?:relay|switch|channel|socket|outlet|plug)|whole room)\\b`);
const R_DP=R(`^${DT} ?${U}(?:\\b|\\d|$)`),R_DT=R(`\\b(${DT}) ?(${U})(?=\\b|\\d|$)`,"g"),R_SD=R(`(\\d ?${U})(?=\\d)`,"gi");
const R_IN=R(`\\b(?:in|after) (${DB})`,"i"),R_FN=R(`(${DB}) from now\\b`,"i"),R_TM=R(`\\b(?:for |of )?(${DB})`,"i");
const R_LD=/\b(?:turn|switch|put|flip|toggle|kill|shut|power|set|check|show|tell|list|cancel|stop|clear|remove|delete|repeat|do|don'?t|do not|never|leave|keep|what|which|is|are|how|any|temp|humid|press|motion|mq-?2|gas|smoke|wi-?fi|signal|diag|status|timer|auto|manual|time|date|help|on|off|just|instead|only|good ?night|bedtime|leaving)\b/;
const R_NEG=/^not (?:the |my )?|\b(?:don'?t|do not|never|avoid|skip|no need to|(?:without|stop) turning|(?:would|can|could|will) you(?: mind)? not|please not)\b|\b(?:leave|keep) .+ (?:on|off|alone|be|running|as (?:it|they) (?:is|are))\b/;
const R_CAN=/^(?:no?|nope|nah|cancel|stop|never ?mind|forget it|don'?t|do not|abort|no thanks|wait no)$/;
const R_CFM=/^(?:y|yes|yeah|yep|yup|sure|ok|okay|confirm(?:ed)?|do it|go ahead|please do|proceed|set it|(?:yes|yeah|ok|okay) (?:please|do it|go ahead))$/;
const R_EX=/\b(?:except(?: for)?|but not|excluding|other than|apart from|besides)\b(.*)$/;
const OOR="Room 1 only has relays 1 through 8.",MQ="indicator only, not a safety alarm, and controls nothing",DC="degrees Celsius",UV="unavailable";
const V={
empty:"Listening.|Go ahead.|Ready.",greet:"Hi, how can I help?|Hello, what next?|Hey, ready.",
howru:"Doing well, thanks.|All good here.|Great, thanks.",tod:"Good {g}, how can I help?|{G}, need anything?|Good {g}, ready.",
thanks:"Welcome.|Happy to help.|Anytime.",canC:"Cancelled.|Left all as is.|Called off.",
exp:"Expired, ask again.|Timed out, nothing changed.|Too late, nothing changed.",
askOn:"Confirm all eight on?|All eight on? Say yes.|Yes to turn all on?",doneOn:"All eight on.|Turning all on.|Confirmed, all on.",
tAOnD:"All eight on in {d}.|Scheduled all on in {d}.|All on in {d}.",allOff:"Turning all off.|All off.|Everything off.",
sleep:"Good night, all off.|Sleep well, room off.|Night, all off.",leave:"See you, all off.|Safe trip, all off.|Room off.",
on:"Turned {n} on{e}.|Okay, {n} on{e}.|{n} is on{e}.",off:"Turned {n} off{e}.|Okay, {n} off{e}.|{n} is off{e}.",
tog:"Flipping {n} {w}.|Switching {n} {w}.|Toggling {n} {w}.",which:"Which switch to {v}?|Name a switch to {v}.|Which relay to {v}?",
negA:"Leaving all alone.|Touching nothing.|All stay as is.",neg1:"Leaving {n} alone.|Not touching {n}.|Keeping {n} as is.",
tSet:"Set {n} {a} in {d}{e}.|{n} {a} in {d}{e}.|Scheduled {n} {a} in {d}{e}.",tAOff:"All eight off in {d}.|All off in {d}.|Set all off in {d}.",
tCanA:"Cleared all timers.|All timers cancelled.|Removed all timers.",tCan1:"Cancelled {n} timer.|Stopped {n} timer.|Removed {n} timer.",
tNone:"No timers running.|Nothing scheduled.|No active timers.",time:"It is {t}.|Now {t}.|Time is {t}.",
date:"Today is {d}.|It is {d}.|Date is {d}.",temp:`Room {v} ${DC}.|Temp {v} ${DC}.|{v} ${DC}.`,
fb:"Try a switch, sensor, or timer.|Not sure what you mean.|Try light on or status.",
madeBy:"I'm June, made by Aritra Saha, who goes by Hrik.|Aritra Saha, who goes by Hrik, made me.|Hrik, also known as Aritra Saha, built me. I'm June.",
memAdd:"I'll remember that {t}.|Saved to my memory: {t}.|Noted, I'll remember that {t}.",
memNone:"I don't have any memories yet. Say remember and I'll keep it.|Nothing saved yet. Tell me to remember something.",
memDel:"Okay, I forgot: {t}.|Forgotten: {t}.|Deleted that memory: {t}.",
memNo:"I don't have a memory like that.|No saved memory matches that.",
memWhich:"I remember {n} like that. Say forget with more words, or edit in Settings.",
memRecall:"You asked me to remember that {t}.|From my memory: {t}.|You told me: {t}.",
rNone:"No routines yet. Say create a routine or add one in Settings.|You have no routines yet.",
rRun:"Running {n}.|Started {n}.",
rNoRun:"No routine called {n}.|I don't have a routine called {n}.",
rAllOn:"Routines can't turn everything on. I can switch channels one at a time, or turn all off.|That step isn't allowed: a routine can never turn all 8 on.",
rTooLong:"That routine is too long to save. Use fewer or shorter steps.",
rMany:"Keep a routine to 16 steps or fewer.",
rBad:"I couldn't follow: {c}. Try light off, fan on, or wait 10 minutes.",
rName:"What should I call this routine?|What name for this routine?",
rWhat:"What should it do? For example: light off, fan on, wait 1 hour, fan off.",
rFull:"All 6 routine slots are full. Delete one first."
};
const SIT=[
[/\b(?:good ?night|going to (?:sleep|bed)|bedtime|sleep time|i'?m sleepy)\b/,-1,"turn_off","sleep"],
[/\b(?:leaving the room|heading out|going out|i'?m leaving)\b/,-1,"turn_off","leave"],
[/\b(?:(?:dark|dim) in here|(?:too|so|really|very) dark|it(?:'s|s| is) dark|can'?t see|cannot see)\b/,0,"turn_on","on"],
[/\b(?:(?:too|so|really) bright|blinding)\b/,0,"turn_off","off"],
[/\b(?:(?:hot|warm) in here|(?:too|so|really) (?:hot|warm)|it(?:'s|s| is) (?:hot|warm)|stuffy|need air)\b/,1,"turn_on","on"],
[/\b(?:cold in here|(?:too|so|really) cold|it(?:'s|s| is) cold|chilly|freezing)\b/,1,"turn_off","off"]
];
const RT_STEPS=16,RT_WAIT=86400,RT_LEN=255,RT_SLOTS=6;
const DN_FULL=["mon","tues","weds","thurs","fri","sat","sun"];
const DN_ABBR=["Mon","Tue","Wed","Thu","Fri","Sat","Sun"];
const DI={mon:0,monday:0,tue:1,tues:1,tuesday:1,wed:2,weds:2,wednesday:2,thu:3,thur:3,thurs:3,thursday:3,fri:4,friday:4,sat:5,saturday:5,sun:6,sunday:6};
const byteLen=s=>{let n=0;for(let i=0;i<s.length;i++){const c=s.codePointAt(i);n+=c<=0x7f?1:c<=0x7ff?2:c<=0xffff?3:4;if(c>0xffff)i++}return n};
// Applies an ESP32 "HH:MM[:SS]" clock string onto a Date (B12), so June's
// time answer comes from the node's SNTP clock, not a wrong phone clock.
function applyNodeClock(d,clk){
const m=/^(\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(String(clk==null?"":clk).trim());
if(!m)return d;
const h=+m[1],mi=+m[2],s=m[3]?+m[3]:0;
if(h>=0&&h<24&&mi>=0&&mi<60&&s>=0&&s<60)d.setHours(h,mi,s,0);
return d;
}
function fmt12(t){const[h,m]=t.split(":").map(Number),ap=h>=12?"PM":"AM";return`${h%12||12}:${String(m).padStart(2,"0")} ${ap}`}
function daysDesc(d){if(d==null||d===127)return"every day";if(d===31)return"weekdays";if(d===96)return"weekends";const o=[];for(let i=0;i<7;i++)if(d&(1<<i))o.push(DN_ABBR[i]);return o.length===7?"every day":o.join(", ")}
function describeSteps(st,ns){return st.map(s=>s.wait?`wait ${formatDuration(s.wait)}`:s.ch===0?"everything off":`${ns[s.ch-1]||"Switch "+s.ch} ${s.act?"on":"off"}`).join(", ")}
function describeRoutine(r,ns){return`${r.name}: ${describeSteps(r.steps,ns)}${r.time?` (runs ${daysDesc(r.days)} at ${fmt12(r.time)})`:""}`}
function encodeRoutine(o){
if(!o||typeof o.name!=="string")return null;
const name=o.name.replace(/[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff|\"/\\]/g," ").replace(/\s+/g," ").trim().slice(0,24);
const steps=Array.isArray(o.steps)?o.steps:[];
if(!name||!steps.length)return null;
const toks=[];
for(const s of steps){
if(s&&Number.isInteger(s.wait)&&s.wait>0&&s.wait<=RT_WAIT){toks.push("w"+s.wait);continue}
const ch=Number(s&&s.ch),act=Number(s&&s.act);
if(ch===0&&act===0){toks.push("0:0");continue}
if(Number.isInteger(ch)&&ch>=1&&ch<=8&&(act===0||act===1)){toks.push(ch+":"+act);continue}
return null;
}
let sched="-";
if(typeof o.time==="string"&&/^\d{2}:\d{2}$/.test(o.time)){
const dm=Number.isInteger(o.days)?(o.days|0)&127:127;
if(!dm)return null;
sched=o.time.replace(":","")+";"+DN_FULL.map((_,i)=>(dm&(1<<i))?"1":"0").join("");
}
const out=`${name}|${sched}|${toks.join(",")}`;
return byteLen(out)<=RT_LEN?out:null;
}
function decodeRoutine(raw){
if(typeof raw!=="string")return null;
const s=raw.trim();
if(!s)return null;
const p=s.split("|");
if(p.length!==3)return null;
const name=p[0].trim();
if(!name||name.length>24)return null;
let time=null,days=null;
if(p[1]!=="-"){
const q=p[1].split(";");
if(q.length!==2)return null;
if(!/^\d{4}$/.test(q[0])||!/^[01]{7}$/.test(q[1]))return null;
const hh=+q[0].slice(0,2),mm=+q[0].slice(2);
if(hh>23||mm>59)return null;
time=`${q[0].slice(0,2)}:${q[0].slice(2)}`;
days=parseInt(q[1],2);
if(!time)return null;
}
const steps=[];
for(const tk of p[2].split(",")){
let m;
if((m=/^w(\d{1,5})$/.exec(tk))){const w=+m[1];if(w<1||w>RT_WAIT)return null;steps.push({wait:w});continue}
if(tk==="0:0"){steps.push({ch:0,act:0});continue}
if((m=/^([1-8]):([01])$/.exec(tk))){steps.push({ch:+m[1],act:+m[2]});continue}
return null;
}
if(!steps.length||steps.length>RT_STEPS)return null;
return{name,steps,time,days};
}
// Editor draft <-> wire mappings. Waits are kept in exact SECONDS (B9):
// rounding through minutes silently changed "wait 30 seconds" to a minute
// when a routine was edited in Settings.
function routineToDraftSteps(steps){
const arr=A(steps)?steps:[];const out=[];
for(const s of arr){
if(s&&Number.isInteger(s.wait)&&s.wait>0){out.push({kind:"wait",sec:Math.min(RT_WAIT,Math.max(1,s.wait))});continue}
if(s&&Number.isInteger(s.ch)&&s.ch===0&&(s.act===0||s.act===false)){out.push({kind:"alloff"});continue}
const ch=Number(s&&s.ch),act=Number(s&&s.act);
if(Number.isInteger(ch)&&ch>=1&&ch<=8&&(act===0||act===1)){out.push({kind:"switch",ch,act});continue}
}
if(!out.length)out.push({kind:"switch",ch:1,act:0});
return out;
}
function draftStepsToWire(steps){
const arr=A(steps)?steps:[];const out=[];
for(const s of arr){
if(s&&s.kind==="wait"){const sec=Math.round(Number(s.sec));if(sec>=1&&sec<=RT_WAIT){out.push({wait:sec});continue}return null}
if(s&&s.kind==="alloff"){out.push({ch:0,act:0});continue}
if(s&&s.kind==="switch"){const ch=Number(s.ch),act=s.act?1:0;if(Number.isInteger(ch)&&ch>=1&&ch<=8){out.push({ch,act});continue}return null}
return null;
}
return out.length&&out.length<=RT_STEPS?out:null;
}
function parseSchedule(t){
let days=0,dayHit=false,time=null;const phrases=[];
const cut=(re,fn)=>{t=t.replace(re,(...a)=>{const r=fn(...a);if(r!==false){if(a[0]&&a[0].trim())phrases.push(a[0].toLowerCase());has=1}return" "})};
let has=false;
cut(/\b(?:every ?day|everyday|daily|each day|all days?|every single day)\b/gi,()=>{days=127});
cut(/\bweek ?days?\b/gi,()=>{days|=31});
cut(/\bweek ?ends?\b/gi,()=>{days|=96});
cut(/\b(?:mon|tues|wed|weds|thu|thur|thurs|fri|sat|sun)(?:day)?\s*(?:to|through|thru|-|until)\s*(?:mon|tues|wed|weds|thu|thur|thurs|fri|sat|sun)(?:day)?\b/gi,(m,a,b)=>{const ia=DI[a.toLowerCase()],ib=DI[b.toLowerCase()];if(ia==null||ib==null)return false;let i=ia;do{days|=1<<i;i=(i+1)%7}while(i!==ib);});
cut(/\b(?:mon(?:day)?|tues(?:day)?|tue|wed(?:s|nesday)?|thur(?:s|sday)?|thu|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b/gi,m=>{const k=DI[m.toLowerCase()];if(k==null)return false;days|=1<<k;dayHit=true;});
cut(/\b(?:at\s+|around\s+|by\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b/gi,(m,h,mm,ap)=>{h=+h;mm=mm?+mm:0;if(h<1||h>12||mm>59)return false;let hh=ap.toLowerCase()==="pm"?(h===12?12:h+12):(h===12?0:h);time=`${String(hh).padStart(2,"0")}:${String(mm).padStart(2,"0")}`;});
if(!time)cut(/\bat\s+(\d{1,2}):(\d{2})\b/gi,(m,h,mm)=>{h=+h;mm=+mm;if(h>23||mm>59)return false;time=`${String(h).padStart(2,"0")}:${String(mm).padStart(2,"0")}`;});
if(!time)cut(/\b(?:at\s+)?noon\b/gi,()=>{time="12:00";});
if(!time)cut(/\b(?:at\s+)?midnight\b/gi,()=>{time="00:00";});
if(!time)return{time:null,days:null,phrases};
return{time,days:dayHit||has?(days||127):127,phrases};
}
function parseRoutineSteps(b,ns){
const spans=[];const rd=new RegExp(DB,"g");let d;
while((d=rd.exec(b)))spans.push([d.index,d.index+d[0].length]);
const inSp=i=>spans.some(s=>i>=s[0]&&i<s[1]);
const parts=[];let last=0;const rs=/[,;]|\bthen\b|\band\b|\bafter that\b/g;let sm;
while((sm=rs.exec(b))){if(inSp(sm.index))continue;parts.push(b.slice(last,sm.index));last=sm.index+sm[0].length}
parts.push(b.slice(last));
const one=txt=>{
const seg=trm(String(txt).replace(/^(?:and|then|also|please|first|next)\s+/,""));
if(!seg)return null;
const seg2=seg.replace(/\bturns\b/g,"turn").replace(/\bswitches\b/g,"switch");
if(/^(?:wait|hold|pause|delay)\b/.test(seg2)){const w=parseDuration(seg2.replace(/^(?:wait|hold|pause|delay)\s*(?:for\s*)?/,""));return w&&w<=RT_WAIT?{steps:[{wait:w}]}:null}
const dur=exDur(seg2);
const rest=dur?trm(dur.rest.replace(/\b(?:after|in|within|later)\b\s*$/,"")):seg2;
const t=resT(rest,ns),a=getAct(rest);
if(a&&a!=="toggle"&&(t.xs.length||t.all)){
if(t.all&&a==="turn_on")return{allOn:1};
const out=dur?[{wait:Math.min(RT_WAIT,dur.sec)}]:[];
t.all?out.push({ch:0,act:0}):t.xs.forEach(x=>out.push({ch:x+1,act:a==="turn_on"?1:0}));
return{steps:out};
}
if(!a&&t.xs.length)return{targets:t.xs};
if(dur&&!rest)return{steps:[{wait:Math.min(RT_WAIT,dur.sec)}]};
const pure=parseDuration(seg2);
if(pure){const rem=trm(seg2.replace(new RegExp(DB,"g")," ").replace(/\b(?:for|of|wait|hold|pause|delay)\b/g," "));if(!rem)return{steps:[{wait:Math.min(RT_WAIT,pure)}]}}
return null;
};
const steps=[];const bad=[];let allOn=false;
for(let i=0;i<parts.length;i++){
let r=one(parts[i]);
if(r&&r.targets&&i+1<parts.length){const r2=one(parts[i]+" and "+parts[i+1]);if(r2&&r2.steps){steps.push(...r2.steps);i++;continue}}
if(r&&r.allOn){allOn=true;continue}
if(r&&r.steps)steps.push(...r.steps);
else if(trm(parts[i]))bad.push(trm(parts[i]).slice(0,40));
}
return{steps,bad,allOn};
}
const createMemory=()=>({lastRelays:[],lastAction:null,lastTimerRelays:[],pendingConfirm:null,lastVariant:{}});
const A=Array.isArray,isN=x=>typeof x==="number",uS=u=>u[0]==="h"?3600:u[0]==="m"?60:1,sp=n=>" ".repeat(n);
const cR=(a,lo,hi)=>A(a)?a.filter(i=>i>=lo&&i<=hi):[];
const cloneM=m=>({lastRelays:cR(m?.lastRelays,0,7),lastAction:typeof m?.lastAction==="string"?m.lastAction:null,lastTimerRelays:cR(m?.lastTimerRelays,1,9),pendingConfirm:m?.pendingConfirm?{...m.pendingConfirm}:null,lastVariant:{...m?.lastVariant}});
const pick=(m,k,v)=>{const a=V[k].split("|"),i=m.lastVariant[k]=((m.lastVariant[k]??-1)+1)%a.length;return v?a[i].replace(/\{(\w+)\}/g,(_,x)=>v[x]??""):a[i]};
const jn=l=>l.length<2?l[0]||"":l.length<3?`${l[0]} and ${l[1]}`:`${l.slice(0,-1).join(", ")} and ${l[l.length-1]}`;
const nof=(xs,ns)=>jn(xs.map(i=>ns[i])),trm=s=>s.replace(/^[,.;:!?\s]+|[,.;:!?\s]+$/g,"").trim();
const norm=s=>String(s??"").replace(/[\u2018\u2019]/g,"'").replace(/\s+/g," ").trim().toLowerCase();
const bme=(c,k,v,f)=>c.bmeConnected===false?`BME280 is not connected, cannot read ${k}.`:isN(v)?f(v):`${k} ${UV}.`;
const DF=[[/\b(?:one|1|an) and a half (hours?|hrs?|minutes?|mins?|seconds?|secs?)\b/g,(_,u)=>1.5*uS(u)],[/\ban? (hour|hr|minute|min|second|sec) and a half\b/g,(_,u)=>1.5*uS(u)],[/\b(?:a )?(half|quarter) (?:of )?(?:an? )?(hour|hr|minute|min)\b/g,(_,q,u)=>(q[0]==="h"?.5:.25)*uS(u)]];
function parseDuration(t){
let s=norm(t).replace(R_SD,"$1 "),tot=0,ok=0;if(!s)return null;
DF.forEach(([r,f])=>s=s.replace(r,(...a)=>(tot+=f(...a),ok=1," ")));R_DT.lastIndex=0;
for(let m;(m=R_DT.exec(s));){const v=D[m[1]]??parseFloat(m[1]);if(!isNaN(v)){tot+=v*uS(m[2]);ok=1}}
return ok?Math.max(1,Math.min(86400,Math.round(tot))):null;
}
function formatDuration(sec){
const n=Math.max(0,Math.round(+sec||0)),p=[];
[[(n/3600)|0,"hour"],[((n%3600)/60)|0,"minute"],[n%60,"second"]].forEach(([v,w],i)=>(v||(i===2&&!p.length))&&p.push(`${v} ${w}${v===1?"":"s"}`));
return jn(p);
}
function resB(t,ns){
let w=` ${t} `,xs=[],oor=0,ab=null;const by={};
ns.forEach((n,i)=>{const k=n.toLowerCase().trim();if(k&&!/^relay \d+$/.test(k))(by[k]=by[k]||[]).push(i)});
const NB0="(?<![\\p{L}\\p{N}\\p{M}])",NB1="(?![\\p{L}\\p{N}\\p{M}])";
Object.keys(by).sort((a,b)=>b.length-a.length).forEach(k=>{const r=R(`${NB0}${k.replace(/[.*+?^${}()|[\]\\]/g,"\\$&")}${NB1}`,"gu");for(let m;(m=r.exec(w));){by[k].length>1?ab={t:"n",n:ns[by[k][0]],c:by[k]}:xs.push(by[k][0]);w=w.slice(0,m.index)+sp(m[0].length)+w.slice(m.index+m[0].length);r.lastIndex=m.index+m[0].length}});
const sub=(r,f)=>w=w.replace(r,(z,...a)=>(f(...a),sp(z.length)));
sub(R_RNG,(a,b)=>a<1||a>8||b<1||b>8||+b<+a?oor=1:ALL.slice(a-1,+b).forEach(i=>xs.push(i)));
sub(R_TYP,d=>xs.push(TY[d]-1));sub(R_ORD,d=>xs.push(NUM[d]-1));
sub(R_LST,g=>g.split(/[\s,&]+|\band\b/).forEach(p=>{const d=/^\d+$/.test(p),v=d?+p:NUM[p]||0;v>0&&v<9?xs.push(v-1):d&&(oor=1)}));
sub(/\br(\d+)\b/g,n=>n>0&&n<9?xs.push(n-1):oor=1);
sub(/\b(?:lights?|lamps?|bulbs?|tube ?lights?)\b/g,()=>xs.push(0));
if(/\b(?:fans?|ceiling fans?)\b/.test(w))xs.push(1);
if(/\bspares?\b/.test(w)){const s=ns.map((n,i)=>/\bspare\b/i.test(n)?i:-1).filter(i=>i>=0);s.length>1?ab={t:"s",c:s}:s[0]>=0&&xs.push(s[0])}
return{xs:[...new Set(xs)],oor,ab};
}
function resT(t,ns){
const em=R_EX.exec(t),mn=em?t.slice(0,em.index):t;
let all=R_ALL.test(mn)||/\b(?:turn|switch|shut|power|kill|put) (?:all (?:on|off)|(?:on|off) all)\b/.test(mn),b=all?{xs:[...ALL],oor:0,ab:null}:resB(mn,ns),ex=[];
if(em){const e=resB(em[1],ns);if(e.ab)return{xs:[],ex:[],ab:e.ab};if(!e.xs.length)return{xs:[],ex:[],oor:e.oor,bad:1};ex=e.xs;b.xs=b.xs.filter(i=>!ex.includes(i));all=0}
return{xs:b.xs,ex,all:all||(b.xs.length===8&&!ex.length),oor:b.oor,ab:b.ab,pro:/\b(?:it|them|that|those|this|same)\b/.test(mn)};
}
function getAct(t){
if(/\b(?:toggle|flip)\b/.test(t)&&!/\bflip\b.*\b(?:on|off)\b/.test(t))return"toggle";
const bm=/\bback (on|off)\b/.exec(t);if(bm)return`turn_${bm[1]}`;
const on=/\b(?:enable|activate|start|on)\b/.test(t),off=/\b(?:kill|disable|deactivate|unplug|shut down|turn out|stop|off)\b/.test(t);
return on&&off?(t.lastIndexOf("off")>t.lastIndexOf("on")?"turn_off":"turn_on"):off?"turn_off":on?"turn_on":null;
}
function splitC(t){
const out=[],st=t.split(/ ?(?:;|\band then\b|\bthen\b|\balso\b|\bplus\b|\bbut\b(?! not\b)) ?/);
st.forEach((raw,si)=>{
const seg=trm(raw);if(!seg)return;const ps=[],r=/ ?(,|\band\b|\bor\b) ?/g;let last=0,m;
while((m=r.exec(seg))){const l=seg.slice(last,m.index).trim(),rt=seg.slice(m.index+m[0].length).trim(),d=m[1];if(!l||!rt||/^(?:except|but not|excluding)\b/.test(rt)||(R_DP.test(rt)&&parseDuration(l)!==null)||!R_LD.test(rt)||(d==="or"&&!/\b(?:is|are|turn|switch|check|set|cancel|stop|just|instead)\b/.test(rt)))continue;ps.push({t:trm(l),s:d});last=m.index+m[0].length}
const tl=trm(seg.slice(last));if(tl)ps.push({t:tl,s:si<st.length-1?"strong":""});
ps.forEach((p,j)=>j===0&&out.length&&!R_LD.test(p.t)?out[out.length-1].t+=` and ${p.t}`:out.push(p));
});return out;
}
function exDur(t){
t=t.replace(R_SD,"$1 ");
for(const r of[R_IN,R_FN,/\btimer|countdown\b/.test(t)?R_TM:null]){const m=r&&r.exec(t),s=m&&parseDuration(m[1]);if(s!==null&&m)return{sec:s,rest:(t.slice(0,m.index)+" "+t.slice(m.index+m[0].length)).replace(/ +/g," ").trim()}}
return null;
}
const askA=a=>a.t==="s"?`Which spare channel? ${jn(a.c.map(i=>`Spare ${i+1}`))}.`:`Multiple named ${a.n}. Which relay?`;
function process(rawText,ctx={}){
const ns=ALL.map(i=>String(ctx.names?.[i]??"").trim()||DEF[i]),rl=A(ctx.relays)&&ctx.relays.length===8?ctx.relays:Array(8).fill(null),tm=A(ctx.timers)?ctx.timers:[];
const now=ctx.now instanceof Date?ctx.now:new Date(isN(ctx.now)?ctx.now:Date.now()),ms=now.getTime(),mem=cloneM(ctx.memory);
const memL=A(ctx.memories)?ctx.memories.map(x=>String(x||"").trim()).filter(x=>x):[];
const rtL=A(ctx.routines)?ctx.routines.slice(0,6):[];
while(rtL.length<6)rtL.push(null);
const rtN=rtL.filter(r=>r&&r.name);
const rtIdx=q=>{q=norm(q||"").replace(/\broutines?\b/g," ").replace(/["']/g,"").trim();if(!q)return -1;for(let i=0;i<6;i++){const r=rtL[i];if(r&&norm(r.name)===q)return i}if(q.length<3)return -1;for(let i=0;i<6;i++){const r=rtL[i];if(r&&norm(r.name).includes(q))return i}return -1};
let actions=[],rep=[],needsConfirmation=false,confirmLabel="",fbHit=false;
const add=o=>actions.push(o),say=s=>rep.push(s),tNm=ch=>ch===9?"all switches":ns[ch-1],P=(k,v)=>say(pick(mem,k,v));
const sw=(i,a)=>add({type:"switch",idx:i,action:a}),aSw=a=>add({type:"all_switches",action:a}),tc=t=>add({type:"timer_cancel",target:t}),ts=(t,a,s)=>add({type:"timer_set",target:t,action:a,seconds:s});
const sL=(xs,a)=>{mem.lastRelays=[...xs];mem.lastAction=a},sT=xs=>mem.lastTimerRelays=xs,done=(r,h=true)=>({reply:r||rep.join(" "),actions,needsConfirmation,confirmLabel,memory:mem,handled:h});
const askAll=(type,sec)=>{needsConfirmation=true;confirmLabel=sec?"Schedule all 8 on":"Turn all 8 on";mem.pendingConfirm={type,expiresAt:ms+60000,...(sec?{seconds:sec}:{})};return sec?`Confirm all eight on in ${formatDuration(sec)}?`:pick(mem,"askOn")};
const cl=norm(rawText);if(!cl)return done(pick(mem,"empty"));const hadQ=cl.includes("?");let st=trm(cl);
const wk0=st.replace(/^(?:(?:hey|hi|hello|ok|okay) )?june\b[,! ]*/,"");st=trm(wk0.replace(/, please$/,""));
if(mem.pendingConfirm){const p=mem.pendingConfirm;mem.pendingConfirm=null;if(R_CAN.test(st))return done(pick(mem,"canC"));if(R_CFM.test(st))return ms>p.expiresAt?done(pick(mem,"exp")):p.type==="timer_all_on"?(mem.lastTimerRelays=[9],ts(9,1,p.seconds),done(pick(mem,"tAOnD",{d:formatDuration(p.seconds)}))):(sL(ALL,"all_on"),aSw("turn_on"),done(pick(mem,"doneOn")))}
if(/^(?:never ?mind|forget it|scratch that)$/.test(st))return done(pick(mem,"canC"));
st=st.replace(/^(?:no,? wait|wait,? no|actually,? no)[,! ]*/,"");
if(!st&&wk0!==cl)return done(pick(mem,"greet"));if(/\b(?:never ?mind|forget it)$/.test(st)&&st.split(" ").length>2)return done(pick(mem,"canC"));
if(/\b(?:create|make|set up|add|build)\b.*\broutines?\b|\broutines?\b.*\b(?:create|make|set up|add|build)\b|\bnew\s+routines?\b|\broutines?\s+(?:called|named)\b/.test(st)){
let name="",body="";
const km=/(?:called|named)\s+([^:,;]+?)(?=\s*[:,]|\s+(?:that|where|which|with)\b|$)/.exec(st);
if(km){name=trm(km[1]);body=st.slice(km.index+km[0].length)}
else{const km2=/\b(?:create|make|set up|add|build|new)\b(?:\s+(?:a|an|the|my))?\s+(.+?)\s+routines?\b/.exec(st);if(km2){name=trm(km2[1]);body=st.slice(km2.index+km2[0].length)}else body=st.replace(/^.*?\broutines?\b/,"")}
body=trm(body.replace(/^[\s:,]+/,"").replace(/^(?:that|where|which)\s+/,"").replace(/\bturns\b/g,"turn").replace(/\bswitches\b/g,"switch"));
const sched=parseSchedule(body);
sched.phrases.forEach(p=>{body=trm(body.split(p).join(" "))});
name=name.replace(/\broutines?\b/g,"").replace(/["']/g,"").replace(/^(?:a|an|the|my)\s+/,"").replace(/\s+/g," ").trim().slice(0,24).replace(/^(?:a|an|the|my)$/,"");
if(!name)say(pick(mem,"rName"));
else if(!body)say(pick(mem,"rWhat"));
else{const pr=parseRoutineSteps(body,ns);
if(pr.allOn)say(pick(mem,"rAllOn"));
else if(pr.bad.length)say(pick(mem,"rBad",{c:pr.bad[0]}));
else if(!pr.steps.length)say(pick(mem,"rWhat"));
else if(pr.steps.length>RT_STEPS)say(pick(mem,"rMany"));
else{const enc=encodeRoutine({name,steps:pr.steps,time:sched.time,days:sched.days});
if(!enc)say(pick(mem,"rTooLong"));
else{let slot=-1;
for(let i=0;i<6;i++){if(rtL[i]&&norm(rtL[i].name)===norm(name)){slot=i;break}}
if(slot<0)for(let i=0;i<6;i++){if(!rtL[i]){slot=i;break}}
if(slot<0)say(pick(mem,"rFull"));
else{add({type:"routine_save",slot,name,steps:pr.steps,time:sched.time,days:sched.days,encoded:enc});say(`Saved routine ${name}: ${describeSteps(pr.steps,ns)}.${sched.time?` It runs ${daysDesc(sched.days)} at ${fmt12(sched.time)}.`:` Say run ${name} to use it.`}`)}}}}
return done();
}
const cls=splitC(st),neg={},sitU=[];let pNeg=0;
// Bare targets ("light and fan on") wait for a later clause's action instead
// of asking "on or off?" mid-chain; the question is only asked if no action
// clause follows.
let pend=null;
for(let i=0;i<cls.length;i++){
const rc=cls[i].t,sep=i?cls[i-1].s:"",c=trm(rc.replace(/^(?:please|kindly|just|actually|instead|and|or) /g,"").replace(/ please$/,"")),h=r=>r.test(c);if(!c)continue;
if(pNeg&&(sep==="and"||sep==="or")&&!/\b(?:just|instead|only|actually)\b/.test(rc)&&!h(R_NEG)){const t=resT(c,ns);t.xs.forEach(x=>neg[x]=1);say(t.xs.length?`Leaving ${nof(t.xs,ns)} alone too.`:"Leaving that alone too.");continue}
if(h(R_NEG)){pNeg=1;const nt=resT(c,ns);if(nt.all)P("negA");else if(h(/\bauto(?:matic)? ?mode\b/))say("Leaving auto mode as is.");else if(nt.xs.length){nt.xs.forEach(x=>neg[x]=1);const x=nt.xs[0];say(pick(mem,"neg1",{n:nof(nt.xs,ns)})+(nt.xs.length===1&&(h(/\bkeep\b.*\bon\b/)&&rl[x]===false?" It is off.":h(/\bleave\b.*\boff\b/)&&rl[x]===true?" It is on.":"")))}else say("Leaving that alone.");continue}
pNeg=0;
if(h(/^(?:hi|hello|hey|yo|greetings|good (?:morning|afternoon|evening)|how are you|what'?s up)(?: there)?$/)){const m=/(morning|afternoon|evening)/.exec(c);m?P("tod",{g:m[1],G:m[1][0].toUpperCase()+m[1].slice(1)}):P(h(/how/)?"howru":"greet");continue}
if(h(/^(?:thanks|thank you|awesome|cool|great)(?: june)?$/)){P("thanks");continue}
if(h(/\b(?:help|what can you do|commands|examples)\b/)){say("Speak naturally, chain actions, say turn it off for context, set timers, check sensors, or use negations like do not touch the light. I ask before turning all eight on.");continue}
if(h(/\bwho (?:made|created|built|developed|wrote|programmed|coded|designed)\b.*\byou\b|\byour (?:maker|creator|developer|author|designer)\b|who made june\b/)){P("madeBy");continue}
if(h(/\bwhat do you (?:remember|know)\b/)||h(/\bdo you remember\b/)||h(/\b(?:list|show|tell) me?(?: my| the)? memories?\b/)||h(/\bmy memories\b/)){if(memL.length){say(`I remember ${memL.length} ${memL.length===1?"thing":"things"}: ${memL.slice(0,10).map((x,i)=>`${i+1}) ${x}`).join("; ")}${memL.length>10?` (and ${memL.length-10} more)`:""}. You can edit them in Settings.`)}else P("memNone");continue}
if(h(/\b(?:remember|note|keep in mind)\b/)&&!h(/\b(?:what|which|list|show|tell)\b.*\b(?:remember|memories)\b/)){const rm=/(?:remember|note|keep in mind)\b(?:\s+(?:that|this|it))?\s*[:,]?\s*(.+)$/i.exec(c);const txt=rm?trm(rm[1]):"";if(!txt){say("Remember what?");continue}const t=txt.slice(0,300);add({type:"memory_add",text:t});say(pick(mem,"memAdd",{t}));continue}
if(h(/\bforget\b/)||(h(/\b(?:delete|remove|clear)\b/)&&h(/\bmemor(?:y|ies)\b/))){const fq=trm(c.replace(/^.*?\b(?:forget|delete|remove|clear)\b/,"").replace(/\b(?:that|this|it|memory|memories|memorized|saved|about|the|my|from|thing)\b/g," "));if(!memL.length)P("memNone");else if(!fq){add({type:"memory_del_last"});say(pick(mem,"memDel",{t:memL[memL.length-1]}))}else{const toks=fq.split(/\s+/).filter(w=>w.length>=3);const hits=[];memL.forEach((x,i)=>{const xl=x.toLowerCase();if(toks.some(w=>xl.includes(w)))hits.push(i)});if(hits.length===1){add({type:"memory_del",idx:hits[0]});say(pick(mem,"memDel",{t:memL[hits[0]]}))}else if(hits.length>1)say(pick(mem,"memWhich",{n:hits.length}));else P("memNo")}continue}
if(memL.length&&(h(/^where\b/)||h(/\bwhere\b/)||h(/^why\b/)||h(/^what\b/))&&!h(/\b(?:turn|switch|put|flip|toggle|kill|shut|cancel|stop|timer|time|date|temp|humid|press|motion|mq|gas|status|auto|on|off|routine)\b/)){const qs=c.replace(/\b(?:where|what|why|is|are|was|were|the|a|an|my|me|did|i|you|do|does|know|tell|about|again|please|it)\b/g," ");const toks=qs.split(/\s+/).filter(w=>w.length>=3);if(toks.length){let bi=-1,bs=0;memL.forEach((x,i)=>{const xl=x.toLowerCase();let sc=0;toks.forEach(w=>{xl.includes(w)&&sc++});if(sc>bs){bs=sc;bi=i}});if(bi>=0&&bs>=1){say(pick(mem,"memRecall",{t:memL[bi]}));continue}}}
if(h(/\broutines?\b/)){
if(h(/\b(?:what|which|list|show|tell|how many)\b/)&&!h(/\b(?:create|make|add|new|delete|remove|erase|drop|run|build)\b/)){say(rtN.length?`You have ${rtN.length} routine${rtN.length===1?"":"s"}. ${rtN.map(r=>describeRoutine(r,ns)).join("; ")}.`:"No routines yet. Say create a routine or add one in Settings.");continue}
if(h(/\b(?:stop|cancel|abort|end|halt)\b/)){const run=ctx.runningRoutine&&typeof ctx.runningRoutine==="object"?ctx.runningRoutine:null;if(run&&run.slot>=0){add({type:"routine_stop"});say(`Stopped ${run.name||"the routine"}.`)}else say("No routine is running.");continue}
if(h(/\b(?:delete|remove|erase|drop|clear)\b/)){const q=trm(c.replace(/^.*?\b(?:delete|remove|erase|drop|clear)\b/,"").replace(/\broutines?\b/g," "));const i=rtIdx(q);if(i>=0){add({type:"routine_delete",slot:i});say(`Deleted routine ${rtL[i].name}.`)}else say(rtN.length?`No routine called ${q||"that"}. You have: ${rtN.map(r=>r.name).join(", ")}.`:"No routines to delete.");continue}
if(h(/\b(?:run|trigger|launch|execute|play|start|begin)\b/)){if(!rtN.length){P("rNone");continue}const q=trm(c.replace(/^.*?\b(?:run|trigger|launch|execute|play|start|begin)\b/,"").replace(/\b(?:the|my|please|now|up)\b/g," "));if(!q){say(`Run which routine? You have: ${rtN.map(r=>r.name).join(", ")}.`);continue}const i=rtIdx(q);if(i>=0){add({type:"routine_run",slot:i});say(pick(mem,"rRun",{n:rtL[i].name}))}else say(pick(mem,"rNoRun",{n:q})+` You have: ${rtN.map(r=>r.name).join(", ")}.`);continue}
}
if(h(/\b(?:run|trigger|launch|execute|play)\b/)&&rtN.length){const q=trm(c.replace(/^.*?\b(?:run|trigger|launch|execute|play)\b/,"").replace(/\b(?:the|my|please|now|routine)\b/g," "));if(!q)say(`Run which routine? You have: ${rtN.map(r=>r.name).join(", ")}.`);else{const i=rtIdx(q);i>=0?(add({type:"routine_run",slot:i}),say(pick(mem,"rRun",{n:rtL[i].name}))):say(pick(mem,"rNoRun",{n:q})+` You have: ${rtN.map(r=>r.name).join(", ")}.`)}continue}
const sit=SIT.find(([r])=>h(r));if(sit){const[,x,a,k]=sit;x<0?(aSw("turn_off"),sL(ALL,"all_off"),P(k)):(sw(x,a),sL([x],a),P(k,{n:ns[x],e:""}),sitU.push({idx:x,action:a,repIdx:rep.length-1}));continue}
if(h(/^(?:do (?:that|it) again|repeat(?: that)?|same again|again)$/)){const la=mem.lastAction,lr=mem.lastRelays;say(!la?"Nothing to repeat.":la==="all_on"||(la==="turn_on"&&lr.length===8)?askAll("all_on"):la==="all_off"?(aSw("turn_off"),"All off again."):lr.length?(lr.forEach(x=>sw(x,la)),`Repeating for ${nof(lr,ns)}.`):"Which switch?");continue}
if(h(/\b(?:cancel|stop|clear|remove|delete|abort)\b/)&&(h(/\b(?:timers?|countdowns?)\b/)||(h(/\b(?:it|that|this)\b/)&&mem.lastTimerRelays.length&&!h(/\b(?:turn|switch)\b/)))){
if(h(/\b(?:all|everything|every)\b/)||h(/^clear timers?$/)){add({type:"timer_cancel_all"});sT([]);P("tCanA")}
else{const rs=c.replace(/\b(?:cancel|stop|clear|remove|delete|abort|the|my|timers?|countdowns?|for|on|active|running)\b/g," ").trim(),t=rs?resT(rs,ns):{xs:[]},lt=mem.lastTimerRelays;if(t.ab)say(askA(t.ab));else if(t.all){tc(9);sT([]);say("Cancelled all-switch timer.")}else if(t.xs.length){t.xs.forEach(x=>tc(x+1));sT(t.xs.map(x=>x+1));P("tCan1",{n:nof(t.xs,ns)})}else if(lt.length){lt.forEach(tc);say(`Cancelled ${jn(lt.map(tNm))} timer.`);sT([])}else if(tm.length===1){tc(tm[0].ch);say(`Cancelled ${tNm(tm[0].ch)} timer.`)}else say(tm.length?`Timers on ${jn(tm.map(x=>tNm(x.ch)))}. Which one?`:"No active timers.")}continue}
const dur=exDur(c);
if(h(/\b(?:timers?|countdowns?|how long(?: is)? left|time left|when (?:does|will))\b/)&&!dur){const qt=resT(c.replace(/\b(?:timers?|countdowns?|active|running|any|my|list|show|status|check|left|remaining|on|for|is|are|there|the|when|does|will|turn|off)\b/g," "),ns);if(qt.ab)say(askA(qt.ab));else if(qt.xs.length===1){const q=qt.xs[0],f=tm.find(x=>x.ch===q+1);mem.lastRelays=[q];say(f?(sT([q+1]),`${ns[q]} turns ${f.act?"on":"off"} in ${formatDuration(f.rem)}.`):`No timer for ${ns[q]}.`)}else if(!tm.length)P("tNone");else{tm.length===1&&sT([tm[0].ch]);say(tm.map(x=>`${tNm(x.ch)} turns ${x.act?"on":"off"} in ${formatDuration(x.rem)}`).join(". ")+".")}continue}
if(dur){const dA=getAct(dur.rest),tr=resT(dur.rest.replace(/\b(?:set|schedule|timer|countdown|for)\b/g," "),ns);if(tr.oor||tr.ab||tr.bad||!dA||dA==="toggle"){say(tr.oor?OOR:tr.ab?askA(tr.ab):tr.bad?"Which switch to exclude?":"Turn it on or off?");continue}const b=+(dA==="turn_on"),dT=formatDuration(dur.sec);if(tr.all)b?say(askAll("timer_all_on",dur.sec)):(ts(9,0,dur.sec),sT([9]),P("tAOff",{d:dT}));else{const xs=tr.xs.length?tr.xs:tr.pro?mem.lastRelays:[];if(!xs.length)say("Which switch?");else{xs.forEach(x=>ts(x+1,b,dur.sec));sT(xs.map(x=>x+1));mem.lastRelays=[...xs];P("tSet",{n:tr.ex.length&&xs.length===8-tr.ex.length?"everything":nof(xs,ns),a:b?"on":"off",d:dT,e:tr.ex.length?` except ${nof(tr.ex,ns)}`:""})}}continue}
if(h(/\b(?:what time|what(?:'s|s| is) the time|tell me the time|current time)\b|^(?:the )?time$/)){const hr=now.getHours(),mn=now.getMinutes();P("time",{t:`${hr%12||12}:${mn<10?"0"+mn:mn} ${hr>=12?"PM":"AM"}`});continue}
if(h(/\b(?:what day is it|what(?:'s|s| is) the date|today'?s? date|current date)\b|^(?:the )?date$/)){P("date",{d:`${DAY[now.getDay()]}, ${MON[now.getMonth()]} ${now.getDate()}`});continue}
if(h(/\b(?:auto(?:matic)?|manual) ?mode\b/)){const k="auto_mode",am=ctx.autoMode;if((hadQ||h(/\b(?:is|status|check)\b/))&&!h(/\b(?:turn|switch|enable|disable|set|toggle|flip)\b/))say(am==null?`Auto mode ${UV}.`:`Auto mode is ${am?"on":"off"}.`);else if(h(/\b(?:toggle|flip)\b/)){add({type:k,action:"toggle"});say("Toggling auto mode.")}else{const o=!h(/\b(?:manual|off|disable)\b/);!o||h(/\b(?:on|enable)\b/)?(add({type:k,action:o?"turn_on":"turn_off"}),say(`Auto mode ${o?"on":"off"}.`)):say("Turn auto mode on or off?")}continue}
const sen=[[/\b(?:mq-?2|mq 2|gas|smoke)\b/,()=>`${isN(ctx.mq2)?`MQ-2 reads ${ctx.mq2.toFixed(2)} volts.`:`MQ-2 ${UV}.`} Note: ${MQ}.`],[/\b(?:temp(?:erature)?|how (?:hot|warm|cold)|degrees)\b/,()=>bme(ctx,"temperature",ctx.temp,v=>pick(mem,"temp",{v:v.toFixed(1)}))],[/\bhumid/,()=>bme(ctx,"humidity",ctx.hum,v=>`Humidity is ${Math.round(v)} percent.`)],[/\b(?:pressure|baromet|hpa)/,()=>bme(ctx,"pressure",ctx.press,v=>`Pressure is ${Math.round(v)} hectopascals.`)],[/\b(?:motion|movement|pir|occupancy)\b/,()=>ctx.motion==null?`Motion ${UV}.`:ctx.motion?"Motion detected.":"No motion."]].find(([r])=>h(r));
if(sen){say(sen[1]());continue}
if(h(/\b(?:diag(?:nostic)?s?|hardware|health|bme(?:280)?|mcp(?:23017)?|wi-?fi|signal|rssi|sensors?)\b/)){const b=[],a=h(/\b(?:diag|hardware|health)/),s=h(/\bsensors?\b/),bc=ctx.bmeConnected,ri=ctx.rssi,cs=v=>v===true?"connected":v===false?"not connected":"unknown";(a||s||h(/\bbme/))&&b.push(`BME280 is ${cs(bc)}`);(a||s||h(/\bmcp/))&&b.push(`MCP23017 is ${cs(ctx.mcpConnected)}`);(a||h(/\b(?:wi-?fi|signal|rssi)/))&&b.push(isN(ri)?`Wi-Fi ${ri>=-60?"strong":ri>=-70?"good":ri>=-80?"fair":"weak"} at ${ri<0?"minus "+Math.abs(Math.round(ri)):Math.round(ri)} decibels`:`Wi-Fi ${UV}`);s&&(bc===true&&isN(ctx.temp)&&b.push(`${ctx.temp.toFixed(1)} ${DC}`),bc===true&&isN(ctx.hum)&&b.push(`${Math.round(ctx.hum)} percent humidity`),b.push(`${isN(ctx.mq2)?`MQ-2 ${ctx.mq2.toFixed(2)} volts, `:""}${MQ}`));say(b.join(". ")+".");continue}
if(h(/^(?:status|room status|summary|report)$|\b(?:what(?:'s|s| is) (?:on|off)|which (?:switches|relays) are (?:on|off)|anything on)\b/)){const o=[],f=[];rl.forEach((v,x)=>v===true?o.push(ns[x]):v===false&&f.push(ns[x]));const k=o.length+f.length,uv=`Switch states ${UV}`,t=ctx.temp,bc=ctx.bmeConnected;if(h(/\boff\b/))say(!k?uv+".":f.length?`Off: ${jn(f)}.`:"All known on.");else if(h(/\bon\b/))say(!k?uv+".":o.length?`On: ${jn(o)}.`:"All switches off.");else{const p=[!k?uv:o.length?`On: ${jn(o)}`:"All switches off"];ctx.autoMode!=null&&p.push(`auto mode is ${ctx.autoMode?"on":"off"}`);bc===false?p.push("BME280 is not connected"):isN(t)&&p.push(`${t.toFixed(1)} ${DC}`);tm.length&&p.push(`${tm.length} timer${tm.length===1?"":"s"} active`);say(p.join(". ")+".")}continue}
const tgt=resT(c,ns),isQ=h(/^(?:is|are|check(?: the)?)\b/)||(hadQ&&!h(/\b(?:turn|switch|put|flip|toggle|kill|shut|power|can|could|would|will|please|let'?s)\b/));
if(isQ&&(tgt.xs.length||tgt.ab||tgt.oor)){say(tgt.oor?OOR:tgt.ab?askA(tgt.ab):(mem.lastRelays=[...tgt.xs],tgt.xs.map(x=>`${ns[x]} is ${rl[x]===true?"on":rl[x]===false?"off":UV}`).join(", ")+"."));continue}
if(tgt.oor||tgt.ab||tgt.bad){say(tgt.oor?OOR:tgt.ab?askA(tgt.ab):"Which switch to exclude?");continue}
const act=getAct(c);
if(act){if(tgt.all){act==="turn_on"?say(askAll("all_on")):act==="turn_off"?(aSw("turn_off"),sL(ALL,"all_off"),P("allOff")):say("I can turn all off or ask before all on.");continue}const own=tgt.xs.length?tgt.xs:tgt.pro?mem.lastRelays:[];const ef=pend&&pend.length&&sep==="and"?(own.length?[...new Set([...pend,...own])]:[...pend]):own;pend=null;if(!ef.length){P("which",{v:act.replace("_"," ")});continue}ef.forEach(x=>sw(x,act));sL(ef,act);const e=tgt.ex.length?` except ${nof(tgt.ex,ns)}`:"",n=tgt.ex.length&&ef.length===8-tgt.ex.length?"everything":nof(ef,ns);act==="toggle"?(ef.length===1&&rl[ef[0]]!==null?P("tog",{n,w:rl[ef[0]]?"off":"on"}):say(`Toggling ${n}.`)):P(act==="turn_on"?"on":"off",{n,e});continue}
if(tgt.xs.length){mem.lastRelays=[...tgt.xs];pend=pend?[...new Set([...pend,...tgt.xs])]:[...tgt.xs];continue}
P("fb");fbHit=true;
}
if(pend&&pend.length){mem.lastRelays=[...pend];say(`Turn ${nof(pend,ns)} on or off?`)}
const t1=a=>a.type==="switch"&&(a.action==="turn_on"||(a.action==="toggle"&&rl[a.idx]!==true));
if(Object.keys(neg).length&&sitU.length){const sup=sitU.filter(u=>neg[u.idx]);if(sup.length){actions=actions.filter(a=>!(a.type==="switch"&&neg[a.idx]&&sup.some(u=>u.idx===a.idx&&u.action===a.action)));sup.forEach(u=>rep[u.repIdx]=`Leaving ${ns[u.idx]} alone.`);mem.lastRelays=mem.lastRelays.filter(x=>!neg[x])}}
const tmOn=actions.filter(a=>a.type==="timer_set"&&a.action===1),tmSet=new Set();tmOn.forEach(a=>a.target===9?ALL.forEach(x=>tmSet.add(x)):tmSet.add(a.target-1));
if(needsConfirmation){actions=[];const p=mem.pendingConfirm;rep=[p&&p.type==="timer_all_on"?`Confirm all eight on in ${formatDuration(p.seconds)}?`:pick(mem,"askOn")]}else if(new Set(actions.filter(t1).map(a=>a.idx)).size===8){actions=[];rep=[askAll("all_on")]}else if(tmSet.size===8){actions=[];rep=[askAll("timer_all_on",tmOn[0].seconds)]}
return done(undefined,!(fbHit&&rep.length===1&&!actions.length&&!needsConfirmation));
}
const w=(rx)=>(t)=>rx.test(String(t??"").trim().toLowerCase().replace(/[.!?,;:।]+$/,""));
G.RyvoNLU={process,createMemory,parseDuration,formatDuration,encodeRoutine,decodeRoutine,routineToDraftSteps,draftStepsToWire,parseSchedule,parseRoutineSteps,describeSteps,describeRoutine,fmt12,daysDesc,byteLen,applyNodeClock,isConfirmWord:w(R_CFM),isCancelWord:w(R_CAN),ROUTINE_LIMITS:{steps:RT_STEPS,wait:RT_WAIT,len:RT_LEN,slots:RT_SLOTS}};
})(typeof globalThis!=="undefined"?globalThis:window);

/* --- june_lang.js --- */
((G)=>{
"use strict";
const BN_R=/[\u0980-\u09FF]/,HI_R=/[\u0900-\u097F]/;
const BND="০১২৩৪৫৬৭৮৯",HID="०१२३४५६७८९";
const DEF=["Light","Fan","Spare 3","Spare 4","Spare 5","Spare 6","Spare 7","Spare 8"];
const convDig=s=>s.replace(/[০-৯]/g,c=>String(BND.indexOf(c))).replace(/[०-९]/g,c=>String(HID.indexOf(c)));
const A=Array.isArray;
const U0="(?<![\\p{L}\\p{N}\\p{M}])",U1="(?![\\p{L}\\p{N}\\p{M}])";
const HI_LAT=new Set("kar karo kardo kariye kijiye chalu chaloo jalao jala jalado bujha bujhao bujhado band bandh bund mat nahi nahin batti pankha pankhaa sab sabkuch kaun kaunsa kitna kitne kahan kaha kab kyun kyo kaise yaad bhool radd mita routine banao bana banaiye subah raat shaam dopahar baje ghanta ghante minat minute minit sekand aadha adha dedh roj rozz pratidin somwar sombar mangalwar budhwar guruwar shukrawar shaniwar ravivar".split(" "));
const BN_LAT=new Set("koro kor korun chalu chaloo jalao jala nivo nivao nivhe neba nebhe bondho bondh mat bati baati batti pakha pakhha pakhi shob sob sobkichu koto kothay keno kemon mone bhule radd muchhe mucho muchai routine banao banaiye banan toiri sokal sokale raat sondha sondhe bikele dupure baje ghonta ghanti minit minut sekend aadha adha dedh roj protidin sombar mongolbar budhbar brihospotibar shukrobar shonibar robibar".split(" "));

function detect(text){
const t=String(text||"");
const bnN=(t.match(/[\u0980-\u09FF]/g)||[]).length,hiN=(t.match(/[\u0900-\u097F]/g)||[]).length;
if(bnN||hiN)return{lang:bnN>=hiN?"bn":"hi",script:"native"};
const toks=t.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);
let hi=0,bn=0;
for(const w of toks){if(HI_LAT.has(w))hi++;if(BN_LAT.has(w))bn++}
if(hi||bn)return{lang:bn>hi?"bn":hi>bn?"hi":"hi",script:"latin"};
return{lang:"en",script:"latin"};
}

const RP=(p,rep)=>[new RegExp(p,"gi"),rep];
const PH=[
// "চালু না বন্ধ" / "चालू ना बंद" questions use না/ना as "or", not negation.
// Rewrite them to a real "or" before the token dictionary maps নा -> don't.
RP(`${U0}((?:চালু|অন|অফ|বন্ধ|জ্বালা|নিভ|নেভ|বুঝ)(?:\\s*আছে)?)\\s*(?:না|na)\\s*((?:চালু|অন|অফ|বন্ধ|জ্বালা|নিভ|নেভ|বুঝ)(?:\\s*আছে)?)${U1}`,"$1 or $2"),
RP(`${U0}((?:चालू|ऑन|ऑफ़|ऑफ|बंद|जला|बुझ)(?:\\s*है)?)\\s*(?:ना|na)\\s*((?:चालू|ऑन|ऑफ़|ऑफ|बंद|जला|बुझ)(?:\\s*है)?)${U1}`,"$1 or $2"),
RP(`${U0}((?:on|off|chalu|chaloo|band|bandh|bund|bondho|bondh|nivo|nivao|jalao|jala)(?:\\s*(?:ache|hai))?)\\s*(?:na|nahi)\\s*((?:on|off|chalu|chaloo|band|bandh|bund|bondho|bondh|nivo|nivao|jalao|jala)(?:\\s*(?:ache|hai))?)${U1}`,"$1 or $2"),
RP(`${U0}(?:कितने?|kitne|kitna)\\s*(?:बजे|baje)${U1}`,"what time"),
RP(`${U0}(?:কটা|কয়টা|koto|koyta)\\s*(?:বাজে|baje)${U1}`,"what time"),
RP(`${U0}याद\\s*रख(?:ो|ना|िए|ूँ)${U1}|yaad rakh(?:na|o)?${U1}`,"remember"),
RP(`${U0}भूल\\s*जा(?:ओ|ना)?${U1}|bhool ja(?:o|na)?${U1}`,"forget"),
RP(`${U0}\u09AE\u09A8\u09C7\\s*\u09B0(?:\u0996\u09CB|\u09BE\u0996\u09CB|\u09BE\u0996\u09A8|\u09C7\u0996\u09CB)${U1}|mon\\s*e?\\s*rakho${U1}`,"remember"),
RP(`${U0}মনে\\s*আছে${U1}|mon\\s*ache${U1}`,"do you remember"),
RP(`${U0}ভুলে\\s*(?:যাও|জাও)${U1}|bhule\\s*ja(?:o)?${U1}`,"forget"),
RP(`${U0}(?:रूटीन|रूटिन|রুটিন|routine|rutine)\\s*(?:चलाओ|चलाना|চালাও|চালান|chalao)${U1}`,"run routine"),
RP(`(?:रूटीन|रूटिन|রুটিন|routine)\\s*(?:बनाओ|बना\\s*दो|बनाना|বানাও|বানান|বানিয়ে\\s*দাও|banao)\\s*([^-:,;]{2,40})`,(m,n)=>`create a routine called ${n.replace(/^[\s:,]+|[\s:]+$/g,"").trim()}`),
RP(`${U0}([^-:,;]{2,40}?)\\s*(?:रूटीन|रूटिन|রুটিন|routine)\\s*(?:बनाओ|बना\\s*दो|বানাও|বানান|banao)${U1}`,(m,n)=>`create a routine called ${n.trim()}`),
RP(`${U0}(?:सब\\s*कुछ|सबकुछ|सारे\\s*स्विच|সবকিছু|সব\\s*সুইচ|sab\\s*kuch|shob\\s*kichu)${U1}`,"everything"),
RP(`${U0}(?:आधा|aadha|adha)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti)${U1}`,"half an hour"),
RP(`${U0}(?:डेढ़|dedh|দেড়)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti)${U1}`,"90 minutes"),
RP(`${U0}(?:एक|ek|এক)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hour)${U1}`,"1 hour"),
RP(`${U0}(?:दो|দুই|dui)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hours)${U1}`,"2 hours"),
RP(`${U0}(?:तीन|teen|তিন|tin)\\s*(?:घंटे?|ghant[ae]?|ঘণ্টা?|ghonta|hours?)${U1}`,"3 hours"),
RP(`${U0}(?:दस|das|দশ|dosh)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)${U1}`,"10 minutes"),
RP(`${U0}(?:पांच|पाँच|paanch|panch|পাঁচ|panch)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)${U1}`,"5 minutes"),
RP(`${U0}(?:पंद्रह|pandrah|পনেরো|ponero)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"15 minutes"),
RP(`${U0}(?:बीस|bees|বিশ|bish)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"20 minutes"),
RP(`${U0}(?:तीस|tees|ত্রিশ|trish|tis)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"30 minutes"),
RP(`${U0}(?:पैंतालीस|paintalis|পঁয়তাল্লিশ|ponyatalish)\\s*(?:मिनट|minat|মিনিট|minutes?)${U1}`,"45 minutes"),
RP(`${U0}(\\d+)\\s*(?:घंटे?|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hours?|hrs?)\\s*(?:के\\s*)?(?:बाद|baad|পরে?|pore|por)${U1}`,"in $1 hours"),
RP(`${U0}(\\d+)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)\\s*(?:के\\s*)?(?:बाद|baad|পরে?|pore|por)${U1}`,"in $1 minutes"),
RP(`${U0}(\\d+)\\s*(?:मिनट|minat|মিনিট|minutes?|mins?)\\s*में${U1}`,"in $1 minutes"),
RP(`${U0}(\\d+)\\s*(?:सेकंड|sekand|সেকেন্ড|seconds?|secs?)\\s*(?:बाद|baad|পরে?|pore|por)${U1}`,"in $1 seconds"),
RP(`${U0}(?:रात|शाम|दोपहर|raat|shaam|dopahar|রাত|সন্ধ্যা|দুপুর|বিকেল)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা|baje)?`,(m,h,mm)=>`at ${h}:${mm||"00"} pm`),
RP(`${U0}(?:सुबह|भोर|subah|সকাল|ভোর|sokal?e?)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা|baje)?`,(m,h,mm)=>`at ${h}:${mm||"00"} am`),
RP(`${U0}(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা)\\s*(?:रात|शाम|raat|রাত|সন্ধ্যা)`,(m,h,mm)=>`at ${h}:${mm||"00"} pm`),
RP(`${U0}(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা)\\s*(?:सुबह|subah|সকাল)`,(m,h,mm)=>`at ${h}:${mm||"00"} am`),
RP(`${U0}(?:रोज|रोज़|प्रतिदिन|हर\\s*रोज|roj|pratidin|রোজ|প্রতিদিন)${U1}`,"every day"),
RP(`${U0}(?:सप्ताह\\s*के?\\s*दिन|हफ़्ते\\s*के?\\s*दिन|weekdays)${U1}`,"weekdays"),
RP(`${U0}(?:वीकेंड|सप्ताहांत|উইকেন্ড|weekends?)${U1}`,"weekends"),
];

const EXACT={};
const PRE={};
const add=(map,src,dst)=>{src.split("|").forEach(k=>{map[k]=dst})};
add(EXACT,"लाइट|লাইট|बत्ती|बत्ति|बल्ब|বাতি|বাল্ব|light|lite|batti|bati|baati|bulb","light");
add(EXACT,"पंखा|पंखी|फ्यान|ফ্যান|পাখা|পাখি|fan|pankha|pankhha|pakha|pakhha|pakhi","fan");
add(EXACT,"चालू|चालु|चलाओ|चला|ऑन|অন|চালু|on|chalu|chaloo","on");
add(EXACT,"बंद|ऑफ|অফ|বন্ধ|off|band|bandh|bund|bondho|bondh","off");
add(EXACT,"और|aur","and");
add(EXACT,"আর|এবং|তথা|ar|ebong","and");
add(EXACT,"ওটা|এটা|সেটা|ওটাকে|এটাকে|ota|oita|eita","it");
add(EXACT,"इसे|उसे|इसको|उसको|isko|usko|ise","it");
add(EXACT,"क्या|किस|কী|কি|kya","what");
add(EXACT,"है|हैं|আছে|ache|hai|hain","is");
add(EXACT,"कौन|কোন|কোনটা|kaun|kon","which");
add(EXACT,"कितने|कितना|কত|koto|kitna|kitne","how much");
add(EXACT,"कहाँ|कहां|কোথায়|kothay|kahan|kaha","where");
add(EXACT,"क्यों|কেন|keno|kyun|kyo","why");
add(EXACT,"कब|কখন|kab|kokhon","when");
add(EXACT,"कैसे|কেমন|kemon|kaise","how");
add(EXACT,"मत|mat","don't");
add(EXACT,"नहीं|नही|ना|না|nahi|nahin|na","don't");
add(EXACT,"सब|सबकुछ|सारे|সব|সবকিছু|sab|sob|shob|sabkuch","everything");
add(EXACT,"समय|टाइम|সময়|টাইম|time","time");
add(EXACT,"तापमान|তাপমাত্রা|temperature","temperature");
add(EXACT,"नमी|আর্দ্রতা|humidity","humidity");
add(EXACT,"स्टेटस|हालत|स्थिति|স্ট্যাটাস|অবস্থা|status","status");
add(EXACT,"गैस|গ্যাস|gas","gas");
add(EXACT,"मोशन|हलचल|নড়াচড়া|মোশন|motion","motion");
add(EXACT,"रूटीन|रूटिन|রুটিন|routine|rutine","routine");
add(EXACT,"सुबह|ভোর|subah","am");
add(EXACT,"रात|রাত|raat","pm");
add(EXACT,"शाम|सन्ध्यা|shaam","pm");
add(EXACT,"दोपहर|দুপুর|dupur|dopahar","pm");
add(EXACT,"बिकेल|bikele","pm");
add(EXACT,"सोमवार|सोम|সোমবার|সোম|somwar|sombar|monday","monday");
add(EXACT,"मंगलवार|मंगल|মঙ্গলবার|মঙ্গল|mongolbar|tuesday","tuesday");
add(EXACT,"बुधवार|बुध|বুধবার|বুধ|budhwar|budhbar|wednesday","wednesday");
add(EXACT,"गुरुवार|गुरु|बृहस्पतिवार|बृहस्पति|বৃহস্পতিবার|বৃহস্পতি|guruwar|thursday","thursday");
add(EXACT,"शुक्रवार|शुक्र|শুক্রবার|শুক্র|shukrawar|shukrobar|friday","friday");
add(EXACT,"शनिवार|शनि|শনিবার|শনি|shaniwar|shonibar|saturday","saturday");
add(EXACT,"रविवार|रवि|রবিবার|রবি|ravivar|ravibar|sunday","sunday");
add(EXACT,"करो|कर|कीजिए|करें|करना|करदो|कि|করো|কর|করুন|করেন|কোরো|কোর|করে|karo|kar|kardo|kariye|kijiye|koro|kor|korun|chalao|ki|কি","");
add(EXACT,"दाओ|दे|dao|de|dawa","");
add(EXACT,"जलाओ|जला|জ্বালাও|জ্বালা|জ্বালান|jalao|jala","on");
add(EXACT,"बुझाओ|बुझा|বুঝাও|বুঝা|নিভাও|নিভা|নিভিয়ে|নেভা|nivao|nivo|nivhe|neba|bujhao|bujha","off");
add(EXACT,"চালাও|চালান","on");
add(EXACT,"बनाओ|बना|बनाना|बनाइए|বানাও|বানান|বানা|তৈরি|banao|bana|banaiye|toiri","create");
add(EXACT,"मिटाओ|मिटा|মুছে|মুছো|মিটা|mitao|mucho|muchhe","delete");
add(EXACT,"रद्द|রদ্দ|radd","cancel");
add(EXACT,"थाक|থাক|thak|thaak","cancel");
add(EXACT,"দেখাও|dekhao|dikha","show");
add(EXACT,"बताओ|बता|বলো|batao|bolo","tell");
add(EXACT,"लिस्ट|লিস্ট|list","list");
add(EXACT,"टॉगल|টগল|toggle","toggle");
add(PRE,"जला|ज्बाल|জ্বাল","on");
add(PRE,"बुझा|बुझ|বুঝা|নিভ|নেভ","off");

function mapTok(w){
if(!w)return w;
const lw=w.toLowerCase();
if(EXACT[lw]!==undefined)return EXACT[lw];
for(const k in PRE){if(k.length>=3&&lw.startsWith(k))return PRE[k]}
return null;
}

// Mask configured switch names (case-insensitive, Unicode word bounds) so
// the dictionary below never translates a word the user chose as a name.
// e.g. a switch renamed to "পাখি" must reach the NLU as "পাখি", not "fan".
function nameMask(t,names){
const uniq=[...new Set((A(names)?names:[]).map(n=>String(n||"").trim().toLowerCase()).filter(Boolean))].sort((a,b)=>b.length-a.length);
if(!uniq.length||!t)return null;
const esc=s=>s.replace(/[.*+?^${}()|[\]\\]/g,"\\$&");
const pairs=[];
for(const n of uniq){
const re=new RegExp(`(?<![\\p{L}\\p{N}\\p{M}])${esc(n)}(?![\\p{L}\\p{N}\\p{M}])`,"giu");
t=t.replace(re,()=>{const s=`\uE000${pairs.length}\uE001`;pairs.push([s,n]);return s});
}
return pairs.length?{t,restore:x=>{for(const[s,n]of pairs)x=x.split(s).join(n);return x}}:null;
}

function toEnglish(raw,names){
let t=String(raw||"").trim();
if(!t)return null;
t=convDig(t);
const mask=nameMask(t,names);
if(mask)t=mask.t;
for(const[re,rep]of PH)t=typeof rep==="function"?t.replace(re,rep):t.replace(re,rep);
const parts=t.split(/(\s+)/);
const out=[];
for(let i=0;i<parts.length;i++){
const seg=parts[i];
if(!seg.trim()){out.push(seg);continue}
const m=/^([^\p{L}\p{N}\p{M}]*)([\s\S]*?)([^\p{L}\p{N}\p{M}]*)$/u.exec(seg);
const core=m?m[2]:seg;
const e1=m?m[1]:"",e2=m?m[3]:"";
let rep=mapTok(core);
if(rep===null)rep=BN_R.test(core)||HI_R.test(core)?core:core.toLowerCase();
out.push(e1+rep+e2);
}
t=out.join("").replace(/\s+/g," ").trim();
t=t.replace(/(?:^|(?<=\s))(?:am|pm)\s+(\d{1,2})(?::(\d{2}))?(?=\s|$)/g,(m,a,h,mm)=>`${h}:${mm||"00"} ${a}`);
t=t.replace(/\bwhat\s+(on|off)\s+is\b/gi,"what is $1");
if(mask)t=mask.restore(t);
return t||null;
}

function metaOf(t){
const h=r=>r.test(t);
return{
on:h(/\bon\b/),off:h(/\boff\b/),toggle:h(/\btoggle\b/),
everything:h(/\beverything\b|\ball\b/),
neg:h(/\bdon'?t\b/),remember:h(/\bremember\b/),forget:h(/\bforget\b/),
memList:h(/\bmemor|do you remember/),
status:h(/\bstatus\b/)||h(/\bwhat (?:is|are)?\s*on\b/)||h(/\bwhat(?:'s| is) on\b/),
onOffQ:h(/\b(?:on|off)\b[^?;!.]*\bor\b[^?;!.]*\b(?:on|off)\b/)&&h(/\?/),
time:h(/\bwhat time\b|\bthe time\b|^time$/),
question:h(/\b(?:where|what|which|how|who|why)\b/),
routine:h(/\broutine/),create:h(/\bcreate\b/),run:h(/\brun\b/),del:h(/\bdelete\b/),stop:h(/\b(?:stop|cancel)\b/),
routineList:h(/\broutine/)&&(h(/\blist\b|\bshow\b|\btell\b|\bwhat\b|\bwhich\b|\bhow many\b/))&&!h(/\bcreate\b|\brun\b|\bdelete\b|\bstop\b/),
onOff:h(/\b(?:on|off)\b/)
};
}

const T_HI={
on:["{n} चालू कर दिया।","ठीक है, {n} चालू।","{n} अब चालू है।"],
off:["{n} बंद कर दिया।","ठीक है, {n} बंद।","{n} अब बंद है।"],
tog:["{n} टॉगल कर दिया।","{n} की स्थिति बदल दी।"],
allOff:["सब बंद कर दिया।","सब कुछ बंद।"],
askOn:["क्या मैं सब आठों स्विच चालू कर दूँ?","सब आठ चालू करने हैं? हाँ कहें।"],
doneOn:["सब आठों चालू कर दिए।"],
tAOnD:["सब आठों स्विच {d} में चालू होंगे।"],
canC:["कोई बात नहीं, कुछ नहीं छुआ।","रद्द कर दिया।"],
exp:["बहुत देर हो गई, कुछ नहीं किया।"],
neg:["छोड़ दिया, कुछ नहीं छुआ।","जैसा था वैसा ही रहने दिया।"],
which:["कौन सा स्विच?","किसे चालू या बंद करूँ?"],
tSet:["{n} {a} हो जाएगा {d} में।","{d} में {n} {a}।"],
tCan:["टाइमर रद्द कर दिया।","टाइमर हटा दिया।"],
time:["अभी समय {t} है।","समय {t} हुआ।"],
fb:["मैं समझ नहीं पाया। जैसे: पंखा चालू करो, लाइट बंद करो।"],
statusAll:["सारे स्विच बंद हैं।"],
statusOn:["चालू: {l}।"],
statusUn:["स्विच की स्थिति पता नहीं।"],
memAdd:["याद रख लिया: {t}।","ठीक है, याद रखूँगा: {t}।"],
memDel:["भूल गया।","मिटा दिया।"],
memNone:["अभी कुछ याद नहीं है। याद रखो कहें, मैं रख लूँगा।"],
memList:["मुझे {n} बातें याद हैं: {l}।"],
memRecall:["आपने कहा था: {t}।","मेरी याद से: {t}।"],
rSaved:["रूटीन '{n}' सेव कर दिया: {s}।"],
rSched:" यह {d} {t} को चलेगा।",
rRun:["रूटीन '{n}' चालू कर दिया।"],
rDel:["रूटीन '{n}' हटा दिया।"],
rStop:["रूटीन रोक दिया।"],
rNoStop:["कोई रूटीन नहीं चल रहा।"],
rList:["आपकी {n} रूटीन: {l}।"],
rNone:["अभी कोई रूटीन नहीं है। रूटीन बनाओ कहें या Settings में जोड़ें।"],
made:["मैं जून हूँ। मुझे अरित्र साहा ने बनाया, जो 'हृक' कहलाते हैं।","मेरे निर्माता अरित्र साहा हैं, जो 'हृक' नाम से जाने जाते हैं।"],
secret:"पासवर्ड, पिन या कीज़ कुछ भी मैं याद नहीं रखती।",
voiceMissing:"(इस फ़ोन में हिंदी आवाज़ नहीं है, इसलिए यह जवाब बोल नहीं पाऊँगी।)",
confirmBtn:"सभी 8 चालू करें",cancelBtn:"रद्द करें",confirmBtnT:"सभी 8 शेड्यूल करें",
and:"और",every:"रोज़",wk:"हफ़्ते के दिन",we:"वीकेंड",
days:["सोम","मंगल","बुध","गुरु","शुक्र","शनि","रवि"],
hr:"घंटा",hrs:"घंटे",min:"मिनट",sec:"सेकंड",
slot:["भोर","सुबह","दोपहर","शाम","रात"],
wait:"रुको",alloff:"सब बंद",
toStr:{on:"चालू",off:"बंद"}
};
const T_BN={
on:["{n} চালু করলাম।","ঠিক আছে, {n} চালু।","{n} এখন চালু।"],
off:["{n} বন্ধ করলাম।","ঠিক আছে, {n} বন্ধ।","{n} এখন বন্ধ।"],
tog:["{n} টগল করলাম।","{n} এর অবস্থা বদলে দিলাম।"],
allOff:["সব বন্ধ করলাম।","সবকিছু বন্ধ।"],
askOn:["সব ৮টা সুইচ চালু করব?","সব আটটা চালু করতে বলো?"],
doneOn:["সব আটটা চালু করলাম।"],
tAOnD:["সব আটটা সুইচ {d} পরে চালু হবে।"],
canC:["ঠিক আছে, কিছু করিনি।","বাতিল করলাম।"],
exp:["অনেক দেরি হয়ে গেছে, কিছু করিনি।"],
neg:["ছেড়ে দিলাম, কিছু ছুঁচি না।","যেমন ছিল তেমনই রাখলাম।"],
which:["কোন সুইচ?","কোনটা চালু বা বন্ধ করব?"],
tSet:["{d} পরে {n} {a} হবে।","{n} {a} হবে {d} পরে।"],
tCan:["টাইমার বাতিল করলাম।","টাইমার মুছে দিলাম।"],
time:["এখন সময় {t}।","সময় হয়েছে {t}।"],
fb:["বুঝতে পারিনি। যেমন: পাখা চালু করো, লাইট বন্ধ করো।"],
statusAll:["সব সুইচ বন্ধ।"],
statusOn:["চালু: {l}।"],
statusUn:["সুইচের অবস্থা জানি না।"],
memAdd:["মনে রাখলাম: {t}।","ঠিক আছে, মনে রাখব: {t}।"],
memDel:["ভুলে গেলাম।","মুছে দিলাম।"],
memNone:["এখনো কিছু মনে নেই। 'মনে রেখো' বললে রেখে দেব।"],
memList:["আমার {n} টা কথা মনে আছে: {l}।"],
memRecall:["তুমি বলেছিলে: {t}।","আমার মনে পড়ছে: {t}।"],
rSaved:["রুটিন '{n}' সেভ করলাম: {s}।"],
rSched:" এটা {d} {t} এ চলবে।",
rRun:["রুটিন '{n}' চালু করলাম।"],
rDel:["রুটিন '{n}' মুছে দিলাম।"],
rStop:["রুটিন থামিয়ে দিলাম।"],
rNoStop:["কোনো রুটিন চলছে না।"],
rList:["তোমার {n} টা রুটিন: {l}।"],
rNone:["এখনো কোনো রুটিন নেই। 'রুটিন বানাও' বলো বা Settings এ যোগ করো।"],
made:["আমি জুন। আমাকে বানিয়েছেন অরিত্র সাহা, যিনি 'হৃক' নামে পরিচিত।","আমার নির্মাতা অরিত্র সাহা, যিনি 'হৃক' নামে পরিচিত।"],
secret:"পাসওয়ার্ড, পিন বা কি কিছুই আমি মনে রাখি না।",
voiceMissing:"(এই ফোনে বাংলা ভয়েস নেই, তাই এই উত্তরটা পড়ে শোনাতে পারছি না।)",
confirmBtn:"সব ৮টি চালু করো",cancelBtn:"বাতিল",confirmBtnT:"সব ৮টি শিডিউল করো",
and:"এবং",every:"রোজ",wk:"সপ্তাহের দিনগুলো",we:"উইকেন্ড",
days:["সোম","মঙ্গল","বুধ","বৃহঃ","শুক্র","শনি","রবি"],
hr:"ঘণ্টা",hrs:"ঘণ্টা",min:"মিনিট",sec:"সেকেন্ড",
slot:["ভোর","সকাল","দুপুর","বিকেল","রাত"],
wait:"অপেক্ষা",alloff:"সব বন্ধ",
toStr:{on:"চালু",off:"বন্ধ"}
};

const vc={};
const T_of=l=>l==="hi"?T_HI:T_BN;
function pickL(l,k){const a=T_of(l)[k];vc[l+k]=((vc[l+k]??-1)+1)%a.length;return a[vc[l+k]]}
const fill=(s,p)=>s.replace(/\{(\w+)\}/g,(_,x)=>p&&p[x]!==undefined?p[x]:"");
function numL(n,l){n=String(n);return l==="bn"?n.replace(/\d/g,d=>BND[+d]):l==="hi"?n.replace(/\d/g,d=>HID[+d]):n}
function formatDur(sec,l){
const T=T_of(l),n=Math.max(0,Math.round(+sec||0));
const p=[];
const h=Math.floor(n/3600),m=Math.floor((n%3600)/60),s=n%60;
if(h)p.push(`${numL(h,l)} ${h===1?T.hr:T.hrs}`);
if(m)p.push(`${numL(m,l)} ${T.min}`);
if(!p.length)p.push(`${numL(s,l)} ${T.sec}`);
return p.join(" ");
}
function daysDescL(d,l){
const T=T_of(l);
if(d==null||d===127)return T.every;
if(d===31)return T.wk;
if(d===96)return T.we;
const o=[];
for(let i=0;i<7;i++)if(d&(1<<i))o.push(T.days[i]);
return o.join(", ");
}
function fmt12L(t,l){
const[h,m]=t.split(":").map(Number);
const T=T_of(l);
const slot=h<5?4:h<12?1:h<16?2:h<19?3:4;
const h12=h%12||12;
return`${T.slot[slot]} ${numL(String(h12),l)}:${numL(String(m).padStart(2,"0"),l)}`;
}
const jnL=(xs,l)=>{const T=T_of(l);return xs.length<2?xs[0]||"":xs.length<3?`${xs[0]} ${T.and} ${xs[1]}`:`${xs.slice(0,-1).join(", ")} ${T.and} ${xs[xs.length-1]}`};
const namesOf=ctx=>A(ctx&&ctx.names)&&ctx.names.length===8?ctx.names:[...DEF];
const nmOf=(ctx,i)=>String((namesOf(ctx)[i]||DEF[i]||"").trim())||`Switch ${i+1}`;
function describeStepsL(steps,ctx,l){
const T=T_of(l);
return steps.map(s=>s.wait?`${formatDur(s.wait,l)} ${T.wait}`:s.ch===0?T.alloff:`${nmOf(ctx,s.ch-1)} ${T.toStr[s.act?"on":"off"]}`).join(", ");
}

function creatorQ(t){
return/किसने[\s\S]*?बनाया|तुम्हें\s*किसने\s*बनाया|(?:तुम्हारे?|अपने)\s*(?:मालिक|निर्माता|सृष्टिकर्ता)|किसने\s*बनाई|কে\s*তোমাকে\s*বানিয়েছে|তোমার\s*(?:নির্মাতা|স্রষ্টা)|kisne\s*banaya|tumhe\s*kisne\s*banaya|tomake\s*ke\s*banie?c?he|ke\s*tomake\s*banie?c?he|tomar\s*(?:nirmata|sroshtha|maker)|who\s+made\s+you/i.test(t);
}
function confirmW(t,l){
const s=t.trim();
if(l==="hi")return/^(?:हाँ|हां|हाँ\s*जी|जी|हाँ\s*करो|हाँ\s*कर\s*दो|कर\s*दो|करदो|ओके|ओक|ठीक\s*है|चलो|हाँ\s*ज़रूर|yes|ok|okay|haan|han|kardo|theek|chalo)[\s।!.,]*$/i.test(s);
return/^(?:হ্যাঁ|হাঁ|হ্যাঁ\s*করো|হ্যাঁ\s*করে\s*দাও|করো|করে\s*দাও|ঠিক\s*আছে|আচ্ছা|ওকে|হ্যাঁ\s*জি|yes|ok|okay|hyye|hyan|koro|kore\s*dao|thik\s*ache|achha)[\s।!.,]*$/i.test(s);
}
function cancelW(t,l){
const s=t.trim();
if(l==="hi")return/^(?:नहीं|नही|ना|ना\s*ना|मत\s*करो|मत\s*कर|रद्द|रद्द\s*करो|छोड़ो|नो|no|nahi|nahin|na|mat\s*karo|cancel|radd|chhodo)[\s।!.,]*$/i.test(s);
return/^(?:না|না\s*না|না\s*থাক|থাক|মানা|মানা\s*করো|বাদ\s*দাও|রদ্দ|রদ্দ\s*করো|নো|no|na|na\s*thak|thak|mana|bad\s*dao|cancel)[\s।!.,]*$/i.test(s);
}

const MEMCUT=[
new RegExp(`${U0}\u092F\u093E\u0926\\s*\u0930\u0916(?:\u094B|\u0928\u093E|\u093F\u094F|\u0942\u0901)${U1}|yaad\\s*rakh(?:na|o)?${U1}|${U0}\u09AE\u09A8\u09C7\\s*\u09B0(?:\u0996\u09CB|\u09BE\u0996\u09CB|\u09BE\u0996\u09A8|\u09C7\u0996\u09CB)${U1}|mon\\s*e?\\s*rakho${U1}`,"i"),
new RegExp(`${U0}remember(?:\\s+(?:that|this|it))?${U1}`,"i"),
];
function memTextRaw(raw){
for(const re of MEMCUT){
const m=re.exec(raw);
if(m)return raw.slice(m.index+m[0].length).replace(/^[\s,:;।-]+/,"").trim()||null;
}
return null;
}

function recallFrom(ctx,raw,norm){
const mem=A(ctx&&ctx.memories)?ctx.memories.map(x=>String(x||"").trim()).filter(x=>x):[];
if(!mem.length)return null;
const strip=t=>t.toLowerCase().replace(/(?:\b|(?<=[\s]))(?:where|what|which|how|who|why|is|are|the|a|an|my|me|did|i|you|do|does|know|tell|about|it|hai|hain|ache|kya|ki|kothay|kahan|है|कहाँ|আছে|কী|কোথায়)\b/g," ");
for(const src of[raw,norm]){
const toks=strip(src).split(/[^\p{L}\p{N}\p{M}]+/u).filter(w=>w&&w.length>=3);
if(!toks.length)continue;
let best=-1,bs=0;
mem.forEach((x,i)=>{const xl=x.toLowerCase();let sc=0;toks.forEach(w=>{xl.includes(w)&&sc++});if(sc>bs){bs=sc;best=i}});
if(best>=0)return mem[best];
}
return null;
}

function render(out,meta,ctx,lang){
const T=T_of(lang),l=lang;
const F=(k,p)=>fill(pickL(l,k),p);
if(meta&&meta.creator)return{text:pickL(l,"made"),confirmLabel:"",cancelLabel:""};
if(out.needsConfirmation){
const pc=out.memory&&out.memory.pendingConfirm;
if(pc&&pc.type==="timer_all_on")return{text:F("tAOnD",{d:formatDur(pc.seconds,l)}),confirmLabel:T.confirmBtnT,cancelLabel:T.cancelBtn};
return{text:F("askOn"),confirmLabel:T.confirmBtn,cancelLabel:T.cancelBtn};
}
const acts=A(out&&out.actions)?out.actions:[];
const reps=[];
const sw={},al=[];
for(const a of acts){
if(a.type==="switch"){(sw[a.action]=sw[a.action]||[]).push(a.idx)}
else if(a.type==="all_switches"){al.push(a.action)}
else if(a.type==="memory_add")reps.push(F("memAdd",{t:meta&&meta.memTextRaw?meta.memTextRaw:a.text}));
else if(a.type==="memory_del")reps.push(F("memDel")+(ctx&&A(ctx.memories)&&ctx.memories[a.idx]?` (${ctx.memories[a.idx]})`:""));
else if(a.type==="memory_del_last")reps.push(F("memDel")+(ctx&&A(ctx.memories)&&ctx.memories.length?` (${ctx.memories[ctx.memories.length-1]})`:""));
else if(a.type==="routine_save")reps.push(F("rSaved",{n:a.name,s:describeStepsL(a.steps||[],ctx,l)})+(a.time?fill(T.rSched,{d:daysDescL(a.days,l),t:fmt12L(a.time,l)}):""));
else if(a.type==="routine_run")reps.push(F("rRun",{n:ctx&&A(ctx.routines)&&ctx.routines[a.slot]?String(ctx.routines[a.slot].name||""):""}));
else if(a.type==="routine_delete")reps.push(F("rDel",{n:ctx&&A(ctx.routines)&&ctx.routines[a.slot]?String(ctx.routines[a.slot].name||""):""}));
else if(a.type==="routine_stop")reps.push(F("rStop"));
else if(a.type==="timer_set")reps.push(F("tSet",{n:a.target===9?(l==="hi"?"सब":"সব"):nmOf(ctx,a.target-1),a:a.action?T.toStr.on:T.toStr.off,d:formatDur(a.seconds,l)}));
else if(a.type==="timer_cancel"||a.type==="timer_cancel_all")reps.push(F("tCan"));
}
for(const k of["turn_on","turn_off","toggle"]){
const xs=sw[k]||[];
if(xs.length)reps.push(F(k==="toggle"?"tog":k==="turn_on"?"on":"off",{n:jnL(xs.map(x=>nmOf(ctx,x)),l)}));
}
for(const a of al){
if(a==="turn_off")reps.push(F("allOff"));
else if(a==="turn_on")reps.push(F("doneOn"));
}
if(reps.length)return{text:reps.join(" "),confirmLabel:"",cancelLabel:""};
if(meta){
if(meta.confirmMapped)return{text:meta.confirmMapped==="yes"?F("exp"):F("canC"),confirmLabel:"",cancelLabel:""};
if(meta.time){
const now=ctx&&ctx.now instanceof Date?ctx.now:new Date();
const h=now.getHours(),m=now.getMinutes();
const t12=`${numL(String(h%12||12),l)}:${numL(String(m).padStart(2,"0"),l)} ${h>=12?"PM":"AM"}`;
return{text:F("time",{t:t12}),confirmLabel:"",cancelLabel:""};
}
if(meta.memList){
const mem=(ctx&&ctx.memories||[]).map(x=>String(x||"").trim()).filter(x=>x);
if(!mem.length)return{text:F("memNone"),confirmLabel:"",cancelLabel:""};
return{text:F("memList",{n:numL(mem.length,l),l:mem.slice(0,10).map((x,i)=>`${numL(i+1,l)}) ${x}`).join("; ")}),confirmLabel:"",cancelLabel:""};
}
if(meta.recall&&meta.recallText)return{text:F("memRecall",{t:meta.recallText}),confirmLabel:"",cancelLabel:""};
if(meta.status||meta.onOffQ){
// onOffQ: "লাইট চালু আছে না বন্ধ?"-style on/off-or questions (B4).
const rl=ctx&&A(ctx.relays)&&ctx.relays.length===8?ctx.relays:Array(8).fill(null);
const on=[];let known=0;
rl.forEach((v,i)=>{if(v===true)on.push(nmOf(ctx,i));if(v===true||v===false)known++});
if(!known)return{text:F("statusUn"),confirmLabel:"",cancelLabel:""};
return{text:on.length?F("statusOn",{l:jnL(on,l)}):F("statusAll"),confirmLabel:"",cancelLabel:""};
}
if(meta.routineList){
const rt=(ctx&&ctx.routines||[]).filter(r=>r);
if(!rt.length)return{text:F("rNone"),confirmLabel:"",cancelLabel:""};
return{text:F("rList",{n:numL(rt.length,l),l:rt.map(r=>r.name).join(", ")}),confirmLabel:"",cancelLabel:""};
}
if(meta.stop&&meta.routine)return{text:F("rNoStop"),confirmLabel:"",cancelLabel:""};
if(meta.neg)return{text:F("neg"),confirmLabel:"",cancelLabel:""};
if(meta.onOff)return{text:F("which"),confirmLabel:"",cancelLabel:""};
}
if(out.handled)return{text:out.reply,confirmLabel:"",cancelLabel:""};
return{text:F("fb"),confirmLabel:"",cancelLabel:""};
}

function route(raw,ctx){
const d=detect(raw);
const base={lang:d.lang,script:d.script};
const mem=ctx&&ctx.memory;
if(mem&&mem.pendingConfirm){
// single yes/no words (native or Latin) may not be detectable; try both languages.
// English-detected words the engine already handles stay on the English path.
const t2=String(raw||"").trim().toLowerCase().replace(/[.!?,;:\u0964]+$/,"");
// R_CFM/R_CAN live inside june_nlu.js's IIFE, so the engine exposes its
// exact confirm/cancel word lists for this guard (bug B3: typeof checks on
// those consts were always "undefined", so English "yes"/"no" replies came
// back in Hindi or Bengali).
const enH=typeof G!=="undefined"&&G.RyvoNLU&&typeof G.RyvoNLU.isConfirmWord==="function"?G.RyvoNLU.isConfirmWord(t2):false,enC=typeof G!=="undefined"&&G.RyvoNLU&&typeof G.RyvoNLU.isCancelWord==="function"?G.RyvoNLU.isCancelWord(t2):false;
if(!(d.lang==="en"&&(enH||enC))){
for(const l of["hi","bn"]){
if(confirmW(raw,l))return{lang:l,script:d.script,text:"yes",meta:{confirmMapped:"yes"}};
if(cancelW(raw,l))return{lang:l,script:d.script,text:"cancel",meta:{confirmMapped:"cancel"}};
}
}
}
if(d.lang==="en")return{...base,text:String(raw||"").trim(),meta:null};
if(creatorQ(raw))return{...base,text:"who made you",meta:{creator:true}};
const norm=toEnglish(raw,namesOf(ctx));
if(!norm)return{...base,text:null,meta:null};
const m=metaOf(norm);
if(m.remember)m.memTextRaw=memTextRaw(raw)||norm.replace(/^.*?\bremember\b(?:\s+(?:that|this|it))?[\s,:]*/,"").trim();
if(m.question&&!m.on&&!m.off&&!m.everything&&!m.remember&&!m.forget&&!m.routine&&!m.status&&!m.neg&&!m.time&&!m.memList){
const rc=recallFrom(ctx,raw,norm);
if(rc){m.recall=true;m.recallText=rc}
}
return{...base,text:norm,meta:m};
}

G.RyvoLang={detect,toEnglish,metaOf,render,route,creatorQ,confirmW,cancelW,formatDur,daysDescL,fmt12L,numL,voiceNote:l=>T_of(l).voiceMissing,secretRefusal:l=>l==="hi"?T_HI.secret:l==="bn"?T_BN.secret:"I won't store passwords or keys in my memory.",CREATOR:"Aritra Saha (Hrik)"};
})(typeof globalThis!=="undefined"?globalThis:window);

/* --- ryvo_memory.js --- */
((G) => {
  "use strict";

  const KEY = "ryvo_june_memories";
  const MAX_MEMORIES = 50;
  const MAX_CHARS = 300;

  // Credential-like content June must never store (passwords, keys, tokens...).
  // Plain household words like "my keys are in the drawer" stay allowed.
  // B13: a bare "pass" is only refused when digits follow soon after
  // ("my pass is 1234"), so "pass the salt" and "boarding pass" stay allowed.
  const SECRET_RX = new RegExp(
    [
      "\\bpass\\s*words?\\b",
      "\\bpass\\s*codes?\\b",
      "\\bpass\\s*phrases?\\b",
      "\\bpasswd\\b",
      "\\bpwd\\b",
      "\\bpw\\b",
      "\\bpass\\b[^.!?]{0,30}\\d{3,}",
      "\\bpasscode\\b",
      "\\bpassphrase\\b",
      "\\bcredential\\w*\\b",
      "\\bapi[\\s-]?key\\b",
      "\\bsecret\\s+key\\b",
      "\\bprivate\\s+key\\b",
      "\\bssh[\\s-]?key\\b",
      "\\bpgp[\\s-]?key\\b",
      "\\baccess[\\s-]?key\\b",
      "\\bencryption[\\s-]?key\\b",
      "\\btoken\\b",
      "\\botp\\b",
      "\\bpin\\s*(?:code|number|no)?\\b",
      "\\bauth\\s*key\\b",
      "\\bbearer\\b",
      "-----begin",
      "\\bsk-[a-z0-9]{16,}\\b",
      "\\bghp_[a-z0-9]{20,}\\b",
      "\\baka[a-z0-9]{16,}\\b",
      // Bengali / Hindi
      "\u09aa\u09be\u09b8\u0993\u09df\u09be\u09b0\u09cd\u09a1",
      "\u09aa\u09be\u09b8\u0993\u09af\u09bc\u09be\u09b0\u09a1",
      "\u09aa\u09be\u09b8\u0993\u09af\u09bc\u09be\u09b0\u09cd\u09a1",
      "\u09aa\u09be\u0989\u09df\u09be\u09b0\u09a1",
      "\u09aa\u09be\u09b6\u0993\u09df\u09be\u09b0\u09a1",
      "\u092a\u093e\u0938\u0935\u0930\u094d\u0921",
      "\u092a\u093e\u0938\u0935\u0930\u094d\u0921",
      "\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u0940",
      "\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u0940",
      "\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u093c\u0940",
      "\u0915\u0941\u0902\u091c\u0940\\s*(?:\u0939\u0948|\u0939\u0948\u0902)?\\s*(?:\u092a\u093e\u0938\u0935\u0930\u094d\u0921|\u0917\u0941\u092a\u094d\u0924)",
      "\u09aa\u09bf\u09a8\\s*(?:\u0995\u09cb\u09a1|\u09a8\u09ae\u09cd\u09ac\u09b0|\u09a8\u09ae\u09cd\u09ac\u09b0\u09c7\u09b0)",
      "\u09aa\u09bf\u09a8\\s*(?:\u0915\u094b\u0921|\u0928\u0902\u092c\u0930|\u0928\u0902\u092c\u0930)",
    ].join("|"),
    "iu"
  );

  function isSecretText(raw) {
    const s = String(raw || "");
    if (!s.trim()) return false;
    return SECRET_RX.test(s);
  }

  function cleanText(raw) {
    return String(raw || "")
      .replace(/[\u0000-\u001f\u007f]/g, " ")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, MAX_CHARS);
  }

  function create(opts) {
    const o = opts && typeof opts === "object" ? opts : {};
    const storage =
      "storage" in o ? o.storage : typeof G.localStorage !== "undefined" ? G.localStorage : null;
    let lastError = "";

    function load() {
      if (!storage || typeof storage.getItem !== "function") return [];
      let raw = "";
      try {
        raw = String(storage.getItem(KEY) || "");
      } catch {
        return [];
      }
      if (!raw) return [];
      try {
        const arr = JSON.parse(raw);
        if (!Array.isArray(arr)) return [];
        return arr
          .filter((x) => x && typeof x === "object" && typeof x.text === "string" && x.text.trim())
          .map((x) => ({ text: cleanText(x.text), at: Number.isFinite(x.at) ? x.at : 0 }))
          .slice(-MAX_MEMORIES);
      } catch {
        return [];
      }
    }

    function persist(list) {
      if (!storage || typeof storage.setItem !== "function") {
        lastError = "Browser storage is unavailable.";
        return false;
      }
      try {
        const val = JSON.stringify(list.slice(-MAX_MEMORIES));
        storage.setItem(KEY, val);
        if (storage.getItem(KEY) !== val) {
          lastError = "Browser did not keep the memory.";
          return false;
        }
        return true;
      } catch (err) {
        lastError =
          err && err.name === "QuotaExceededError"
            ? "Browser storage is full."
            : "Browser blocked saving the memory.";
        return false;
      }
    }

    function add(raw) {
      const text = cleanText(raw);
      if (!text) return { ok: false, reason: "empty" };
      if (isSecretText(text)) return { ok: false, reason: "secret" };
      const list = load();
      if (list.length >= MAX_MEMORIES) return { ok: false, reason: "full" };
      list.push({ text, at: Date.now() });
      if (!persist(list)) return { ok: false, reason: "error", error: lastError };
      return { ok: true, text, list };
    }

    function removeAt(idx) {
      const list = load();
      const i = Number.isInteger(idx) ? idx : parseInt(idx, 10);
      if (!Number.isInteger(i) || i < 0 || i >= list.length) return { ok: false, reason: "missing" };
      const removed = list.splice(i, 1)[0];
      if (!persist(list)) return { ok: false, reason: "error", error: lastError };
      return { ok: true, text: removed.text, list };
    }

    function removeLast() {
      const list = load();
      if (!list.length) return { ok: false, reason: "missing" };
      return removeAt(list.length - 1);
    }

    function editAt(idx, raw) {
      const text = cleanText(raw);
      if (!text) return { ok: false, reason: "empty" };
      if (isSecretText(text)) return { ok: false, reason: "secret" };
      const list = load();
      const i = Number.isInteger(idx) ? idx : parseInt(idx, 10);
      if (!Number.isInteger(i) || i < 0 || i >= list.length) return { ok: false, reason: "missing" };
      list[i] = { text, at: Date.now() };
      if (!persist(list)) return { ok: false, reason: "error", error: lastError };
      return { ok: true, text, list };
    }

    function clear() {
      if (!storage || typeof storage.removeItem !== "function") return true;
      try {
        storage.removeItem(KEY);
        return true;
      } catch {
        return false;
      }
    }

    return { load, add, removeAt, removeLast, editAt, clear, isSecretText, get lastError() { return lastError; } };
  }

  G.RyvoMemory = { create, isSecretText, MAX_MEMORIES, MAX_CHARS };
})(typeof globalThis !== "undefined" ? globalThis : window);

/* --- ryvo_voice.js --- */
(() => {
"use strict";

const KEY = "ryvo_voice_prefs";
const PREVIEW_TEXT = "Hi, I'm June. Ready whenever you need me.";
const wr = (p) => new RegExp(`(?:^|[^a-z0-9])(${p})(?:$|[^a-z0-9])`, "i");
const NAT_RE = wr("natural|neural|online|enhanced|wavenet|premium|siri|studio|journey|chirp");
const NET_RE = wr("network");
const CMP_RE = wr("compact");
const IN_RE = wr("neerja|prabhat|rishi|veena|heera|lekha|swara|kavya|isha|ananya");
const NOV_RE = wr("zarvox|albert|bubbles|bad news|bahh|bells|boing|cellos|deranged|good news|hysterical|jester|organ|princess|ralph|superstar|trinoids|whisper|wobble|junior|kathy|fred|grandma|grandpa|eddy|flo|reed|rocko|sandy|shelley|eloquence");
const INV_RE = /[\u200B-\u200F\u202A-\u202E\u2060-\u206F\u20E3\uFE00-\uFE0F\uFEFF]/g;
const SYM_RE = /[\p{Extended_Pictographic}\u{1F000}-\u{1FAFF}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u{E0020}-\u{E007F}\u2190-\u21FF\u2500-\u27BF\u2B00-\u2BFF©®™•·‣⁃◦§¶†‡]/gu;
const ACRO = [
  [/\bMQ-?2\b/gi, "M Q 2"], [/\bBME-?280\b/gi, "B M E 280"], [/\bMCP-?23017\b/gi, "M C P 2 3 0 1 7"],
  [/\bESP-?32\b/gi, "E S P 32"], [/\bOTA\b/gi, "O T A"], [/\bJUNE\b/g, "June"],
];
const REG = { gb: 10, au: 8, us: 6 };

const isFn = (v) => typeof v === "function";
const isObj = (v) => !!(v && typeof v === "object");
const str = (v) => (typeof v === "string" ? v : "");
const lc = (a, b) => a.localeCompare(b);
const safe = (f) => { try { return f(); } catch { return undefined; } };
const snum = (n) => (n[0] === "-" ? `minus ${n.slice(1)}` : n);
const clamp = (v, lo, hi, fb) => {
  if (v == null || v === "" || typeof v === "boolean") return fb;
  const n = Number(v);
  return Number.isFinite(n) ? (n < lo ? lo : n > hi ? hi : n) : fb;
};

function applyPrefs(dst, src) {
  if (!isObj(src)) return;
  if ("voiceURI" in src) dst.voiceURI = str(src.voiceURI);
  if ("rate" in src) dst.rate = clamp(src.rate, 0.6, 1.6, dst.rate);
  if ("pitch" in src) dst.pitch = clamp(src.pitch, 0.7, 1.4, dst.pitch);
  if ("muted" in src) dst.muted = Boolean(src.muted);
}

function rankVoices(voices) {
  if (!Array.isArray(voices) || !voices.length) return [];
  const seen = new Map();
  for (const v of voices) {
    if (!isObj(v)) continue;
    const voiceURI = str(v.voiceURI);
    const name = str(v.name).trim();
    const lang = str(v.lang).trim();
    const localService = !!v.localService;
    const nl = lang.replace(/_/g, "-").toLowerCase();
    const isEnIn = nl === "en-in" || nl.startsWith("en-in-");
    const isEn = isEnIn || nl === "en" || nl.startsWith("en-");
    const meta = `${name} ${voiceURI}`;
    const isNatural = NAT_RE.test(meta), novel = NOV_RE.test(name), rem = localService ? 0 : 1;
    const net = NET_RE.test(meta) ? 1 : 0, cmp = CMP_RE.test(meta) ? -10 : 0;
    const score = isEnIn
      ? (novel ? 80 : 300 + (isNatural ? 100 : 0) + (IN_RE.test(name) ? 40 : 0) + rem * 20 + net * 10 + cmp)
      : isEn
        ? (novel ? 50 : 120 + (isNatural ? 80 : 0) + (REG[nl.slice(3, 5)] || 2) + rem * 12 + net * 6 + cmp)
        : (isNatural ? 5 : 0) + rem * 2;
    const key = voiceURI.trim() || `${name.toLowerCase()}\0${nl}`;
    const entry = { voiceURI, name, lang, localService, isEnIn, isNatural, score, raw: v };
    const prev = seen.get(key);
    if (!prev || score > prev.score) seen.set(key, entry);
  }
  return [...seen.values()].sort((a, b) =>
    b.score - a.score || lc(a.name, b.name) || lc(a.lang, b.lang) || lc(a.voiceURI, b.voiceURI)
  );
}

function sanitizeForSpeech(text) {
  if (text == null) return "";
  let s = String(text);
  if (!s.trim()) return "";
  s = s.replace(INV_RE, "")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .replace(SYM_RE, " ")
    .replace(/<[-=]+>?|[-=]+>/g, " ")
    .replace(/(\d)\s*[–—]\s*(\d)/g, "$1 to $2")
    .replace(/\s*[–—]\s*/g, ", ")
    .replace(/…/g, ".")
    .replace(/[*_`#~]+/g, " ")
    .replace(/(-?\d+(?:\.\d+)?)\s*°\s*[fF](?![a-zA-Z])/g, (_, n) => `${snum(n)} degrees Fahrenheit`)
    .replace(/(-?\d+(?:\.\d+)?)\s*°\s*(?:[cC](?![a-zA-Z]))?/g, (_, n) => `${snum(n)} degrees`)
    .replace(/(-?\d+(?:\.\d+)?)\s*%/g, (_, n) => `${snum(n)} percent`)
    .replace(/(\d+(?:\.\d+)?)\s*[vV](?![a-zA-Z0-9])/g, (_, n) => `${n} ${+n === 1 ? "volt" : "volts"}`)
    .replace(/(?:^|(?<=[\s(,;:/]))(-?\d+(?:\.\d+)?)\s*dBm(?![a-zA-Z0-9])/gi, (_, n) => `${snum(n)} decibels`)
    .replace(/(\d+(?:\.\d+)?)\s*hPa(?![a-zA-Z0-9])/gi, "$1 hectopascals")
    .replace(/(?:^|(?<=[\s(,;:/]))(\d+(?:\.\d+)?)\s*s(?![a-zA-Z0-9'-])/g, (m, n) =>
      !/\s/.test(m) && /^(?:1[89]\d0|20\d0)s$/.test(m) ? m : `${n} ${+n === 1 ? "second" : "seconds"}`);
  for (const [re, rep] of ACRO) s = s.replace(re, rep);
  return s.replace(/[°%()[\]{}|\\/<>^+=@]/g, " ")
    .replace(/\s+-\s+/g, ", ")
    .replace(/\s+:\s+/g, " ")
    .replace(/\s+([.,!?;:])/g, "$1")
    .replace(/([,;:])(?:\s*[,;:])+/g, "$1")
    .replace(/\s+/g, " ")
    .replace(/^[\s,;:\-.!?]+|[\s,;:\-]+$/g, "");
}

function create(opts) {
  const o = isObj(opts) ? opts : {};
  const store = "storage" in o ? o.storage : safe(() => globalThis.localStorage);
  const syn = "synth" in o ? o.synth : safe(() => globalThis.speechSynthesis);
  const prefs = {
    voiceURI: "",
    rate: clamp(o.defaultRate, 0.6, 1.6, 0.98),
    pitch: clamp(o.defaultPitch, 0.7, 1.4, 1.02),
    muted: false,
  };
  if (store && isFn(store.getItem)) applyPrefs(prefs, safe(() => JSON.parse(store.getItem(KEY) || "null")));

  const save = () => store && isFn(store.setItem) && safe(() => store.setItem(KEY, JSON.stringify(prefs)));
  const isSupported = () => !!(syn && isFn(syn.speak) && isFn(syn.cancel) && isFn(syn.getVoices) && isFn(safe(() => globalThis.SpeechSynthesisUtterance)));
  const getVoices = () => (syn && isFn(syn.getVoices) ? safe(() => rankVoices(syn.getVoices())) || [] : []);
  const getSelectedVoice = () => {
    const l = getVoices();
    return l.length ? (prefs.voiceURI && l.find((v) => v.voiceURI === prefs.voiceURI)) || l[0] : null;
  };
  const stop = () => { if (syn && isFn(syn.cancel)) safe(() => syn.cancel()); };
  const getPrefs = () => ({ ...prefs });

  const langOf = (v) => str(v && v.lang).replace(/_/g, "-").toLowerCase();
  const voiceForLang = (tag) => {
    const want = str(tag).replace(/_/g, "-").toLowerCase();
    if (!want) return null;
    const base = want.split("-")[0];
    const list = getVoices();
    const match = (p) => list.filter((v) => langOf(v).startsWith(p));
    return match(want)[0] || (base !== want ? match(base)[0] : null) || null;
  };
  const hasVoiceFor = (tag) => !!voiceForLang(tag);

  function onVoicesChange(cb) {
    if (!isFn(cb)) return () => {};
    const call = (l) => safe(() => cb(l));
    const init = getVoices();
    if (init.length) call(init);
    if (!syn) return () => {};
    const fn = () => call(getVoices());
    if (isFn(syn.addEventListener)) {
      try { syn.addEventListener("voiceschanged", fn); } catch { return () => {}; }
      return () => safe(() => isFn(syn.removeEventListener) && syn.removeEventListener("voiceschanged", fn));
    }
    if ("onvoiceschanged" in syn) {
      const prev = syn.onvoiceschanged;
      let on = true;
      const wrap = function (e) { if (isFn(prev)) safe(() => prev.call(this, e)); if (on) fn(); };
      try { syn.onvoiceschanged = wrap; } catch { return () => {}; }
      return () => { on = false; safe(() => { if (syn.onvoiceschanged === wrap) syn.onvoiceschanged = prev || null; }); };
    }
    return () => {};
  }

  function setPrefs(partial) {
    const wasMuted = prefs.muted;
    applyPrefs(prefs, partial);
    save();
    if (!wasMuted && prefs.muted) stop();
    return getPrefs();
  }

  function speak(text, force = false, langTag = null) {
    if ((!force && prefs.muted) || !isSupported()) return false;
    const clean = sanitizeForSpeech(text);
    if (!clean) return false;
    stop();
    try {
      const utt = new globalThis.SpeechSynthesisUtterance(clean);
      let sel = null;
      if (langTag) {
        sel = voiceForLang(langTag);
        if (!sel) return false;
      } else {
        sel = getSelectedVoice();
      }
      if (sel && sel.raw) utt.voice = sel.raw;
      utt.lang = sel && sel.lang ? sel.lang.replace(/_/g, "-") : (langTag || "en-IN");
      utt.rate = prefs.rate;
      utt.pitch = prefs.pitch;
      syn.speak(utt);
      return true;
    } catch {
      return false;
    }
  }

  return { isSupported, getVoices, getSelectedVoice, onVoicesChange, getPrefs, setPrefs, speak, preview: () => speak(PREVIEW_TEXT, true), stop, hasVoiceFor, voiceForLang };
}

globalThis.RyvoVoice = { create, rankVoices, sanitizeForSpeech, PREVIEW_TEXT };
})();

/* --- ryvo_gemini.js --- */
((G) => {
  "use strict";

  const KEY_STORE = "ryvo_gemini_key";
  const MODEL_STORE = "ryvo_gemini_model";
  const DEFAULT_MODEL = "gemini-3.1-flash-lite";
  const BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models";
  const TIMEOUT_MS = 12000;
  const MAX_HISTORY = 6; // 3 user/assistant turns
  const MAX_HIST_CHARS = 360;
  const MAX_TOOL_CALLS = 8;
  const MAX_TOOL_ROUNDS = 2;

  const ALLOWED_TOOLS = Object.freeze([
    "set_switch",
    "all_off",
    "get_status",
    "set_timer",
    "cancel_timer",
  ]);

  const TOOL_DECLARATIONS = Object.freeze([
    {
      name: "set_switch",
      description:
        "Turn a single room switch (channel 1 to 8) on or off. Never use this to turn all 8 switches on at once without user confirmation.",
      parameters: {
        type: "OBJECT",
        properties: {
          channel: {
            type: "INTEGER",
            description: "Switch channel number from 1 to 8.",
          },
          state: {
            type: "STRING",
            enum: ["on", "off"],
            description: "Target switch state: 'on' or 'off'.",
          },
        },
        required: ["channel", "state"],
      },
    },
    {
      name: "all_off",
      description: "Turn off all 8 room switches immediately.",
      parameters: {
        type: "OBJECT",
        properties: {},
      },
    },
    {
      name: "get_status",
      description:
        "Read current room switch states, sensor availability, auto mode, and active ESP32 timers.",
      parameters: {
        type: "OBJECT",
        properties: {},
      },
    },
    {
      name: "set_timer",
      description:
        "Schedule an ESP32 countdown timer (1 to 86400 seconds) to turn a switch or all switches on or off. Target 9 means all 8 switches.",
      parameters: {
        type: "OBJECT",
        properties: {
          target: {
            type: "INTEGER",
            description: "1 to 8 for a single switch, or 9 for all 8 switches.",
          },
          state: {
            type: "STRING",
            enum: ["on", "off"],
            description: "State to apply when the countdown ends: 'on' or 'off'.",
          },
          seconds: {
            type: "INTEGER",
            description: "Countdown duration in whole seconds (1 to 86400).",
          },
        },
        required: ["target", "state", "seconds"],
      },
    },
    {
      name: "cancel_timer",
      description: "Cancel a single switch timer (1 to 8) or all active timers (9).",
      parameters: {
        type: "OBJECT",
        properties: {
          target: {
            type: "INTEGER",
            description: "1 to 8 for a single switch timer, or 9 to cancel all timers.",
          },
        },
        required: ["target"],
      },
    },
  ]);

  function isPlainObj(v) {
    return !!(v && typeof v === "object" && !Array.isArray(v));
  }

  function isIntInRange(v, lo, hi) {
    return typeof v === "number" && Number.isInteger(v) && v >= lo && v <= hi;
  }

  function hasOnlyKeys(obj, allowed) {
    return Object.keys(obj).every((k) => allowed.includes(k));
  }

  function validateToolCall(call) {
    if (!isPlainObj(call) || typeof call.name !== "string") {
      return { ok: false, error: "Malformed tool call." };
    }
    const name = call.name;
    if (!ALLOWED_TOOLS.includes(name)) {
      return { ok: false, error: `Tool '${name}' is not permitted.` };
    }
    const args = call.args === undefined ? {} : call.args;
    if (!isPlainObj(args)) {
      return { ok: false, error: "Tool arguments must be an object." };
    }

    if (name === "set_switch") {
      if (!hasOnlyKeys(args, ["channel", "state"])) {
        return { ok: false, error: "Unexpected arguments for set_switch." };
      }
      if (!isIntInRange(args.channel, 1, 8)) {
        return { ok: false, error: "channel must be an integer from 1 to 8." };
      }
      if (args.state !== "on" && args.state !== "off") {
        return { ok: false, error: "state must be 'on' or 'off'." };
      }
      return {
        ok: true,
        call: { name, args: { channel: args.channel, state: args.state } },
      };
    }

    if (name === "all_off") {
      if (!hasOnlyKeys(args, [])) {
        return { ok: false, error: "all_off takes no arguments." };
      }
      return { ok: true, call: { name, args: {} } };
    }

    if (name === "get_status") {
      if (!hasOnlyKeys(args, [])) {
        return { ok: false, error: "get_status takes no arguments." };
      }
      return { ok: true, call: { name, args: {} } };
    }

    if (name === "set_timer") {
      if (!hasOnlyKeys(args, ["target", "state", "seconds"])) {
        return { ok: false, error: "Unexpected arguments for set_timer." };
      }
      if (!isIntInRange(args.target, 1, 9)) {
        return { ok: false, error: "target must be an integer from 1 to 9." };
      }
      if (args.state !== "on" && args.state !== "off") {
        return { ok: false, error: "state must be 'on' or 'off'." };
      }
      if (!isIntInRange(args.seconds, 1, 86400)) {
        return { ok: false, error: "seconds must be an integer from 1 to 86400." };
      }
      if (args.target === 9 && args.state === "on") {
        return {
          ok: false,
          needsConfirmation: { type: "timer_all_on", seconds: args.seconds },
          error: "Turning all 8 switches on requires on-screen user confirmation.",
        };
      }
      return {
        ok: true,
        call: {
          name,
          args: { target: args.target, state: args.state, seconds: args.seconds },
        },
      };
    }

    if (name === "cancel_timer") {
      if (!hasOnlyKeys(args, ["target"])) {
        return { ok: false, error: "Unexpected arguments for cancel_timer." };
      }
      if (!isIntInRange(args.target, 1, 9)) {
        return { ok: false, error: "target must be an integer from 1 to 9." };
      }
      return { ok: true, call: { name, args: { target: args.target } } };
    }

    return { ok: false, error: "Tool not permitted." };
  }

  function validateToolBatch(rawCalls) {
    if (!Array.isArray(rawCalls)) {
      return { ok: false, validCalls: [], rejected: [], needsConfirmation: null };
    }
    if (rawCalls.length > MAX_TOOL_CALLS) {
      return {
        ok: false,
        validCalls: [],
        rejected: [{ name: "batch", error: `Too many tool calls (max ${MAX_TOOL_CALLS}).` }],
        needsConfirmation: null,
      };
    }

    const validCalls = [];
    const rejected = [];
    let needsConfirmation = null;

    for (const c of rawCalls) {
      const res = validateToolCall(c);
      if (res.ok) {
        validCalls.push(res.call);
      } else {
        rejected.push({ name: c && c.name ? String(c.name) : "unknown", error: res.error });
        if (res.needsConfirmation && !needsConfirmation) {
          needsConfirmation = res.needsConfirmation;
        }
      }
    }

    // Batch-level safety gate: block turning all 8 switches ON via 8 individual calls
    const onSet = new Set();
    for (const vc of validCalls) {
      if (vc.name === "set_switch" && vc.args.state === "on") {
        onSet.add(vc.args.channel);
      }
    }
    if (onSet.size === 8) {
      needsConfirmation = { type: "all_on" };
      const kept = validCalls.filter((vc) => !(vc.name === "set_switch" && vc.args.state === "on"));
      return {
        ok: false,
        validCalls: kept,
        rejected: [
          ...rejected,
          { name: "all_on_gate", error: "Turning all 8 switches on requires on-screen user confirmation." },
        ],
        needsConfirmation,
      };
    }

    // Batch-level safety gate: block scheduling all 8 switches ON via 8 timer calls
    const tmOn = validCalls.filter((vc) => vc.name === "set_timer" && vc.args.state === "on");
    const tmSet = new Set();
    for (const vc of tmOn) {
      if (vc.args.target === 9) {
        for (let ch = 1; ch <= 8; ch++) tmSet.add(ch);
      } else {
        tmSet.add(vc.args.target);
      }
    }
    if (tmSet.size === 8) {
      needsConfirmation = { type: "timer_all_on", seconds: tmOn[0].args.seconds };
      const kept = validCalls.filter((vc) => !(vc.name === "set_timer" && vc.args.state === "on"));
      return {
        ok: false,
        validCalls: kept,
        rejected: [
          ...rejected,
          { name: "timer_all_on_gate", error: "Scheduling all 8 switches on requires on-screen user confirmation." },
        ],
        needsConfirmation,
      };
    }

    return { ok: rejected.length === 0 && !needsConfirmation, validCalls, rejected, needsConfirmation };
  }

  function sanitizeModelId(raw) {
    const s = String(raw || "").trim();
    return /^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$/.test(s) ? s : DEFAULT_MODEL;
  }

  function safeStorageCall(fn) {
    try {
      return fn();
    } catch {
      return undefined;
    }
  }

  function buildSystemInstruction(ctx) {
    const names = Array.isArray(ctx && ctx.names) ? ctx.names : [];
    const mapping = names.map((n, i) => `Channel ${i + 1}: ${String(n || "").slice(0, 22)}`).join(", ");
    const nowStr = ctx && ctx.now instanceof Date ? ctx.now.toString() : "";
    const memories = Array.isArray(ctx && ctx.memories) ? ctx.memories.filter((x) => typeof x === "string" && x.trim()) : [];
    const routines = Array.isArray(ctx && ctx.routines) ? ctx.routines.filter((r) => r && r.name) : [];
    const memText = memories.length
      ? `Things the user asked you to remember (saved in their browser): ${memories.slice(0, 8).map((m) => String(m).slice(0, 120)).join(" | ")}.`
      : "";
    const rtText = routines.length
      ? `Routines the user set up on the device: ${routines.slice(0, 6).map((r) => `${String(r.name).slice(0, 24)}${r.time ? ` (runs ${r.time})` : " (manual)"}`).join(", ")}. You cannot change or run routines; only the user can, from the app.`
      : "";
    return [
      "You are June, a warm, brief, natural room assistant made by Aritra Saha, who goes by Hrik.",
      "Reply in 1 to 3 short plain sentences. Never use emojis, markdown, asterisks, or bullet lists because your replies are read aloud.",
      "You can chat naturally about anything.",
      "Always reply in the same language the user used. If they wrote Hindi or Bengali in native script, reply in that script. If they wrote Hinglish or Banglish (Latin-script Hindi or Bengali), reply in that language using its native script (Devanagari or Bengali).",
      "For room control, you only have the declared functions: set_switch (1-8), all_off, get_status, set_timer, cancel_timer.",
      "Never claim to have changed a switch or timer unless a function call returned ok true.",
      "You cannot change app settings, names, voice settings, API keys, auto mode thresholds, Wi-Fi, or OTA.",
      "You cannot save, change, or delete the user's memories or routines; those are handled locally on their device. Just refer to them naturally when relevant.",
      "If the user asks to turn all 8 switches on (now or with a timer), do not try to bypass confirmation by calling set_switch 8 times. Tell them to tap the on-screen confirmation button.",
      "The MQ-2 gas voltage sensor is an uncalibrated indicator only, not a safety alarm, and controls nothing. Missing sensors must be described as not connected.",
      mapping ? `Current switch labels: ${mapping}.` : "",
      nowStr ? `Local phone time: ${nowStr}.` : "",
      memText,
      rtText,
    ]
      .filter(Boolean)
      .join(" ");
  }

  function mapHttpError(status, bodyText) {
    const lower = String(bodyText || "").toLowerCase();
    if (status === 401 || status === 403 || (status === 400 && (lower.includes("api_key_invalid") || lower.includes("api key")))) {
      return "Your Gemini API key was rejected. Check or replace it in AI settings.";
    }
    if (status === 429) {
      return "Gemini free-tier rate limit reached. Wait a moment and try again. Local switch commands still work.";
    }
    if (status === 404) {
      return "That Gemini model ID was not found. Check the model setting in AI settings.";
    }
    if (status >= 500) {
      return "Gemini is temporarily unavailable. Try again shortly. Local switch commands still work.";
    }
    return `Gemini returned an error (${status}). Local switch commands still work.`;
  }

  function create(opts) {
    const o = opts || {};
    const storage = "storage" in o ? o.storage : (typeof localStorage !== "undefined" ? localStorage : null);
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof fetch === "function" ? fetch.bind(G) : null);
    let history = [];
    let aiState = "off"; // off | saved | connected | error
    let lastStorageError = "";
    // Serialized chat turns: two in-flight requests share this closure's
    // history, so concurrent chats must not interleave (R4). Each caller
    // still gets its own result. Local NLU commands never call chat() and
    // are never blocked by this queue.
    let chatQueue = Promise.resolve();

    function getKey() {
      if (!storage) return "";
      return String(safeStorageCall(() => storage.getItem(KEY_STORE)) || "").trim();
    }

    function setKey(raw) {
      const k = String(raw || "").trim();
      lastStorageError = "";
      if (!storage) {
        lastStorageError = "Browser storage is unavailable.";
        return false;
      }
      if (!k) {
        removeKey();
        return true;
      }
      try {
        storage.setItem(KEY_STORE, k);
        if (storage.getItem(KEY_STORE) !== k) {
          lastStorageError = "Browser did not keep the API key.";
          return false;
        }
        aiState = "saved";
        return true;
      } catch (err) {
        lastStorageError = err && err.message ? err.message : "Browser blocked saving the API key.";
        return false;
      }
    }

    function removeKey() {
      history = [];
      aiState = "off";
      lastStorageError = "";
      if (!storage) return true;
      try {
        storage.removeItem(KEY_STORE);
        return storage.getItem(KEY_STORE) === null;
      } catch (err) {
        lastStorageError = err && err.message ? err.message : "Could not remove saved key.";
        return false;
      }
    }

    function getModel() {
      if (!storage) return DEFAULT_MODEL;
      return sanitizeModelId(safeStorageCall(() => storage.getItem(MODEL_STORE)) || DEFAULT_MODEL);
    }

    function setModel(raw) {
      const m = sanitizeModelId(raw);
      lastStorageError = "";
      if (storage) {
        try {
          storage.setItem(MODEL_STORE, m);
          if (storage.getItem(MODEL_STORE) !== m) {
            lastStorageError = "Browser did not keep the model choice.";
          }
        } catch (err) {
          lastStorageError = err && err.message ? err.message : "Browser blocked saving the model choice.";
        }
      }
      return m;
    }

    function getAiStatus() {
      if (!hasKey()) return "off";
      return aiState === "off" ? "saved" : aiState;
    }

    function getLastStorageError() {
      return lastStorageError;
    }

    function hasKey() {
      return getKey().length > 0;
    }

    function clearHistory() {
      history = [];
    }

    function getHistory() {
      return history.map((h) => ({ role: h.role, text: h.text }));
    }

    function setHistory(entries) {
      if (!Array.isArray(entries)) {
        history = [];
        return;
      }
      history = entries
        .filter((h) => h && (h.role === "user" || h.role === "model") && typeof h.text === "string" && h.text.trim())
        .map((h) => ({ role: h.role, text: h.text.trim().slice(0, MAX_HIST_CHARS) }))
        .slice(-MAX_HISTORY);
    }

    function pushHistory(role, text) {
      const clean = String(text || "").trim().slice(0, MAX_HIST_CHARS);
      if (!clean) return;
      history.push({ role, text: clean });
      if (history.length > MAX_HISTORY) {
        history = history.slice(history.length - MAX_HISTORY);
      }
    }

    async function callApi(key, model, contents, systemText) {
      if (!fetchFn) {
        throw new Error("Network requests are not available in this browser.");
      }
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(`${BASE_URL}/${encodeURIComponent(model)}:generateContent`, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": key,
          },
          body: JSON.stringify({
            systemInstruction: { parts: [{ text: systemText }] },
            contents,
            tools: [{ functionDeclarations: TOOL_DECLARATIONS }],
            generationConfig: {
              temperature: 0.6,
              maxOutputTokens: 220,
            },
          }),
          signal: ctrl ? ctrl.signal : undefined,
        });
        const text = await res.text();
        if (!res.ok) {
          throw new Error(mapHttpError(res.status, text));
        }
        let data;
        try {
          data = JSON.parse(text);
        } catch {
          throw new Error("Received an unreadable response from Gemini.");
        }
        return data;
      } catch (err) {
        if (err && err.name === "AbortError") {
          throw new Error("Gemini took too long to respond. Local switch commands still work.");
        }
        if (err && err.message && /^(Your Gemini API key|Gemini free-tier|That Gemini model|Gemini is temporarily|Gemini returned|Received an unreadable|Network requests)/.test(err.message)) {
          throw err;
        }
        throw new Error("Could not reach Gemini. Check your internet connection. Local switch commands still work.");
      } finally {
        if (timer) clearTimeout(timer);
      }
    }

    function chat(userText, ctx, runTool) {
      const p = chatQueue.then(() => doChat(userText, ctx, runTool));
      chatQueue = p.catch(() => {});
      return p;
    }

    async function doChat(userText, ctx, runTool) {
      const msg = String(userText || "").trim().slice(0, 400);
      if (!msg) return { ok: false, error: "Say or type a message first.", reply: "", needsConfirmation: null };
      const key = getKey();
      if (!key) {
        return {
          ok: false,
          error: "No Gemini API key saved.",
          reply: "Add your free Gemini API key in AI settings to chat about anything.",
          needsConfirmation: null,
        };
      }
      const model = getModel();
      const systemText = buildSystemInstruction(ctx);

      const contents = history.map((h) => ({
        role: h.role,
        parts: [{ text: h.text }],
      }));
      contents.push({ role: "user", parts: [{ text: msg }] });

      let pendingConfirm = null;
      let finalReply = "";
      let toolErrors = [];

      try {
        for (let round = 0; round <= MAX_TOOL_ROUNDS; round++) {
          const data = await callApi(key, model, contents, systemText);
          const cand = data && Array.isArray(data.candidates) ? data.candidates[0] : null;
          const modelContent = cand && cand.content && Array.isArray(cand.content.parts) ? cand.content : null;
          if (!modelContent) {
            finalReply = "I did not get a clear reply back. Could you try asking that differently?";
            break;
          }

          const fnCalls = modelContent.parts
            .filter((p) => p && isPlainObj(p.functionCall))
            .map((p) => p.functionCall);
          const textParts = modelContent.parts
            .filter((p) => p && typeof p.text === "string")
            .map((p) => p.text.trim())
            .filter(Boolean);

          if (fnCalls.length === 0) {
            finalReply = textParts.join(" ").trim() || "Done.";
            break;
          }

          // Preserve full candidate content verbatim (keeps Gemini 3.x thoughtSignature intact!)
          contents.push(modelContent);

          const batch = validateToolBatch(fnCalls);
          if (batch.needsConfirmation && !pendingConfirm) {
            pendingConfirm = batch.needsConfirmation;
          }

          // If batch triggered all-ON confirmation, execute ZERO tool calls from that batch
          const fnResponses = [];
          if (batch.needsConfirmation) {
            for (const fc of fnCalls) {
              fnResponses.push({
                functionResponse: {
                  name: typeof fc.name === "string" ? fc.name : "unknown",
                  response: {
                    ok: false,
                    needs_user_confirmation: true,
                    message: "Do not execute. Ask the user to tap the on-screen confirmation button to turn all 8 switches on.",
                  },
                },
              });
            }
            contents.push({ role: "user", parts: fnResponses });
            const dText = G.RyvoNLU && G.RyvoNLU.formatDuration
              ? G.RyvoNLU.formatDuration(batch.needsConfirmation.seconds)
              : `${batch.needsConfirmation.seconds} seconds`;
            finalReply = batch.needsConfirmation.type === "timer_all_on"
              ? `Turning all 8 switches on in ${dText} needs your confirmation. Tap the button below.`
              : "Turning all 8 switches on needs your confirmation. Tap the button below.";
            break;
          }

          for (let i = 0; i < fnCalls.length; i++) {
            const raw = fnCalls[i];
            const check = validateToolCall(raw);
            if (!check.ok) {
              fnResponses.push({
                functionResponse: {
                  name: typeof raw.name === "string" ? raw.name : "unknown",
                  response: { ok: false, error: check.error },
                },
              });
              toolErrors.push(check.error);
              continue;
            }
            let execRes;
            try {
              execRes = await runTool(check.call);
            } catch (err) {
              execRes = { ok: false, error: err && err.message ? err.message : "Action failed." };
            }
            if (!execRes || execRes.ok === false) {
              toolErrors.push((execRes && execRes.error) || "Action failed.");
            }
            fnResponses.push({
              functionResponse: {
                name: check.call.name,
                response: execRes || { ok: false, error: "No result." },
              },
            });
          }

          if (round === MAX_TOOL_ROUNDS) {
            finalReply = toolErrors.length
              ? `Something went wrong. ${toolErrors[0]}`
              : (textParts.join(" ").trim() || "All set.");
            break;
          }

          // Use role "user" for functionResponse parts per Gemini REST v1beta spec
          contents.push({ role: "user", parts: fnResponses });
        }
      } catch (err) {
        aiState = "error";
        const emsg = err && err.message ? err.message : "Could not reach Gemini.";
        return { ok: false, error: emsg, reply: emsg, needsConfirmation: pendingConfirm };
      }

      aiState = "connected";
      pushHistory("user", msg);
      pushHistory("model", finalReply);
      return {
        ok: true,
        reply: finalReply,
        needsConfirmation: pendingConfirm,
        error: null,
      };
    }

    return {
      getKey,
      setKey,
      removeKey,
      hasKey,
      getModel,
      setModel,
      clearHistory,
      getHistory,
      setHistory,
      getAiStatus,
      getLastStorageError,
      chat,
    };
  }

  G.RyvoGemini = {
    create,
    validateToolCall,
    validateToolBatch,
    TOOL_DECLARATIONS,
    ALLOWED_TOOLS,
    DEFAULT_MODEL,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);

/* --- ryvo_sources.js --- */
((G) => {
  "use strict";

  const PREFS_KEY = "ryvo_data_sources_prefs";
  const CACHE_KEY = "ryvo_weather_cache";
  const OPEN_METEO_URL = "https://api.open-meteo.com/v1/forecast";
  const REFRESH_INTERVAL_MS = 15 * 60 * 1000;
  const WEATHER_FRESH_MS = 30 * 60 * 1000;
  const PHYSICAL_FRESH_MS = 90 * 1000;
  const FETCH_TIMEOUT_MS = 10 * 1000;
  const MIN_MANUAL_GAP_MS = 10 * 1000;
  const MAX_FUTURE_SKEW_MS = 10 * 60 * 1000;

  const BME_MODES = Object.freeze([
    "bme280",
    "phone_weather",
    "auto",
    "prefer_bme280",
    "prefer_phone",
  ]);
  const WEATHER_ONLY_MODES = Object.freeze(["phone_weather", "off"]);

  const MODE_LABELS = Object.freeze({
    bme280: "BME280 (only)",
    phone_weather: "Phone · Weather API (only)",
    auto: "Automatic (BME280 first)",
    prefer_bme280: "Prefer BME280 (fallback)",
    prefer_phone: "Prefer Weather API (fallback)",
    off: "Off",
  });

  const PARAMS = Object.freeze([
    Object.freeze({
      key: "temperature",
      label: "Temperature",
      shortLabel: "Temp",
      unit: "°C",
      decimals: 1,
      min: -60,
      max: 65,
      hasPhysical: true,
      apiField: "temperature_2m",
      expectedUnits: Object.freeze(["°C", "C"]),
      defaultMode: "bme280",
      allowedModes: BME_MODES,
    }),
    Object.freeze({
      key: "humidity",
      label: "Humidity",
      shortLabel: "Humidity",
      unit: "%",
      decimals: 0,
      min: 0,
      max: 100,
      hasPhysical: true,
      apiField: "relative_humidity_2m",
      expectedUnits: Object.freeze(["%"]),
      defaultMode: "bme280",
      allowedModes: BME_MODES,
    }),
    Object.freeze({
      key: "pressure",
      label: "Pressure",
      shortLabel: "Pressure",
      unit: "hPa",
      decimals: 0,
      min: 300,
      max: 1150,
      hasPhysical: true,
      apiField: "surface_pressure",
      expectedUnits: Object.freeze(["hPa"]),
      defaultMode: "bme280",
      allowedModes: BME_MODES,
    }),
    Object.freeze({
      key: "wind_speed",
      label: "Wind Speed",
      shortLabel: "Wind Speed",
      unit: "km/h",
      decimals: 1,
      min: 0,
      max: 410,
      hasPhysical: false,
      apiField: "wind_speed_10m",
      expectedUnits: Object.freeze(["km/h"]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
    Object.freeze({
      key: "wind_direction",
      label: "Wind Direction",
      shortLabel: "Wind Dir",
      unit: "°",
      decimals: 0,
      min: 0,
      max: 360,
      hasPhysical: false,
      apiField: "wind_direction_10m",
      expectedUnits: Object.freeze(["°"]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
    Object.freeze({
      key: "uv_index",
      label: "UV Index",
      shortLabel: "UV Index",
      unit: "",
      decimals: 1,
      min: 0,
      max: 20,
      hasPhysical: false,
      apiField: "uv_index",
      expectedUnits: Object.freeze([""]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
    Object.freeze({
      key: "rain_probability",
      label: "Rain Probability",
      shortLabel: "Rain Prob",
      unit: "%",
      decimals: 0,
      min: 0,
      max: 100,
      hasPhysical: false,
      apiField: "precipitation_probability",
      expectedUnits: Object.freeze(["%"]),
      defaultMode: "phone_weather",
      allowedModes: WEATHER_ONLY_MODES,
    }),
  ]);

  const PARAM_BY_KEY = Object.freeze(
    PARAMS.reduce((acc, p) => {
      acc[p.key] = p;
      return acc;
    }, Object.create(null))
  );

  const COMPASS = Object.freeze(["N", "NE", "E", "SE", "S", "SW", "W", "NW"]);

  function isValidNum(v) {
    return typeof v === "number" && Number.isFinite(v);
  }

  function isValidReadingValue(paramKey, v) {
    const def = PARAM_BY_KEY[paramKey];
    if (!def || !isValidNum(v)) return false;
    return v >= def.min && v <= def.max;
  }

  function isValidTimestamp(ts, nowMs) {
    if (!isValidNum(ts) || ts <= 0) return false;
    const now = isValidNum(nowMs) ? nowMs : Date.now();
    return ts <= now + MAX_FUTURE_SKEW_MS;
  }

  function parseCoord(raw, lo, hi) {
    if (typeof raw === "number") {
      return Number.isFinite(raw) && raw >= lo && raw <= hi ? raw : null;
    }
    if (typeof raw !== "string") return null;
    const s = raw.trim();
    if (!s) return null;
    const n = Number(s);
    return Number.isFinite(n) && n >= lo && n <= hi ? n : null;
  }

  function normalizeCoords(latRaw, lonRaw) {
    const lat = parseCoord(latRaw, -90, 90);
    const lon = parseCoord(lonRaw, -180, 180);
    if (lat === null || lon === null) return null;
    return {
      lat: Math.round(lat * 10000) / 10000,
      lon: Math.round(lon * 10000) / 10000,
    };
  }

  function coordsMatch(a, b) {
    if (!a || !b) return false;
    return Math.abs(a.lat - b.lat) < 0.001 && Math.abs(a.lon - b.lon) < 0.001;
  }

  function defaultModes() {
    const modes = {};
    for (const p of PARAMS) modes[p.key] = p.defaultMode;
    return modes;
  }

  function sanitizeModes(rawModes) {
    const out = defaultModes();
    if (!rawModes || typeof rawModes !== "object" || Array.isArray(rawModes)) return out;
    for (const p of PARAMS) {
      const m = rawModes[p.key];
      if (typeof m === "string" && p.allowedModes.includes(m)) {
        out[p.key] = m;
      }
    }
    return out;
  }

  function buildOpenMeteoUrl(coords) {
    const fields = PARAMS.map((p) => p.apiField).join(",");
    const q = [
      `latitude=${encodeURIComponent(String(coords.lat))}`,
      `longitude=${encodeURIComponent(String(coords.lon))}`,
      `current=${encodeURIComponent(fields)}`,
      "temperature_unit=celsius",
      "wind_speed_unit=kmh",
      "timeformat=unixtime",
      "timezone=auto",
    ].join("&");
    return `${OPEN_METEO_URL}?${q}`;
  }

  function parseOpenMeteoResponse(data, nowMs) {
    const now = isValidNum(nowMs) ? nowMs : Date.now();
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      return { ok: false, error: "Malformed weather response." };
    }
    if (data.error) {
      const reason = typeof data.reason === "string" && data.reason.trim()
        ? data.reason.trim().slice(0, 120)
        : "Weather provider returned an error.";
      return { ok: false, error: reason };
    }
    const cur = data.current;
    if (!cur || typeof cur !== "object" || Array.isArray(cur)) {
      return { ok: false, error: "Weather response missing current measurements." };
    }
    const units = data.current_units && typeof data.current_units === "object" ? data.current_units : null;

    let obsTs = now;
    if (isValidNum(cur.time) && cur.time > 0) {
      const candidateMs = cur.time * 1000;
      if (isValidTimestamp(candidateMs, now)) obsTs = candidateMs;
    }

    const readings = {};
    const rejected = [];
    for (const p of PARAMS) {
      if (units && Object.prototype.hasOwnProperty.call(units, p.apiField)) {
        const u = typeof units[p.apiField] === "string" ? units[p.apiField].trim() : "";
        if (u && !p.expectedUnits.includes(u)) {
          readings[p.key] = null;
          rejected.push(p.key);
          continue;
        }
      }
      const rawVal = cur[p.apiField];
      if (!isValidReadingValue(p.key, rawVal)) {
        readings[p.key] = null;
        if (rawVal !== undefined && rawVal !== null) rejected.push(p.key);
        continue;
      }
      readings[p.key] = {
        value: rawVal,
        unit: p.unit,
        timestamp: obsTs,
        fetchedAt: now,
      };
    }

    const validCount = PARAMS.reduce((n, p) => n + (readings[p.key] ? 1 : 0), 0);
    if (validCount === 0) {
      return { ok: false, error: "No valid weather readings in response.", readings, rejected };
    }
    return { ok: true, fetchedAt: now, timestamp: obsTs, readings, rejected, validCount };
  }

  function makeUnavailable(paramKey, reason, opts) {
    const def = PARAM_BY_KEY[paramKey];
    const o = opts || {};
    return {
      parameter: paramKey,
      value: null,
      unit: def ? def.unit : "",
      source: "none",
      sourceLabel: reason === "disabled" ? "Off" : "Unavailable",
      environment: "none",
      timestamp: 0,
      fetchedAt: 0,
      isEstimated: false,
      isStale: Boolean(o.isStale),
      isCached: Boolean(o.isCached),
      isFallback: Boolean(o.isFallback),
      available: false,
      reason: reason || "unavailable",
      lastKnown: o.lastKnown || null,
    };
  }

  function makeReading(paramKey, props) {
    const def = PARAM_BY_KEY[paramKey];
    return {
      parameter: paramKey,
      value: props.value,
      unit: def ? def.unit : (props.unit || ""),
      source: props.source,
      sourceLabel: props.sourceLabel,
      environment: props.environment,
      timestamp: props.timestamp || 0,
      fetchedAt: props.fetchedAt || 0,
      isEstimated: Boolean(props.isEstimated),
      isStale: Boolean(props.isStale),
      isCached: Boolean(props.isCached),
      isFallback: Boolean(props.isFallback),
      available: Boolean(props.available),
      reason: props.reason || "",
      lastKnown: props.lastKnown || null,
    };
  }

  function compassDir(deg) {
    if (!isValidNum(deg)) return "";
    const norm = ((deg % 360) + 360) % 360;
    return COMPASS[Math.round(norm / 45) % 8];
  }

  function formatValue(reading) {
    if (!reading || !reading.available || !isValidNum(reading.value)) return "—";
    const def = PARAM_BY_KEY[reading.parameter];
    if (!def) return String(reading.value);
    const num = def.decimals === 0 ? String(Math.round(reading.value)) : reading.value.toFixed(def.decimals);
    if (reading.parameter === "wind_direction") {
      return `${num}° ${compassDir(reading.value)}`.trim();
    }
    if (def.unit === "°C" || def.unit === "%") return `${num}${def.unit}`;
    return def.unit ? `${num} ${def.unit}` : num;
  }

  function formatAge(tsMs, nowMs) {
    if (!isValidNum(tsMs) || tsMs <= 0) return "";
    const now = isValidNum(nowMs) ? nowMs : Date.now();
    const sec = Math.max(0, Math.floor((now - tsMs) / 1000));
    if (sec < 60) return "just now";
    const min = Math.floor(sec / 60);
    if (min < 60) return `${min}m ago`;
    const hr = Math.floor(min / 60);
    return `${hr}h ${min % 60}m ago`;
  }

  function describeSource(reading) {
    if (!reading) return "Unavailable";
    if (!reading.available) {
      if (reading.reason === "disabled") return "Off";
      if (reading.reason === "stale" && reading.isCached) return "Cached · Stale";
      return "Unavailable";
    }
    const env = reading.environment === "indoor" ? "Indoor" : (reading.environment === "outdoor" ? "Outdoor" : "");
    const parts = [reading.sourceLabel];
    if (env) parts.push(env);
    if (reading.isCached) parts.push("Cached");
    return parts.join(" · ");
  }

  function create(opts) {
    const o = opts && typeof opts === "object" ? opts : {};
    const storage = "storage" in o ? o.storage : (typeof G.localStorage !== "undefined" ? G.localStorage : null);
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof G.fetch === "function" ? G.fetch.bind(G) : null);
    const nowFn = typeof o.nowFn === "function" ? o.nowFn : () => Date.now();
    const isOnlineFn = typeof o.isOnlineFn === "function"
      ? o.isOnlineFn
      : () => (typeof G.navigator !== "undefined" && typeof G.navigator.onLine === "boolean" ? G.navigator.onLine : true);
    const isSecureFn = typeof o.isSecureFn === "function"
      ? o.isSecureFn
      : () => (typeof G.isSecureContext === "boolean" ? G.isSecureContext : false);
    const geoObj = "geolocation" in o
      ? o.geolocation
      : (typeof G.navigator !== "undefined" ? G.navigator.geolocation : null);

    let lastStorageError = "";
    let inFlight = false;
    let lastAttemptAt = 0;
    let lastError = "";
    let lastErrorKind = "";
    let liveWeather = null;   // { fetchedAt, coords, readings }
    let cachedWeather = null; // { fetchedAt, coords, readings }

    function safeRead(key) {
      if (!storage || typeof storage.getItem !== "function") return "";
      try {
        return String(storage.getItem(key) || "");
      } catch {
        return "";
      }
    }

    function safeWrite(key, val) {
      lastStorageError = "";
      if (!storage || typeof storage.setItem !== "function") {
        lastStorageError = "Browser storage is unavailable.";
        return { ok: false, error: lastStorageError };
      }
      try {
        storage.setItem(key, val);
        if (storage.getItem(key) !== val) {
          lastStorageError = "Browser did not keep this setting.";
          return { ok: false, error: lastStorageError };
        }
        return { ok: true };
      } catch (err) {
        lastStorageError = err && err.name === "QuotaExceededError"
          ? "Browser storage is full."
          : "Browser blocked saving settings.";
        return { ok: false, error: lastStorageError };
      }
    }

    function safeRemove(key) {
      if (!storage || typeof storage.removeItem !== "function") return;
      try { storage.removeItem(key); } catch {}
    }

    function loadPrefs() {
      const raw = safeRead(PREFS_KEY);
      if (!raw) {
        return { modes: defaultModes(), location: null, locationSource: "none" };
      }
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
          return { modes: defaultModes(), location: null, locationSource: "none" };
        }
        const modes = sanitizeModes(parsed.modes);
        const loc = parsed.location && typeof parsed.location === "object"
          ? normalizeCoords(parsed.location.lat, parsed.location.lon)
          : null;
        const locSrc = loc && (parsed.locationSource === "geolocation" || parsed.locationSource === "manual")
          ? parsed.locationSource
          : (loc ? "manual" : "none");
        return { modes, location: loc, locationSource: locSrc };
      } catch {
        return { modes: defaultModes(), location: null, locationSource: "none" };
      }
    }

    function loadCache(activeLocation) {
      if (!activeLocation) return null;
      const raw = safeRead(CACHE_KEY);
      if (!raw) return null;
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
        const coords = parsed.coords ? normalizeCoords(parsed.coords.lat, parsed.coords.lon) : null;
        if (!coordsMatch(coords, activeLocation)) return null;
        if (!parsed.readings || typeof parsed.readings !== "object") return null;
        const now = nowFn();
        const fetchedAt = isValidTimestamp(parsed.fetchedAt, now) ? parsed.fetchedAt : 0;
        const readings = {};
        let count = 0;
        for (const p of PARAMS) {
          const item = parsed.readings[p.key];
          if (!item || typeof item !== "object") {
            readings[p.key] = null;
            continue;
          }
          if (!isValidReadingValue(p.key, item.value)) {
            readings[p.key] = null;
            continue;
          }
          const ts = isValidTimestamp(item.timestamp, now) ? item.timestamp : fetchedAt;
          const fa = isValidTimestamp(item.fetchedAt, now) ? item.fetchedAt : fetchedAt;
          if (!ts || !fa) {
            readings[p.key] = null;
            continue;
          }
          readings[p.key] = { value: item.value, unit: p.unit, timestamp: ts, fetchedAt: fa };
          count++;
        }
        return count > 0 ? { coords, fetchedAt, readings } : null;
      } catch {
        return null;
      }
    }

    const prefs = loadPrefs();
    cachedWeather = loadCache(prefs.location);

    function savePrefs() {
      return safeWrite(PREFS_KEY, JSON.stringify(prefs));
    }

    function saveCache(payload) {
      if (!payload) {
        safeRemove(CACHE_KEY);
        return;
      }
      safeWrite(CACHE_KEY, JSON.stringify(payload));
    }

    function getPrefs() {
      return {
        modes: { ...prefs.modes },
        location: prefs.location ? { ...prefs.location } : null,
        locationSource: prefs.locationSource,
      };
    }

    function setMode(paramKey, mode) {
      const def = PARAM_BY_KEY[paramKey];
      if (!def) return { ok: false, error: `Unknown parameter: ${paramKey}` };
      if (!def.allowedModes.includes(mode)) {
        return { ok: false, error: `Unsupported source "${mode}" for ${def.label}.` };
      }
      prefs.modes[paramKey] = mode;
      const res = savePrefs();
      return res.ok ? { ok: true, mode } : res;
    }

    function setLocation(latRaw, lonRaw, sourceLabel) {
      const coords = normalizeCoords(latRaw, lonRaw);
      if (!coords) {
        return { ok: false, error: "Enter valid latitude (-90 to 90) and longitude (-180 to 180)." };
      }
      const changed = !coordsMatch(prefs.location, coords);
      prefs.location = coords;
      prefs.locationSource = sourceLabel === "geolocation" ? "geolocation" : "manual";
      if (changed) {
        liveWeather = null;
        cachedWeather = null;
        lastError = "";
        lastErrorKind = "";
        lastAttemptAt = 0;
        saveCache(null);
      }
      const res = savePrefs();
      return res.ok ? { ok: true, location: { ...coords }, changed } : res;
    }

    function clearLocation() {
      prefs.location = null;
      prefs.locationSource = "none";
      liveWeather = null;
      cachedWeather = null;
      lastError = "";
      lastErrorKind = "";
      lastAttemptAt = 0;
      saveCache(null);
      return savePrefs();
    }

    function needsWeather() {
      return PARAMS.some((p) => {
        const m = prefs.modes[p.key];
        return m === "phone_weather" || m === "auto" || m === "prefer_bme280" || m === "prefer_phone";
      });
    }

    function shouldAutoRefresh() {
      if (!prefs.location || !needsWeather()) return false;
      if (inFlight || !isOnlineFn()) return false;
      const now = nowFn();
      const last = liveWeather ? liveWeather.fetchedAt : (cachedWeather ? cachedWeather.fetchedAt : 0);
      if (lastAttemptAt && now - lastAttemptAt < REFRESH_INTERVAL_MS) return false;
      if (last && now - last < REFRESH_INTERVAL_MS) return false;
      return true;
    }

    function getPhysicalCandidate(paramKey, physicalSnap, now) {
      const def = PARAM_BY_KEY[paramKey];
      if (!def || !def.hasPhysical) {
        return makeUnavailable(paramKey, "unsupported");
      }
      const snap = physicalSnap && typeof physicalSnap === "object" ? physicalSnap : {};
      const connected = snap.bmeConnected;
      if (connected === null || connected === undefined) {
        return makeUnavailable(paramKey, "connecting");
      }
      if (connected !== true) {
        return makeUnavailable(paramKey, "disconnected");
      }
      const rawVal = snap[paramKey];
      if (rawVal === null || rawVal === undefined) {
        return makeUnavailable(paramKey, "missing");
      }
      if (!isValidReadingValue(paramKey, rawVal)) {
        return makeUnavailable(paramKey, "invalid");
      }
      const ts = snap.timestamps && isValidNum(snap.timestamps[paramKey]) ? snap.timestamps[paramKey] : 0;
      if (!isValidTimestamp(ts, now)) {
        return makeUnavailable(paramKey, "missing");
      }
      const isStale = now - ts > PHYSICAL_FRESH_MS;
      if (isStale) {
        const staleObj = makeReading(paramKey, {
          value: rawVal,
          source: "bme280",
          sourceLabel: "BME280",
          environment: "indoor",
          timestamp: ts,
          fetchedAt: 0,
          isEstimated: false,
          isStale: true,
          isCached: false,
          available: false,
          reason: "stale",
        });
        return makeUnavailable(paramKey, "stale", { isStale: true, lastKnown: staleObj });
      }
      return makeReading(paramKey, {
        value: rawVal,
        source: "bme280",
        sourceLabel: "BME280",
        environment: "indoor",
        timestamp: ts,
        fetchedAt: 0,
        isEstimated: false,
        isStale: false,
        isCached: false,
        available: true,
        reason: "",
      });
    }

    function getWeatherCandidate(paramKey, now) {
      if (!prefs.location) {
        return makeUnavailable(paramKey, "no_location");
      }
      const liveItem = liveWeather && liveWeather.readings ? liveWeather.readings[paramKey] : null;
      const cacheItem = cachedWeather && cachedWeather.readings ? cachedWeather.readings[paramKey] : null;
      const chosen = liveItem
        ? { item: liveItem, isCached: false }
        : (cacheItem ? { item: cacheItem, isCached: true } : null);

      if (!chosen) {
        const reason = !isOnlineFn() ? "offline" : (lastError ? "error" : "missing");
        return makeUnavailable(paramKey, reason);
      }

      const { item, isCached } = chosen;
      if (!isValidReadingValue(paramKey, item.value)) {
        return makeUnavailable(paramKey, "invalid");
      }
      const ts = item.timestamp;
      const fa = item.fetchedAt;
      const fresh = isValidTimestamp(ts, now)
        && isValidTimestamp(fa, now)
        && (now - ts) <= WEATHER_FRESH_MS
        && (now - fa) <= WEATHER_FRESH_MS;

      if (!fresh) {
        const staleObj = makeReading(paramKey, {
          value: item.value,
          source: "phone_weather",
          sourceLabel: "Phone · Weather API",
          environment: "outdoor",
          timestamp: ts,
          fetchedAt: fa,
          isEstimated: true,
          isStale: true,
          isCached: true,
          available: false,
          reason: "stale",
        });
        return makeUnavailable(paramKey, "stale", { isStale: true, isCached: true, lastKnown: staleObj });
      }

      return makeReading(paramKey, {
        value: item.value,
        source: "phone_weather",
        sourceLabel: "Phone · Weather API",
        environment: "outdoor",
        timestamp: ts,
        fetchedAt: fa,
        isEstimated: true,
        isStale: false,
        isCached,
        available: true,
        reason: "",
      });
    }

    function resolveReading(paramKey, physicalSnap, nowMs) {
      const def = PARAM_BY_KEY[paramKey];
      if (!def) return makeUnavailable(paramKey, "unsupported");
      const now = isValidNum(nowMs) ? nowMs : nowFn();
      const mode = prefs.modes[paramKey] || def.defaultMode;

      if (mode === "off") {
        return makeUnavailable(paramKey, "disabled");
      }

      if (!def.hasPhysical) {
        return getWeatherCandidate(paramKey, now);
      }

      const phys = getPhysicalCandidate(paramKey, physicalSnap, now);
      const wx = getWeatherCandidate(paramKey, now);

      if (mode === "bme280") {
        return phys;
      }
      if (mode === "phone_weather") {
        return wx;
      }
      if (mode === "auto") {
        // Explicit Automatic policy: fresh physical indoor reading first;
        // otherwise fresh outdoor weather (live, then fresh cached); else unavailable.
        if (phys.available) return phys;
        if (wx.available) return { ...wx, isFallback: true };
        return makeUnavailable(paramKey, phys.reason || wx.reason, {
          isStale: Boolean(phys.isStale || wx.isStale),
          isCached: Boolean(wx.isCached),
          lastKnown: phys.lastKnown || wx.lastKnown || null,
        });
      }
      if (mode === "prefer_bme280") {
        if (phys.available) return phys;
        if (wx.available) return { ...wx, isFallback: true };
        return { ...phys, lastKnown: phys.lastKnown || wx.lastKnown || null };
      }
      if (mode === "prefer_phone") {
        if (wx.available) return wx;
        if (phys.available) return { ...phys, isFallback: true };
        return { ...wx, lastKnown: wx.lastKnown || phys.lastKnown || null };
      }
      return phys;
    }

    function resolveAll(physicalSnap, nowMs) {
      const now = isValidNum(nowMs) ? nowMs : nowFn();
      const out = {};
      for (const p of PARAMS) {
        out[p.key] = resolveReading(p.key, physicalSnap, now);
      }
      return out;
    }

    async function fetchWeather(options) {
      const manual = Boolean(options && options.manual);
      if (!prefs.location) {
        lastError = "Set location to load outdoor weather.";
        lastErrorKind = "no_location";
        return { ok: false, reason: "no_location", error: lastError };
      }
      if (inFlight) {
        return { ok: false, skipped: true, reason: "in_flight" };
      }
      const now = nowFn();
      if (!isOnlineFn()) {
        lastError = "Offline. Showing cached data if still fresh.";
        lastErrorKind = "offline";
        return { ok: false, reason: "offline", error: lastError };
      }
      if (manual && lastAttemptAt && now - lastAttemptAt < MIN_MANUAL_GAP_MS) {
        return { ok: false, skipped: true, reason: "cooldown" };
      }
      if (!fetchFn) {
        lastError = "Network requests are not available in this browser.";
        lastErrorKind = "unsupported";
        return { ok: false, reason: "unsupported", error: lastError };
      }

      const targetCoords = { ...prefs.location };
      inFlight = true;
      lastAttemptAt = now;
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), FETCH_TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(buildOpenMeteoUrl(targetCoords), {
          method: "GET",
          signal: ctrl ? ctrl.signal : undefined,
        });
        if (!res || !res.ok) {
          const code = res && res.status ? res.status : 0;
          lastError = code ? `Weather API returned HTTP ${code}.` : "Weather API request failed.";
          lastErrorKind = "http_error";
          return { ok: false, reason: "http_error", error: lastError };
        }
        let json;
        try {
          json = await res.json();
        } catch {
          lastError = "Received an unreadable weather response.";
          lastErrorKind = "parse_error";
          return { ok: false, reason: "parse_error", error: lastError };
        }
        const parsed = parseOpenMeteoResponse(json, nowFn());
        if (!parsed.ok) {
          lastError = parsed.error || "Weather response was invalid.";
          lastErrorKind = "invalid_response";
          return { ok: false, reason: "invalid_response", error: lastError };
        }
        // Discard response if user changed or cleared location while in flight.
        if (!coordsMatch(prefs.location, targetCoords)) {
          return { ok: false, skipped: true, reason: "location_changed" };
        }

        // Keep previous valid reading per parameter as stale fallback rather than wiping.
        const merged = {};
        for (const p of PARAMS) {
          merged[p.key] = parsed.readings[p.key]
            || (liveWeather && liveWeather.readings && liveWeather.readings[p.key])
            || (cachedWeather && cachedWeather.readings && cachedWeather.readings[p.key])
            || null;
        }
        liveWeather = { coords: targetCoords, fetchedAt: parsed.fetchedAt, readings: parsed.readings };
        cachedWeather = { coords: targetCoords, fetchedAt: parsed.fetchedAt, readings: merged };
        saveCache(cachedWeather);
        lastError = "";
        lastErrorKind = "";
        return {
          ok: true,
          fetchedAt: parsed.fetchedAt,
          timestamp: parsed.timestamp,
          validCount: parsed.validCount,
          rejected: parsed.rejected,
        };
      } catch (err) {
        if (err && err.name === "AbortError") {
          lastError = "Weather request timed out.";
          lastErrorKind = "timeout";
          return { ok: false, reason: "timeout", error: lastError };
        }
        lastError = "Could not reach weather API.";
        lastErrorKind = "network_error";
        return { ok: false, reason: "network_error", error: lastError };
      } finally {
        if (timer) clearTimeout(timer);
        inFlight = false;
      }
    }

    function requestLocation() {
      return new Promise((resolve) => {
        if (!isSecureFn()) {
          const msg = "Browser location requires HTTPS. Enter latitude and longitude manually.";
          lastError = msg;
          lastErrorKind = "insecure_context";
          resolve({ ok: false, reason: "insecure_context", error: msg });
          return;
        }
        if (!geoObj || typeof geoObj.getCurrentPosition !== "function") {
          const msg = "Geolocation isn't supported in this browser. Enter coordinates manually.";
          lastError = msg;
          lastErrorKind = "unsupported";
          resolve({ ok: false, reason: "unsupported", error: msg });
          return;
        }
        try {
          geoObj.getCurrentPosition(
            (pos) => {
              const c = pos && pos.coords;
              const saved = setLocation(c && c.latitude, c && c.longitude, "geolocation");
              if (!saved.ok) {
                resolve({ ok: false, reason: "invalid_coords", error: saved.error });
                return;
              }
              resolve({ ok: true, location: saved.location });
            },
            (err) => {
              const code = err && err.code;
              if (code === 1) {
                resolve({ ok: false, reason: "denied", error: "Location permission denied. Enter coordinates manually." });
              } else if (code === 2) {
                resolve({ ok: false, reason: "unavailable", error: "Location unavailable. Enter coordinates manually." });
              } else if (code === 3) {
                resolve({ ok: false, reason: "timeout", error: "Location request timed out. Try again or enter coordinates." });
              } else {
                resolve({ ok: false, reason: "error", error: "Could not read location. Enter coordinates manually." });
              }
            },
            { enableHighAccuracy: false, timeout: 10000, maximumAge: 600000 }
          );
        } catch {
          resolve({ ok: false, reason: "error", error: "Could not request location. Enter coordinates manually." });
        }
      });
    }

    function getStatus() {
      const now = nowFn();
      const src = liveWeather || cachedWeather;
      const isCached = !liveWeather && Boolean(cachedWeather);
      const fetchedAt = src ? src.fetchedAt : 0;
      const isFresh = Boolean(fetchedAt && isValidTimestamp(fetchedAt, now) && (now - fetchedAt) <= WEATHER_FRESH_MS);
      return {
        hasLocation: Boolean(prefs.location),
        location: prefs.location ? { ...prefs.location } : null,
        locationSource: prefs.locationSource,
        needsWeather: needsWeather(),
        inFlight,
        online: Boolean(isOnlineFn()),
        fetchedAt,
        isCached,
        isFresh,
        isStale: Boolean(fetchedAt && !isFresh),
        lastError,
        lastErrorKind,
        lastStorageError,
      };
    }

    return {
      PARAMS,
      MODE_LABELS,
      getPrefs,
      setMode,
      setLocation,
      clearLocation,
      needsWeather,
      shouldAutoRefresh,
      resolveReading,
      resolveAll,
      fetchWeather,
      requestLocation,
      getStatus,
      formatValue,
      formatAge,
      describeSource,
    };
  }

  G.RyvoSources = {
    create,
    PARAMS,
    PARAM_BY_KEY,
    MODE_LABELS,
    PREFS_KEY,
    CACHE_KEY,
    OPEN_METEO_URL,
    REFRESH_INTERVAL_MS,
    WEATHER_FRESH_MS,
    PHYSICAL_FRESH_MS,
    isValidReadingValue,
    isValidTimestamp,
    normalizeCoords,
    buildOpenMeteoUrl,
    parseOpenMeteoResponse,
    compassDir,
    formatValue,
    formatAge,
    describeSource,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);

/* --- ryvo_wifi.js --- */
((G) => {
  "use strict";

  const STATUS_URL = "/ryvo/wifi/status";
  const SCAN_URL = "/ryvo/wifi/scan";
  const CONNECT_URL = "/ryvo/wifi/connect";
  const CANCEL_URL = "/ryvo/wifi/cancel";
  const REQUEST_TIMEOUT_MS = 6000;
  const SCAN_POLL_MS = 1200;
  const SCAN_MAX_WAIT_MS = 20000;
  const CONNECT_POLL_MS = 1500;
  const CONNECT_MAX_WAIT_MS = 55000;
  const UNREACHABLE_HINT_AFTER = 3;

  const ERROR_MESSAGES = Object.freeze({
    wrong_password: "Password rejected by the network. Previous Wi-Fi credentials were kept.",
    network_not_found: "Network not found. It may be out of range or hidden. Previous Wi-Fi credentials were kept.",
    timeout: "Timed out waiting for a connection and IP address. Previous Wi-Fi credentials were kept.",
    connect_failed: "Could not connect to the selected network. Previous Wi-Fi credentials were kept.",
    cancelled: "Connection attempt cancelled. Restoring previous network.",
    scan_failed: "Could not start Wi-Fi scan on Ryvo.",
    scan_timeout: "Wi-Fi scan timed out. Try again.",
    scan_busy: "A Wi-Fi scan is already running.",
    busy: "Ryvo is already switching Wi-Fi networks.",
    unavailable: "Wi-Fi provisioning is unavailable on this firmware.",
    invalid_ssid: "Enter a valid network name (1 to 32 bytes, no control characters).",
    invalid_password_length: "Password must be 8 to 64 characters, or empty for an open network.",
    password_required: "This network is secured. Enter its password.",
    unauthorized: "Login required. Refresh the page and sign in again.",
    not_found: "Wi-Fi management endpoint not found. Update ESP32 firmware first.",
    network_unreachable: "Ryvo stopped responding at this address.",
    invalid_response: "Received an unreadable response from Ryvo.",
  });

  function utf8Len(str) {
    const s = String(str || "");
    if (typeof TextEncoder === "function") {
      return new TextEncoder().encode(s).length;
    }
    try {
      return unescape(encodeURIComponent(s)).length;
    } catch {
      return s.length;
    }
  }

  function hasControlChars(str) {
    return /[\u0000-\u001f\u007f]/.test(String(str || ""));
  }

  function signalQuality(rssi) {
    if (typeof rssi !== "number" || !Number.isFinite(rssi) || rssi <= -127) {
      return { label: "—", bars: 0 };
    }
    if (rssi >= -55) return { label: "Strong", bars: 4 };
    if (rssi >= -67) return { label: "Good", bars: 3 };
    if (rssi >= -78) return { label: "Fair", bars: 2 };
    return { label: "Weak", bars: 1 };
  }

  function mapWifiError(code) {
    const key = String(code || "").trim();
    return ERROR_MESSAGES[key] || (key ? `Wi-Fi error: ${key.replace(/[^a-z0-9_ -]/gi, "").slice(0, 60)}` : "Wi-Fi operation failed.");
  }

  function validateCredentials(input) {
    const o = input && typeof input === "object" ? input : {};
    const ssid = String(o.ssid || "").trim();
    const password = typeof o.password === "string" ? o.password : "";
    const hidden = Boolean(o.hidden);
    const lock = o.lock === true;

    if (!ssid || utf8Len(ssid) > 32 || hasControlChars(ssid)) {
      return { ok: false, error: "invalid_ssid", message: mapWifiError("invalid_ssid") };
    }
    if (hasControlChars(password) || utf8Len(password) > 64 || (password.length > 0 && password.length < 8)) {
      return { ok: false, error: "invalid_password_length", message: mapWifiError("invalid_password_length") };
    }
    if (lock && !hidden && password.length === 0) {
      return { ok: false, error: "password_required", message: mapWifiError("password_required") };
    }
    return { ok: true, ssid, password, hidden };
  }

  function buildFormBody(creds) {
    const params = new URLSearchParams();
    params.set("ssid", String(creds.ssid || ""));
    params.set("password", String(creds.password || ""));
    params.set("hidden", creds.hidden ? "1" : "0");
    return params.toString();
  }

  function cleanText(v, maxLen) {
    if (typeof v !== "string") return "";
    return v.replace(/[\u0000-\u001f\u007f]/g, "").slice(0, maxLen);
  }

  // Never keep any password field even if a modified endpoint returned one.
  function parseStatusResponse(data) {
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      return { ok: false, error: "invalid_response" };
    }
    const rssi = typeof data.rssi === "number" && Number.isFinite(data.rssi) && data.rssi > -127 && data.rssi <= 0
      ? Math.round(data.rssi)
      : null;
    const allowedStates = ["idle", "scanning", "connecting", "connected", "restoring", "failed"];
    const state = allowedStates.includes(data.state) ? data.state : "idle";
    const allowedCreds = ["saved", "default", "none"];
    const credSource = allowedCreds.includes(data.cred_source) ? data.cred_source : "none";
    const ip = cleanText(data.ip, 45);
    const mdns = cleanText(data.mdns, 64);
    const apSsid = cleanText(data.ap_ssid, 32);
    return {
      ok: true,
      status: {
        connected: data.connected === true,
        ssid: cleanText(data.ssid, 32),
        rssi,
        ip,
        mdns,
        apActive: data.ap_active === true,
        apSsid,
        credSource,
        savedSsid: cleanText(data.saved_ssid, 32),
        hasSaved: data.has_saved === true,
        state,
        scanning: data.scanning === true,
        scanCount: typeof data.scan_count === "number" && Number.isFinite(data.scan_count) ? Math.max(0, Math.round(data.scan_count)) : 0,
        targetSsid: cleanText(data.target_ssid, 32),
        error: cleanText(data.error, 40),
        lastResult: cleanText(data.last_result, 24),
        elapsedMs: typeof data.elapsed_ms === "number" && Number.isFinite(data.elapsed_ms) ? Math.max(0, Math.round(data.elapsed_ms)) : 0,
      },
    };
  }

  function parseScanResponse(data) {
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      return { ok: false, error: "invalid_response", networks: [], scanning: false, hiddenCount: 0 };
    }
    const rawList = Array.isArray(data.networks) ? data.networks : [];
    const bySsid = new Map();
    for (const item of rawList) {
      if (!item || typeof item !== "object") continue;
      const ssid = cleanText(item.ssid, 32).trim();
      if (!ssid) continue;
      const rssi = typeof item.rssi === "number" && Number.isFinite(item.rssi) && item.rssi > -127 && item.rssi <= 0
        ? Math.round(item.rssi)
        : null;
      const lock = item.lock === true || item.lock === 1;
      const channel = typeof item.channel === "number" && Number.isFinite(item.channel) && item.channel >= 0 && item.channel <= 196
        ? Math.round(item.channel)
        : 0;
      const prev = bySsid.get(ssid);
      if (!prev || ((rssi ?? -999) > (prev.rssi ?? -999))) {
        bySsid.set(ssid, { ssid, rssi, lock, channel, quality: signalQuality(rssi) });
      }
    }
    const networks = [...bySsid.values()].sort((a, b) => {
      const ra = a.rssi ?? -999;
      const rb = b.rssi ?? -999;
      if (ra !== rb) return rb - ra;
      return a.ssid.localeCompare(b.ssid);
    });
    return {
      ok: true,
      scanning: data.scanning === true,
      error: cleanText(data.error, 40),
      hiddenCount: typeof data.hidden_count === "number" && Number.isFinite(data.hidden_count) ? Math.max(0, Math.round(data.hidden_count)) : 0,
      networks,
    };
  }

  function buildRecoveryUrls(info) {
    const o = info && typeof info === "object" ? info : {};
    const mdnsHost = cleanText(o.mdns, 64).replace(/[^a-zA-Z0-9.-]/g, "");
    return {
      mdnsUrl: mdnsHost ? `http://${mdnsHost}/` : "",
      apUrl: "http://192.168.4.1/",
      apSsid: cleanText(o.apSsid, 32) || "ryvo-room1-fallback",
    };
  }

  function create(opts) {
    const o = opts && typeof opts === "object" ? opts : {};
    const fetchFn = "fetchFn" in o ? o.fetchFn : (typeof G.fetch === "function" ? G.fetch.bind(G) : null);
    const nowFn = typeof o.nowFn === "function" ? o.nowFn : () => Date.now();
    const sleepFn = typeof o.sleepFn === "function" ? o.sleepFn : (ms) => new Promise((r) => setTimeout(r, ms));
    const onUpdate = typeof o.onUpdate === "function" ? o.onUpdate : () => {};
    const scanPollMs = typeof o.scanPollMs === "number" ? o.scanPollMs : SCAN_POLL_MS;
    const connectPollMs = typeof o.connectPollMs === "number" ? o.connectPollMs : CONNECT_POLL_MS;

    // Transient UI state only — NEVER stored in localStorage, NEVER holds passwords.
    let status = null;
    let networks = [];
    let hiddenCount = 0;
    let scanning = false;
    let connecting = false;
    let unreachableCount = 0;
    let message = "";
    let messageKind = ""; // "" | "ok" | "warn" | "err"
    let recoveryHint = false;
    let scanToken = 0;
    let connectToken = 0;
    let lastKnownMdns = "";
    let lastKnownApSsid = "";

    function emit() {
      onUpdate(getSnapshot());
    }

    function getSnapshot() {
      const recovery = buildRecoveryUrls({
        mdns: (status && status.mdns) || lastKnownMdns,
        apSsid: (status && status.apSsid) || lastKnownApSsid,
      });
      return {
        status: status ? { ...status } : null,
        networks: networks.map((n) => ({ ...n, quality: { ...n.quality } })),
        hiddenCount,
        scanning,
        connecting,
        unreachableCount,
        recoveryHint,
        recovery,
        message,
        messageKind,
      };
    }

    async function requestJson(url, options) {
      if (!fetchFn) {
        return { ok: false, error: "unavailable", message: mapWifiError("unavailable") };
      }
      const ctrl = typeof AbortController === "function" ? new AbortController() : null;
      const timer = ctrl ? setTimeout(() => ctrl.abort(), REQUEST_TIMEOUT_MS) : null;
      try {
        const res = await fetchFn(url, {
          ...(options || {}),
          credentials: "same-origin",
          signal: ctrl ? ctrl.signal : undefined,
        });
        if (!res) {
          return { ok: false, error: "network_unreachable", message: mapWifiError("network_unreachable") };
        }
        if (res.status === 401) {
          return { ok: false, status: 401, error: "unauthorized", message: mapWifiError("unauthorized") };
        }
        if (res.status === 404) {
          return { ok: false, status: 404, error: "not_found", message: mapWifiError("not_found") };
        }
        let data = null;
        try {
          data = await res.json();
        } catch {
          return { ok: false, status: res.status, error: "invalid_response", message: mapWifiError("invalid_response") };
        }
        if (!res.ok) {
          const code = data && typeof data.error === "string" ? data.error : "connect_failed";
          return { ok: false, status: res.status, error: code, message: mapWifiError(code), data };
        }
        return { ok: true, status: res.status, data };
      } catch {
        return { ok: false, error: "network_unreachable", message: mapWifiError("network_unreachable") };
      } finally {
        if (timer) clearTimeout(timer);
      }
    }

    async function refreshStatus() {
      const r = await requestJson(STATUS_URL, { method: "GET" });
      if (!r.ok) {
        if (r.error === "not_found" || r.error === "unauthorized") {
          message = r.message;
          messageKind = "err";
        }
        emit();
        return r;
      }
      const parsed = parseStatusResponse(r.data);
      if (!parsed.ok) {
        message = mapWifiError(parsed.error);
        messageKind = "err";
        emit();
        return { ok: false, error: parsed.error, message };
      }
      status = parsed.status;
      if (status.mdns) lastKnownMdns = status.mdns;
      if (status.apSsid) lastKnownApSsid = status.apSsid;
      unreachableCount = 0;
      emit();
      return { ok: true, status: { ...status } };
    }

    async function startScan() {
      if (connecting) {
        return { ok: false, error: "busy", message: mapWifiError("busy") };
      }
      const tok = ++scanToken;
      scanning = true;
      message = "Scanning nearby networks…";
      messageKind = "warn";
      emit();

      const startRes = await requestJson(SCAN_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: "",
      });
      if (tok !== scanToken) return { ok: false, skipped: true };
      if (!startRes.ok) {
        scanning = false;
        message = startRes.message || mapWifiError(startRes.error);
        messageKind = "err";
        emit();
        return startRes;
      }

      const deadline = nowFn() + SCAN_MAX_WAIT_MS;
      while (nowFn() < deadline && tok === scanToken) {
        await sleepFn(scanPollMs);
        if (tok !== scanToken) return { ok: false, skipped: true };
        const pollRes = await requestJson(SCAN_URL, { method: "GET" });
        if (!pollRes.ok) {
          scanning = false;
          message = pollRes.message || mapWifiError(pollRes.error);
          messageKind = "err";
          emit();
          return pollRes;
        }
        const parsed = parseScanResponse(pollRes.data);
        if (!parsed.ok) {
          scanning = false;
          message = mapWifiError(parsed.error);
          messageKind = "err";
          emit();
          return { ok: false, error: parsed.error, message };
        }
        networks = parsed.networks;
        hiddenCount = parsed.hiddenCount;
        if (!parsed.scanning) {
          scanning = false;
          if (parsed.error) {
            message = mapWifiError(parsed.error);
            messageKind = "err";
          } else {
            message = networks.length
              ? `Found ${networks.length} network${networks.length === 1 ? "" : "s"}.`
              : "No visible networks found.";
            messageKind = networks.length ? "ok" : "warn";
          }
          emit();
          return { ok: !parsed.error, networks: [...networks], hiddenCount, error: parsed.error || "" };
        }
        emit();
      }
      if (tok === scanToken) {
        scanning = false;
        message = mapWifiError("scan_timeout");
        messageKind = "err";
        emit();
      }
      return { ok: false, error: "scan_timeout", message: mapWifiError("scan_timeout") };
    }

    async function connect(input) {
      const check = validateCredentials(input);
      if (!check.ok) {
        message = check.message;
        messageKind = "err";
        emit();
        return check;
      }
      if (connecting) {
        return { ok: false, error: "busy", message: mapWifiError("busy") };
      }

      const tok = ++connectToken;
      connecting = true;
      unreachableCount = 0;
      recoveryHint = false;
      message = `Connecting Ryvo to "${check.ssid}"…`;
      messageKind = "warn";
      emit();

      // Send credentials once in transient form body; never store them.
      const body = buildFormBody(check);
      const startRes = await requestJson(CONNECT_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body,
      });
      if (tok !== connectToken) return { ok: false, skipped: true };
      if (!startRes.ok) {
        connecting = false;
        message = startRes.message || mapWifiError(startRes.error);
        messageKind = "err";
        emit();
        return startRes;
      }

      const targetSsid = check.ssid;
      const deadline = nowFn() + CONNECT_MAX_WAIT_MS;
      while (nowFn() < deadline && tok === connectToken) {
        await sleepFn(connectPollMs);
        if (tok !== connectToken) return { ok: false, skipped: true };
        const pollRes = await requestJson(STATUS_URL, { method: "GET" });
        if (!pollRes.ok) {
          if (pollRes.error === "unauthorized" || pollRes.error === "not_found") {
            connecting = false;
            message = pollRes.message;
            messageKind = "err";
            emit();
            return pollRes;
          }
          unreachableCount++;
          if (unreachableCount >= UNREACHABLE_HINT_AFTER) {
            recoveryHint = true;
            message = `Ryvo disconnected from this address while joining "${targetSsid}". It may now be at a new IP address.`;
            messageKind = "warn";
          }
          emit();
          continue;
        }

        const parsed = parseStatusResponse(pollRes.data);
        if (!parsed.ok) continue;
        status = parsed.status;
        if (status.mdns) lastKnownMdns = status.mdns;
        if (status.apSsid) lastKnownApSsid = status.apSsid;
        unreachableCount = 0;
        recoveryHint = false;

        if (status.state === "connecting") {
          message = `Connecting Ryvo to "${targetSsid}"…`;
          messageKind = "warn";
          emit();
          continue;
        }
        if (status.state === "restoring") {
          message = status.error
            ? `${mapWifiError(status.error)} Reconnecting to previous network…`
            : "Restoring previous Wi-Fi network…";
          messageKind = "warn";
          emit();
          continue;
        }
        if (status.lastResult === "connected" && status.connected && status.ssid === targetSsid && status.ip) {
          connecting = false;
          message = `Connected to "${status.ssid}" (${status.ip}). Saved on Ryvo.`;
          messageKind = "ok";
          emit();
          return { ok: true, status: { ...status } };
        }
        if (status.lastResult === "failed") {
          connecting = false;
          const errCode = status.error || "connect_failed";
          message = mapWifiError(errCode);
          messageKind = "err";
          emit();
          return { ok: false, error: errCode, message, status: { ...status } };
        }
        emit();
      }

      if (tok === connectToken) {
        connecting = false;
        recoveryHint = true;
        message = `Stopped waiting for "${targetSsid}" at this address. Check the new address below or retry.`;
        messageKind = "warn";
        emit();
      }
      return { ok: false, error: "timeout", message, recoveryHint: true };
    }

    async function cancel() {
      const res = await requestJson(CANCEL_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: "",
      });
      if (res.ok) {
        message = "Cancelling connection attempt. Restoring previous network…";
        messageKind = "warn";
        emit();
      }
      return res;
    }

    return {
      getSnapshot,
      refreshStatus,
      startScan,
      connect,
      cancel,
    };
  }

  G.RyvoWifi = {
    create,
    STATUS_URL,
    SCAN_URL,
    CONNECT_URL,
    CANCEL_URL,
    validateCredentials,
    buildFormBody,
    parseStatusResponse,
    parseScanResponse,
    signalQuality,
    mapWifiError,
    buildRecoveryUrls,
  };
})(typeof globalThis !== "undefined" ? globalThis : window);

/* --- ryvo_app.js --- */
(() => {
  "use strict";

  const NLU = globalThis.RyvoNLU;
  const Voice = globalThis.RyvoVoice;
  const Gemini = globalThis.RyvoGemini;
  const Lang = globalThis.RyvoLang;
  const Memory = globalThis.RyvoMemory;
  const Sources = globalThis.RyvoSources;
  const Wifi = globalThis.RyvoWifi;

  // ---- The app's single config place ----------------------------------
  // Everything contractual or tunable lives here. ENTITY names and the
  // BUTTON_URL paths are API surface: they must match the ESPHome
  // entity names exactly (pinned by june/test_entity_contract.mjs).
  // Language packs live in june_lang.js; firmware-side tunables live in
  // the node YAML substitutions (counts, timezone, defaults).
  const DEFAULT_NAMES = [
    "Light",
    "Fan",
    "Spare 3",
    "Spare 4",
    "Spare 5",
    "Spare 6",
    "Spare 7",
    "Spare 8",
  ];
  const RELAY_NAMES = [
    "Relay 1",
    "Relay 2",
    "Relay 3",
    "Relay 4",
    "Relay 5",
    "Relay 6",
    "Relay 7",
    "Relay 8",
  ];
  const SWITCH_COUNT = RELAY_NAMES.length;
  const ENTITY = {
    autoMode: "Auto Mode",
    switchNames: "Switch Names",
    hiddenSwitches: "Hidden Switches",
    timerCommand: "Timer Command",
    fanThreshold: "Fan Temp Threshold",
    motionTimeout: "Motion Light Timeout",
  };
  const BUTTON_URL = {
    run: (i) => `/button/Routine%20Run%20${i + 1}/press`,
    stop: "/button/Routine%20Stop/press",
    queueCancel: "/button/Routine%20Queue%20Cancel/press",
    timerCancelAll: "/button/Timer%20Cancel%20All/press",
  };
  // Firmware update endpoints (ota_update.yaml). "install" starts the
  // download; the board restarts itself when done.
  const UPDATE_URL = {
    status: "/update/Firmware%20Update?detail=all",
    install: "/update/Firmware%20Update/install",
    check: "/button/Check%20for%20Updates/press",
    progress: "/sensor/Update%20Download%20Progress",
    statusText: "/text_sensor/Update%20Status",
    upload: "/update",
  };
  // REST command timeout.
  const CMD_TIMEOUT_MS = 5000;
  // No state for this long = treat the connection as lost (R1).
  const SSE_STALE_MS = 30000;
  // Minimum spacing between EventSource recreations (kickConnection).
  const KICK_THROTTLE_MS = 15000;
  // Stale beyond this (or no state at all) = run a sequential refresh.
  const REFRESH_STALE_MS = 15000;
  // First fallback refresh after boot if no state ever arrived.
  const FALLBACK_FIRST_WAIT_MS = 4000;
  // How often staleness is checked from the boot interval.
  const STALE_POLL_MS = 5000;
  // Active-timer countdown repaint rate.
  const TIMER_RENDER_MS = 1000;
  // How often to check whether outdoor weather is due for a refresh.
  const WEATHER_POLL_MS = 60000;
  const CHAT_KEY = "ryvo_chat_history";
  const MAX_CHAT_HISTORY = 50;
// Verified localStorage + the name/hidden-mask codec. Writes are read back because a silent storage failure would look like a saved setting that isn't there.
  // Verified localStorage helpers: never swallow write errors silently
  function probeStorage() {
    try {
      const k = "__ryvo_probe__";
      localStorage.setItem(k, "1");
      const ok = localStorage.getItem(k) === "1";
      localStorage.removeItem(k);
      return ok;
    } catch {
      return false;
    }
  }

  function safeGet(key, fallback) {
    try {
      const v = localStorage.getItem(key);
      return v === null ? fallback : v;
    } catch {
      return fallback;
    }
  }

  function saveLocalVerified(key, val) {
    try {
      localStorage.setItem(key, val);
      if (localStorage.getItem(key) !== val) {
        return { ok: false, error: "Browser did not keep this setting." };
      }
      return { ok: true };
    } catch (err) {
      return {
        ok: false,
        error: err && err.name === "QuotaExceededError"
          ? "Browser storage is full."
          : "Browser blocked saving settings.",
      };
    }
  }

  function cleanSwitchName(raw, idx) {
    return String(raw || "").replace(/\|/g, " ").trim().slice(0, 22) || DEFAULT_NAMES[idx];
  }

  function parseNamesStr(raw) {
    if (typeof raw !== "string" || !raw.trim()) return [...DEFAULT_NAMES];
    const parts = raw.split("|");
    return DEFAULT_NAMES.map((def, i) => cleanSwitchName(parts[i] || def, i));
  }

  function namesToStr(arr) {
    return arr.map((s, i) => cleanSwitchName(s, i)).join("|");
  }

  function maskToHidden(mask) {
    const m = Number.isFinite(mask) ? (Math.round(mask) & 255) : 0;
    return Array.from({ length: 8 }, (_, i) => Boolean(m & (1 << i)));
  }

  function hiddenToMask(arr) {
    let m = 0;
    for (let i = 0; i < SWITCH_COUNT; i++) {
      if (arr[i]) m |= (1 << i);
    }
    return m;
  }

  function loadChatHistory() {
    try {
      const raw = safeGet(CHAT_KEY, "");
      if (!raw) return [];
      const arr = JSON.parse(raw);
      if (!Array.isArray(arr)) return [];
      return arr
        .filter((m) => m && (m.role === "user" || m.role === "bot") && typeof m.text === "string" && m.text.trim())
        .map((m) => ({ role: m.role, text: m.text.slice(0, 600) }))
        .slice(-MAX_CHAT_HISTORY);
    } catch {
      return [];
    }
  }

  function ensureHeadTags() {
    document.title = "Ryvo · Room 1";
    if (!document.querySelector('meta[name="viewport"]')) {
      const vp = document.createElement("meta");
      vp.name = "viewport";
      vp.content = "width=device-width,initial-scale=1,viewport-fit=cover";
      document.head.appendChild(vp);
    }
    if (!document.querySelector('meta[name="theme-color"]')) {
      const tc = document.createElement("meta");
      tc.name = "theme-color";
      tc.id = "ryvo-theme-color";
      document.head.appendChild(tc);
    }
  }

// The single mutable app state + the serialized timer-op queue. Everything renders FROM state; only SSE and explicit user actions mutate it.
  function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  const storageAvailable = probeStorage();
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const savedTheme = safeGet("ryvo_theme", "");
  const voice = Voice.create({ defaultRate: 0.98, defaultPitch: 1.02 });
  const gemini = Gemini.create();
  const memory = Memory.create({ storage: storageAvailable ? window.localStorage : null });
  const sources = Sources.create({ storage: storageAvailable ? window.localStorage : null });
  const wifiMgr = Wifi.create({
    onUpdate: () => {
      if (typeof renderWifiSettings === "function") renderWifiSettings();
    },
  });

  const state = {
    theme: savedTheme === "dark" || savedTheme === "light" ? savedTheme : (prefersDark ? "dark" : "light"),
    view: "room",
    editing: false,
    relays: Array(8).fill(null),
    busy: Array(8).fill(false),
    names: [...DEFAULT_NAMES],
    hidden: Array(8).fill(false),
    draftNames: [...DEFAULT_NAMES],
    draftHidden: Array(8).fill(false),
    chatHistory: loadChatHistory(),
    autoMode: null,
    bmeConnected: null,
    mcpConnected: null,
    temp: null,
    hum: null,
    press: null,
    sensorAt: { temperature: 0, humidity: 0, pressure: 0 },
    mq2: null,
    motion: null,
    rssi: null,
    fanThresh: null,
    motionTimeout: null,
    uptime: null,
    timers: [],
    timersSyncedAt: 0,
    timerSig: "",
    timersBusy: false,
    allBusy: false,
    juneMemory: NLU.createMemory(),
    conn: "connecting",
    lastSeen: 0,
    gotAnyState: false,
    memories: memory.load(),
    routineSlots: Array(6).fill(""),
    routines: Array(6).fill(null),
    routineRunning: null,
    routineQueued: 0,
    timeSynced: null,
    nodeClock: "",
    routineStateAt: 0,
    routineBusy: false,
    rtEditSlot: -1,
    rtDraft: null,
  };

  // Seed Gemini context from persisted chat history (last 6 plain-text messages)
  gemini.setHistory(
    state.chatHistory.slice(-6).map((m) => ({
      role: m.role === "bot" ? "model" : "user",
      text: m.text,
    }))
  );

  // Serialize timer register writes so concurrent taps/commands never interleave
  let timerQueue = Promise.resolve();
  function runTimerOp(fn) {
    const next = timerQueue.then(fn, fn);
    timerQueue = next.catch(() => {});
    return next;
  }

  function disableAllConfirmButtons() {
    document.querySelectorAll(".msg-confirm-row button").forEach((b) => {
      b.disabled = true;
    });
    document.querySelectorAll(".msg-confirm-row").forEach((row) => {
      row.style.opacity = "0.45";
    });
  }

// Tiny DOM helpers shared by every builder and renderer.
  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function svgEl(pathMarkup) {
    const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    s.setAttribute("viewBox", "0 0 24 24");
    s.setAttribute("fill", "none");
    s.setAttribute("stroke", "currentColor");
    s.innerHTML = pathMarkup;
    return s;
  }

  const $ = (id) => document.getElementById(id);

  let toastTimer = null;
  function showToast(msg, kind = "ok") {
    const t = $("ryvoToast");
    if (!t) return;
    t.textContent = msg;
    t.className = "ryvo-toast show " + kind;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      t.className = "ryvo-toast";
    }, kind === "err" ? 3200 : 2000);
  }

// buildUI: constructs the whole DOM once at boot. The ids created here are what renderers and wireEvents talk to.
  function buildUI() {
    ensureHeadTags();
    const mount = document.querySelector("esp-app") || document.body;
    mount.textContent = "";

    const toast = el("div", "ryvo-toast", "Saved");
    toast.id = "ryvoToast";
    document.body.appendChild(toast);

    const shell = el("div", "app-shell");

    // Top bar (Room Plate unchanged)
    const topbar = el("header", "topbar");
    const left = el("div");
    const brand = el("div", "brand");
    brand.appendChild(el("span", "wordmark", "RYVO"));
    const roomTag = el("span", "room-tag", "Room 1");
    roomTag.id = "roomTag";
    brand.appendChild(roomTag);
    const connPill = el("div", "conn-pill warn");
    connPill.id = "connPill";
    connPill.appendChild(el("span", "conn-dot"));
    const connText = el("span", "", "Connecting…");
    connText.id = "connText";
    connPill.appendChild(connText);
    left.append(brand, connPill);

    const actions = el("div", "top-actions");
    const renameBtn = el("button", "tool-btn", "Rename");
    renameBtn.id = "editNamesBtn";
    renameBtn.type = "button";
    const themeBtn = el("button", "tool-btn");
    themeBtn.id = "themeBtn";
    themeBtn.type = "button";
    themeBtn.title = "Toggle light/dark mode";
    themeBtn.setAttribute("aria-label", "Toggle light or dark mode");
    const authBtn = el("button", "tool-btn");
    authBtn.id = "authBtn";
    authBtn.type = "button";
    authBtn.title = "Protected by HTTP Basic Auth";
    authBtn.setAttribute("aria-label", "Authentication status");
    authBtn.appendChild(svgEl('<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>'));
    actions.append(renameBtn, themeBtn, authBtn);
    topbar.append(left, actions);

    // Error banner
    const errBanner = el("div", "err-banner");
    errBanner.id = "errBanner";
    errBanner.setAttribute("role", "alert");
    const errInner = el("div");
    errInner.appendChild(el("span", "err-title", "Command failed"));
    const errText = el("span");
    errText.id = "errText";
    errInner.appendChild(errText);
    const errClose = el("button", "err-close", "Dismiss");
    errClose.id = "errClose";
    errClose.type = "button";
    errBanner.append(errInner, errClose);

    // Mobile tabs
    const tabs = el("nav", "view-tabs");
    tabs.setAttribute("aria-label", "Views");
    const tabRoom = el("button", "view-tab active", "Room Plate");
    tabRoom.id = "tabRoom";
    tabRoom.type = "button";
    const tabJune = el("button", "view-tab", "June");
    tabJune.id = "tabJune";
    tabJune.type = "button";
    tabs.append(tabRoom, tabJune);

    const workspace = el("div", "workspace");

    // Room pane (unchanged layout; hides hidden spares)
    const roomPane = el("section", "room-pane");
    roomPane.id = "roomPane";

    const telemetry = el("div", "telemetry");
    const mkMetric = (label, src, id, noteText, srcId, subId) => {
      const m = el("div", "metric");
      const lb = el("div", "metric-label");
      const srcEl = el("span", "", src);
      if (srcId) srcEl.id = srcId;
      lb.append(el("span", "", label), srcEl);
      const val = el("div", "metric-val missing", "—");
      val.id = id;
      m.append(lb, val);
      if (subId) {
        const sub = el("div", "metric-sub", "");
        sub.id = subId;
        m.appendChild(sub);
      }
      if (noteText !== undefined) {
        m.appendChild(el("div", "metric-note", noteText));
      }
      return m;
    };
    telemetry.append(
      mkMetric("Temp", "BME280", "mTemp", undefined, "mTempSrc", "mTempSub"),
      mkMetric("Humidity", "BME280", "mHum", undefined, "mHumSrc", "mHumSub"),
      mkMetric("Motion", "GPIO27", "mMotion"),
      mkMetric("Gas Voltage", "MQ-2", "mGas", "Not a safety alarm")
    );
    const mMotionSub = el("div", "metric-sub", "waiting…");
    mMotionSub.id = "mMotionSub";
    telemetry.children[2].appendChild(mMotionSub);

    const autoStrip = el("div", "auto-strip");
    const autoMeta = el("div", "auto-meta");
    const autoTitle = el("div", "auto-title");
    autoTitle.appendChild(el("span", "", "Auto Mode"));
    const autoStateTag = el("span", "room-tag", "—");
    autoStateTag.id = "autoStateTag";
    autoTitle.appendChild(autoStateTag);
    autoMeta.append(autoTitle, el("div", "auto-desc", "Motion controls light. Temp controls fan. MQ-2 controls nothing."));
    const autoToggle = el("button", "toggle-pill");
    autoToggle.id = "autoToggle";
    autoToggle.type = "button";
    autoToggle.setAttribute("aria-pressed", "false");
    autoToggle.setAttribute("aria-label", "Toggle Auto Mode");
    autoStrip.append(autoMeta, autoToggle);

    const timersStrip = el("div", "timers-strip");
    timersStrip.id = "timersStrip";
    const timersHead = el("div", "timers-head");
    timersHead.appendChild(el("span", "plate-title", "Active ESP32 Timers"));
    const cancelAllBtn = el("button", "reset-link", "Cancel all");
    cancelAllBtn.id = "cancelAllTimersBtn";
    cancelAllBtn.type = "button";
    timersHead.appendChild(cancelAllBtn);
    const timersList = el("div", "timers-list");
    timersList.id = "timersList";
    timersStrip.append(timersHead, timersList);

    const detailsBar = el("div", "details-bar");
    const detailsToggle = el("button", "details-toggle");
    detailsToggle.id = "detailsToggle";
    detailsToggle.type = "button";
    detailsToggle.appendChild(el("span", "", "Node Details & Diagnostics"));
    const detailsArrow = el("span", "", "+");
    detailsArrow.id = "detailsArrow";
    detailsToggle.appendChild(detailsArrow);

    const detailsBody = el("div", "details-body");
    detailsBody.id = "detailsBody";
    const mkDetail = (label, id, subId, wrapId) => {
      const box = el("div", "detail-kv" + (wrapId ? " hidden" : ""));
      if (wrapId) box.id = wrapId;
      box.appendChild(el("span", "", label));
      const strong = el("strong", "", "—");
      strong.id = id;
      box.appendChild(strong);
      if (subId) {
        const sub = el("div", "detail-sub", "");
        sub.id = subId;
        box.appendChild(sub);
      }
      return box;
    };
    const mkStepper = (label, id, onDelta) => {
      const box = el("div", "detail-kv");
      box.appendChild(el("span", "", label));
      const row = el("div", "stepper");
      const minus = el("button", "step-btn", "−");
      minus.type = "button";
      const val = el("strong", "", "—");
      val.id = id;
      const plus = el("button", "step-btn", "+");
      plus.type = "button";
      minus.addEventListener("click", () => onDelta(-1));
      plus.addEventListener("click", () => onDelta(1));
      row.append(minus, val, plus);
      box.appendChild(row);
      return box;
    };
    detailsBody.append(
      mkDetail("Pressure", "dPress", "dPressSub"),
      mkDetail("Wi-Fi Signal", "dWifi"),
      mkDetail("BME280 Sensor", "dBme"),
      mkDetail("MCP23017 Wall Switches", "dMcp"),
      mkStepper(ENTITY.fanThreshold, "dFanThresh", (d) => adjustNumber(ENTITY.fanThreshold, state.fanThresh, d * 0.5, 18, 40)),
      mkStepper(ENTITY.motionTimeout, "dMotTimeout", (d) => adjustNumber(ENTITY.motionTimeout, state.motionTimeout, d * 10, 10, 600)),
      mkDetail("Wind Speed", "dWxWindSpeed", "dWxWindSpeedSub", "dWxWindSpeedWrap"),
      mkDetail("Wind Direction", "dWxWindDir", "dWxWindDirSub", "dWxWindDirWrap"),
      mkDetail("UV Index", "dWxUv", "dWxUvSub", "dWxUvWrap"),
      mkDetail("Rain Prob", "dWxRain", "dWxRainSub", "dWxRainWrap")
    );
    detailsBar.append(detailsToggle, detailsBody);

    const plateWrap = el("div", "plate-wrap");
    const plateHead = el("div", "plate-head");
    plateHead.appendChild(el("span", "plate-title", "8-Channel Switch Plate"));
    const activeCount = el("span", "plate-count", "0 / 8 ON");
    activeCount.id = "activeCount";
    plateHead.appendChild(activeCount);

    const editHint = el("div", "edit-hint");
    editHint.id = "editHint";
    editHint.appendChild(el("span", "", "Tap Done to save names on Ryvo (all phones)"));
    const resetNamesBtn = el("button", "reset-link", "Reset defaults");
    resetNamesBtn.id = "resetNamesBtn";
    resetNamesBtn.type = "button";
    editHint.appendChild(resetNamesBtn);

    const switchPlate = el("div", "switch-plate");
    switchPlate.id = "switchPlate";

    const confirmSheet = el("div", "confirm-sheet");
    confirmSheet.id = "allOnConfirm";
    confirmSheet.appendChild(el("div", "confirm-copy", "Turn on all 8 switches? Make sure connected loads are safe before confirming."));
    const cActions = el("div", "confirm-actions");
    const allOnCancel = el("button", "btn-ghost", "Cancel");
    allOnCancel.id = "allOnCancel";
    allOnCancel.type = "button";
    const allOnYes = el("button", "btn-solid-accent", "Confirm All On");
    allOnYes.id = "allOnYes";
    allOnYes.type = "button";
    cActions.append(allOnCancel, allOnYes);
    confirmSheet.appendChild(cActions);

    const masterRow = el("div", "master-row");
    const allOffBtn = el("button", "master-btn master-off", "All Off");
    allOffBtn.id = "allOffBtn";
    allOffBtn.type = "button";
    const allOnBtn = el("button", "master-btn master-on", "All On");
    allOnBtn.id = "allOnBtn";
    allOnBtn.type = "button";
    masterRow.append(allOffBtn, allOnBtn);

    plateWrap.append(plateHead, editHint, switchPlate, confirmSheet, masterRow);
    roomPane.append(telemetry, autoStrip, timersStrip, detailsBar, plateWrap);

    // SIMPLIFIED JUNE PANE (consumer app feel)
    const junePane = el("aside", "june-pane hidden-pane");
    junePane.id = "junePane";

    const juneHead = el("div", "june-head");
    const juneBrand = el("div", "june-brand");
    juneBrand.appendChild(el("span", "june-title", "June"));
    const juneDot = el("span", "june-dot");
    juneDot.id = "juneDot";
    juneDot.title = "Connecting";
    juneDot.setAttribute("aria-label", "Connection status");
    juneBrand.appendChild(juneDot);

    const settingsBtn = el("button", "gear-btn");
    settingsBtn.id = "openSettingsBtn";
    settingsBtn.type = "button";
    settingsBtn.setAttribute("aria-label", "Settings");
    settingsBtn.appendChild(svgEl(
      '<circle cx="12" cy="12" r="3"/>'
      + '<path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9c0 .7.4 1.3 1 1.5H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z"/>'
    ));
    juneHead.append(juneBrand, settingsBtn);

    // Compact active timer bar (shown only when a timer is active)
    const juneTimerBar = el("div", "june-timer-bar");
    juneTimerBar.id = "juneTimerBar";
    const juneTimerText = el("span", "", "");
    juneTimerText.id = "juneTimerText";
    const juneTimerCancel = el("button", "", "Cancel");
    juneTimerCancel.id = "juneTimerCancel";
    juneTimerCancel.type = "button";
    juneTimerBar.append(juneTimerText, juneTimerCancel);

    // Clean chat thread (no chip row, no technical text)
    const chatLog = el("div", "chat-log");
    chatLog.id = "chatLog";

    // Fixed bottom composer
    const composer = el("div", "composer");
    const micBtn = el("button", "mic-btn hidden", "Mic");
    micBtn.id = "micBtn";
    micBtn.type = "button";
    const chatInput = document.createElement("input");
    chatInput.id = "chatInput";
    chatInput.type = "text";
    chatInput.placeholder = "Message June…";
    chatInput.setAttribute("enterkeyhint", "send");
    chatInput.setAttribute("autocomplete", "off");
    const sendBtn = el("button", "send-btn");
    sendBtn.id = "chatSend";
    sendBtn.type = "button";
    sendBtn.setAttribute("aria-label", "Send");
    sendBtn.appendChild(svgEl('<path d="M5 12h14M13 5l7 7-7 7"/>'));
    composer.append(micBtn, chatInput, sendBtn);

    junePane.append(juneHead, juneTimerBar, chatLog, composer);
    workspace.append(roomPane, junePane);

    const footer = el("footer", "foot-meta");
    const footLeft = el("span", "", "ESPHome 2026.6.5 · Offline Local UI");
    footLeft.id = "footLeft";
    footer.append(footLeft, el("span", "", "Relays OFF at boot"));

    shell.append(topbar, errBanner, tabs, workspace, footer);
    mount.appendChild(shell);

    // Unified Settings Sheet (mounted on body)
    const backdrop = el("div", "settings-backdrop");
    backdrop.id = "settingsBackdrop";
    const sheet = el("div", "settings-sheet");
    const sHead = el("div", "settings-head");
    sHead.appendChild(el("span", "settings-title", "Settings"));
    const closeSettingsBtn = el("button", "settings-pill-btn", "Done");
    closeSettingsBtn.id = "closeSettingsBtn";
    closeSettingsBtn.type = "button";
    sHead.appendChild(closeSettingsBtn);

    const sBody = el("div", "settings-body");

    if (!storageAvailable) {
      const warnBox = el("div", "s-badge err", "This browser is blocking saved settings. Switch names still save on Ryvo.");
      sBody.appendChild(warnBox);
    }

    // Switches section (saved on ESP32 NVS)
    const swSec = el("div", "s-sec");
    const swHead = el("div", "s-head");
    swHead.appendChild(el("span", "s-title", "Switches"));
    swHead.appendChild(el("span", "s-badge ok", "Saved on Ryvo"));
    swSec.append(swHead, el("div", "s-sub", "Shared across every phone. Hide unused spares to keep the Room Plate clean."));
    const swEditor = el("div", "s-sw-list");
    swEditor.id = "swEditor";
    const swBtns = el("div", "s-btn-row");
    const saveSwitchesBtn = el("button", "s-btn-primary", "Save switches");
    saveSwitchesBtn.id = "saveSwitchesBtn";
    saveSwitchesBtn.type = "button";
    const resetSwitchesBtn = el("button", "s-btn-secondary", "Reset defaults");
    resetSwitchesBtn.id = "resetSwitchesBtn";
    resetSwitchesBtn.type = "button";
    swBtns.append(saveSwitchesBtn, resetSwitchesBtn);
    swSec.append(swEditor, swBtns);

    // Appearance section
    const themeSec = el("div", "s-sec");
    themeSec.appendChild(el("span", "s-title", "Appearance"));
    const seg = el("div", "s-seg");
    const segLight = el("button", "", "Light");
    segLight.id = "segLight";
    segLight.type = "button";
    const segDark = el("button", "", "Dark");
    segDark.id = "segDark";
    segDark.type = "button";
    seg.append(segLight, segDark);
    themeSec.appendChild(seg);

    // Voice section
    const voiceSec = el("div", "s-sec");
    const voiceRow = el("div", "s-row");
    voiceRow.appendChild(el("span", "s-title", "June voice"));
    const speakToggle = el("button", "s-toggle on");
    speakToggle.id = "speakToggle";
    speakToggle.type = "button";
    speakToggle.setAttribute("aria-label", "Speak replies");
    voiceRow.appendChild(speakToggle);
    const vSelect = document.createElement("select");
    vSelect.id = "voiceSelect";
    vSelect.className = "s-field";
    const vRanges = el("div", "s-range-row");
    const mkRange = (label, id, valId, min, max, step) => {
      const box = el("div");
      const lb = document.createElement("label");
      lb.appendChild(el("span", "", label));
      const vv = el("strong", "", "1.00");
      vv.id = valId;
      lb.appendChild(vv);
      const inp = document.createElement("input");
      inp.type = "range";
      inp.id = id;
      inp.min = String(min);
      inp.max = String(max);
      inp.step = String(step);
      box.append(lb, inp);
      return box;
    };
    vRanges.append(
      mkRange("Speed", "rateSlider", "rateReadout", 0.6, 1.6, 0.02),
      mkRange("Pitch", "pitchSlider", "pitchReadout", 0.7, 1.4, 0.02)
    );
    const vBtnRow = el("div", "s-btn-row");
    const previewBtn = el("button", "s-btn-secondary", "Preview voice");
    previewBtn.id = "previewVoiceBtn";
    previewBtn.type = "button";
    const stopSpeechBtn = el("button", "s-btn-secondary", "Stop");
    stopSpeechBtn.id = "stopSpeechBtn";
    stopSpeechBtn.type = "button";
    vBtnRow.append(previewBtn, stopSpeechBtn);
    const vNote = el("div", "s-sub", "Voices come from your phone.");
    vNote.id = "voiceNote";
    voiceSec.append(voiceRow, vSelect, vRanges, vBtnRow, vNote);

    // AI chat section
    const aiSec = el("div", "s-sec");
    const aiHead = el("div", "s-head");
    aiHead.appendChild(el("span", "s-title", "AI chat"));
    const aiBadge = el("span", "s-badge", "Off");
    aiBadge.id = "aiBadge";
    aiHead.appendChild(aiBadge);
    const aiKeyInput = document.createElement("input");
    aiKeyInput.type = "password";
    aiKeyInput.id = "aiKeyInput";
    aiKeyInput.className = "s-field";
    aiKeyInput.placeholder = "Paste Gemini API key";
    aiKeyInput.setAttribute("autocomplete", "off");
    aiKeyInput.setAttribute("spellcheck", "false");
    const aiModelInput = document.createElement("input");
    aiModelInput.type = "text";
    aiModelInput.id = "aiModelInput";
    aiModelInput.className = "s-field";
    aiModelInput.setAttribute("list", "geminiModels");
    aiModelInput.setAttribute("autocomplete", "off");
    aiModelInput.setAttribute("spellcheck", "false");
    const dl = document.createElement("datalist");
    dl.id = "geminiModels";
    ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-2.5-flash-lite"].forEach((m) => {
      const o = document.createElement("option");
      o.value = m;
      dl.appendChild(o);
    });
    const aiBtns = el("div", "s-btn-row");
    const aiSaveBtn = el("button", "s-btn-primary", "Save key");
    aiSaveBtn.id = "aiSaveBtn";
    aiSaveBtn.type = "button";
    const aiRemoveBtn = el("button", "s-btn-secondary", "Remove");
    aiRemoveBtn.id = "aiRemoveBtn";
    aiRemoveBtn.type = "button";
    aiBtns.append(aiSaveBtn, aiRemoveBtn);
    const aiNote = el(
      "div",
      "s-sub",
      "Saved only in this browser. Calls go straight to Google over HTTPS. Simple commands work offline."
    );
    aiNote.id = "aiNote";
    aiSec.append(aiHead, aiKeyInput, aiModelInput, dl, aiBtns, aiNote);

    // Chat history section
    const histSec = el("div", "s-sec");
    const histRow = el("div", "s-row");
    const histMeta = el("div");
    histMeta.appendChild(el("div", "s-title", "Chat history"));
    const histCount = el("div", "s-sub", "0 of 50 messages saved in this browser");
    histCount.id = "histCount";
    histMeta.appendChild(histCount);
    const clearChatBtn = el("button", "settings-pill-btn", "Clear");
    clearChatBtn.id = "clearChatBtn";
    clearChatBtn.type = "button";
    histRow.append(histMeta, clearChatBtn);
    histSec.appendChild(histRow);

    // Lock / safety note
    const lockSec = el("div", "s-sec");
    const lockRow = el("div", "s-row");
    const lockMeta = el("div");
    lockMeta.append(
      el("div", "s-title", "Protected by login"),
      el("div", "s-sub", "Your login protects this page and all switches. Switches stay off after a restart.")
    );
    lockRow.append(lockMeta, el("span", "s-badge ok", "Locked"));
    lockSec.appendChild(lockRow);

    // Routines section (saved and run on the ESP32)
    const rtSec = el("div", "s-sec");
    const rtHead = el("div", "s-head");
    rtHead.appendChild(el("span", "s-title", "Routines"));
    const rtSyncBadge = el("span", "s-badge", "…");
    rtSyncBadge.id = "rtSyncBadge";
    rtHead.appendChild(rtSyncBadge);
    const rtSub = el("div", "s-sub", "Saved on Ryvo and run there, even with this page closed. Only switches and delays: a routine can never turn everything on. After a restart nothing switches on by itself and missed schedules are skipped.");
    rtSub.id = "rtSub";
    const rtRunLine = el("div", "s-rt-run");
    rtRunLine.id = "rtRunLine";
    const rtRunText = el("span", "");
    rtRunText.id = "rtRunText";
    const rtStopBtn = el("button", "s-btn-secondary", "Stop");
    rtStopBtn.id = "rtStopBtn";
    rtStopBtn.type = "button";
    rtRunLine.append(rtRunText, rtStopBtn);
    const rtList = el("div", "");
    rtList.id = "rtList";
    const rtForm = el("div", "s-rt-form");
    rtForm.id = "rtForm";
    const rtNameInput = document.createElement("input");
    rtNameInput.type = "text";
    rtNameInput.id = "rtNameInput";
    rtNameInput.className = "s-field";
    rtNameInput.placeholder = "Routine name (e.g. good night)";
    rtNameInput.setAttribute("autocomplete", "off");
    rtNameInput.maxLength = 24;
    const rtStepList = el("div", "");
    rtStepList.id = "rtStepList";
    const rtAddStepBtn = el("button", "s-btn s-btn-secondary", "Add step");
    rtAddStepBtn.id = "rtAddStepBtn";
    rtAddStepBtn.type = "button";
    const rtSchedRow = el("div", "s-rt-schedrow");
    const rtSchedToggle = el("button", "s-toggle", "Daily");
    rtSchedToggle.id = "rtSchedToggle";
    rtSchedToggle.type = "button";
    rtSchedToggle.setAttribute("aria-label", "Run daily at a set time");
    const rtTimeInput = document.createElement("input");
    rtTimeInput.type = "time";
    rtTimeInput.id = "rtTimeInput";
    rtTimeInput.className = "s-field s-time";
    const rtDayWrap = el("div", "s-day-wrap");
    rtDayWrap.id = "rtDayWrap";
    ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"].forEach((d, i) => {
      const chip = el("button", "s-day-chip", d);
      chip.type = "button";
      chip.dataset.day = String(i);
      chip.addEventListener("click", () => {
        if (!state.rtDraft) return;
        state.rtDraft.sched.days ^= 1 << i;
        chip.classList.toggle("on", !!(state.rtDraft.sched.days & (1 << i)));
      });
      rtDayWrap.appendChild(chip);
    });
    rtSchedRow.append(rtSchedToggle, rtTimeInput, rtDayWrap);
    const rtFormBtns = el("div", "s-btn-row");
    const rtSaveBtn = el("button", "s-btn-primary", "Save to Ryvo");
    rtSaveBtn.id = "rtSaveBtn";
    rtSaveBtn.type = "button";
    const rtCancelBtn = el("button", "s-btn-secondary", "Cancel");
    rtCancelBtn.id = "rtCancelBtn";
    rtCancelBtn.type = "button";
    rtFormBtns.append(rtSaveBtn, rtCancelBtn);
    rtForm.append(rtNameInput, rtStepList, rtAddStepBtn, rtSchedRow, rtFormBtns);
    const rtBtns = el("div", "s-btn-row");
    const rtNewBtn = el("button", "s-btn-primary", "New routine");
    rtNewBtn.id = "rtNewBtn";
    rtNewBtn.type = "button";
    rtBtns.append(rtNewBtn);
    rtSec.append(rtHead, rtSub, rtRunLine, rtList, rtForm, rtBtns);

    // June's memory section (saved in this browser)
    const memSec = el("div", "s-sec");
    const memHead = el("div", "s-head");
    memHead.appendChild(el("span", "s-title", "June's memory"));
    memHead.appendChild(el("span", "s-badge ok", "This browser"));
    const memSub = el("div", "s-sub", "June only remembers what you ask, and uses it in replies. Say \"remember that…\" or \"forget that\". Never store passwords or keys here.");
    const memList = el("div", "");
    memList.id = "memList";
    const memAddRow = el("div", "s-rt-addrow");
    const memInput = document.createElement("input");
    memInput.type = "text";
    memInput.id = "memInput";
    memInput.className = "s-field";
    memInput.placeholder = "Ask June to remember something";
    memInput.setAttribute("autocomplete", "off");
    const memAddBtn = el("button", "s-btn s-btn-primary", "Remember");
    memAddBtn.id = "memAddBtn";
    memAddBtn.type = "button";
    memAddRow.append(memInput, memAddBtn);
    const memCount = el("div", "s-sub", "0 of 50 saved");
    memCount.id = "memCount";
    memSec.append(memHead, memSub, memList, memAddRow, memCount);

    // Data Sources section (browser-local preferences; ESP32 Auto Mode stays on physical BME280)
    const dsSec = el("div", "s-sec");
    const dsHead = el("div", "s-head");
    dsHead.appendChild(el("span", "s-title", "Data Sources"));
    const dsBadge = el("span", "s-badge", "BME280");
    dsBadge.id = "dsBadge";
    dsHead.appendChild(dsBadge);
    const dsSub = el(
      "div",
      "s-sub",
      "Choose display sources per parameter for this browser. ESP32 Auto Mode always uses the physical BME280. Connection: Wi-Fi (REST/SSE); BLE is unavailable on plain HTTP."
    );
    const dsLocRow = el("div", "s-ds-loc");
    const dsLat = document.createElement("input");
    dsLat.type = "number";
    dsLat.step = "any";
    dsLat.min = "-90";
    dsLat.max = "90";
    dsLat.id = "dsLat";
    dsLat.className = "s-field";
    dsLat.placeholder = "Latitude";
    dsLat.setAttribute("aria-label", "Weather latitude");
    const dsLon = document.createElement("input");
    dsLon.type = "number";
    dsLon.step = "any";
    dsLon.min = "-180";
    dsLon.max = "180";
    dsLon.id = "dsLon";
    dsLon.className = "s-field";
    dsLon.placeholder = "Longitude";
    dsLon.setAttribute("aria-label", "Weather longitude");
    const dsLocSaveBtn = el("button", "s-btn s-btn-primary", "Save");
    dsLocSaveBtn.id = "dsLocSaveBtn";
    dsLocSaveBtn.type = "button";
    dsLocRow.append(dsLat, dsLon, dsLocSaveBtn);
    const dsBtnRow = el("div", "s-btn-row");
    const dsGeoBtn = el("button", "s-btn-secondary", "Use location");
    dsGeoBtn.id = "dsGeoBtn";
    dsGeoBtn.type = "button";
    const dsRefreshBtn = el("button", "s-btn-secondary", "Refresh");
    dsRefreshBtn.id = "dsRefreshBtn";
    dsRefreshBtn.type = "button";
    const dsClearBtn = el("button", "s-btn-secondary", "Clear");
    dsClearBtn.id = "dsClearBtn";
    dsClearBtn.type = "button";
    dsBtnRow.append(dsGeoBtn, dsRefreshBtn, dsClearBtn);
    const dsStatus = el("div", "s-sub", "");
    dsStatus.id = "dsStatus";
    const dsParamList = el("div", "s-ds-list");
    dsParamList.id = "dsParamList";
    const dsAttrib = el("div", "s-sub");
    dsAttrib.append("Outdoor weather via ");
    const dsLink = document.createElement("a");
    dsLink.href = "https://open-meteo.com/";
    dsLink.target = "_blank";
    dsLink.rel = "noopener noreferrer";
    dsLink.className = "s-ds-link";
    dsLink.textContent = "Open-Meteo";
    dsAttrib.append(dsLink, " (CC BY 4.0). Saved only in this browser.");
    dsSec.append(dsHead, dsSub, dsLocRow, dsBtnRow, dsStatus, dsParamList, dsAttrib);

    // Connectivity -> Wi-Fi section (ESP32-side scan + transactional provisioning; zero browser credential storage)
    const connSec = el("div", "s-sec");
    const connToggle = el("button", "s-wifi-toggle");
    connToggle.id = "connToggle";
    connToggle.type = "button";
    connToggle.setAttribute("aria-expanded", "false");
    const connLeft = el("span", "s-head");
    connLeft.appendChild(el("span", "s-title", "Connectivity"));
    const wifiBadge = el("span", "s-badge", "Wi-Fi");
    wifiBadge.id = "wifiBadge";
    connLeft.appendChild(wifiBadge);
    const connArrow = el("span", "s-wifi-arrow", "+");
    connArrow.id = "connArrow";
    connToggle.append(connLeft, connArrow);

    const wifiPanel = el("div", "s-wifi-panel");
    wifiPanel.id = "wifiPanel";
    wifiPanel.appendChild(el("div", "s-sub", "Wi-Fi · Scan and switch Ryvo's network. New credentials are saved on Ryvo only after a verified connection. Passwords are never shown or stored in this browser."));

    const wifiKv = el("div", "s-wifi-kv");
    wifiKv.id = "wifiKv";
    const mkWifiKv = (label, id) => {
      const box = el("div", "s-wifi-cell");
      box.appendChild(el("span", "", label));
      const strong = el("strong", "", "—");
      strong.id = id;
      box.appendChild(strong);
      return box;
    };
    wifiKv.append(
      mkWifiKv("Status", "wfState"),
      mkWifiKv("SSID", "wfSsid"),
      mkWifiKv("Signal", "wfRssi"),
      mkWifiKv("IP Address", "wfIp"),
      mkWifiKv("Hostname", "wfMdns"),
      mkWifiKv("Credentials", "wfCred")
    );

    const wifiBtns = el("div", "s-btn-row");
    const wifiScanBtn = el("button", "s-btn-secondary", "Scan Networks");
    wifiScanBtn.id = "wifiScanBtn";
    wifiScanBtn.type = "button";
    const wifiRefreshBtn = el("button", "s-btn-secondary", "Refresh");
    wifiRefreshBtn.id = "wifiRefreshBtn";
    wifiRefreshBtn.type = "button";
    const wifiCancelBtn = el("button", "s-btn-secondary hidden", "Cancel");
    wifiCancelBtn.id = "wifiCancelBtn";
    wifiCancelBtn.type = "button";
    wifiBtns.append(wifiScanBtn, wifiRefreshBtn, wifiCancelBtn);

    const wifiNetList = el("div", "s-wifi-list");
    wifiNetList.id = "wifiNetList";

    const wifiSsidInput = document.createElement("input");
    wifiSsidInput.type = "text";
    wifiSsidInput.id = "wifiSsidInput";
    wifiSsidInput.className = "s-field";
    wifiSsidInput.maxLength = 32;
    wifiSsidInput.placeholder = "Network name (SSID)";
    wifiSsidInput.setAttribute("autocomplete", "off");
    wifiSsidInput.setAttribute("spellcheck", "false");
    wifiSsidInput.setAttribute("aria-label", "Wi-Fi network name");

    const wifiHiddenLabel = document.createElement("label");
    wifiHiddenLabel.className = "s-wifi-chk";
    const wifiHiddenChk = document.createElement("input");
    wifiHiddenChk.type = "checkbox";
    wifiHiddenChk.id = "wifiHiddenChk";
    wifiHiddenLabel.append(wifiHiddenChk, el("span", "", "Hidden network"));

    const wifiPwRow = el("div", "s-wifi-pwrow");
    const wifiPassInput = document.createElement("input");
    wifiPassInput.type = "password";
    wifiPassInput.id = "wifiPassInput";
    wifiPassInput.className = "s-field";
    wifiPassInput.maxLength = 64;
    wifiPassInput.placeholder = "Password (blank for open)";
    wifiPassInput.setAttribute("autocomplete", "new-password");
    wifiPassInput.setAttribute("spellcheck", "false");
    wifiPassInput.setAttribute("aria-label", "Wi-Fi password");
    const wifiPwToggle = el("button", "s-btn s-btn-secondary", "Show");
    wifiPwToggle.id = "wifiPwToggle";
    wifiPwToggle.type = "button";
    wifiPwRow.append(wifiPassInput, wifiPwToggle);

    const wifiConnectRow = el("div", "s-btn-row");
    const wifiConnectBtn = el("button", "s-btn-primary", "Connect");
    wifiConnectBtn.id = "wifiConnectBtn";
    wifiConnectBtn.type = "button";
    wifiConnectRow.appendChild(wifiConnectBtn);

    const wifiMsg = el("div", "s-sub", "");
    wifiMsg.id = "wifiMsg";

    const wifiRecovery = el("div", "s-wifi-recovery");
    wifiRecovery.id = "wifiRecovery";
    const wifiRecText = el("div", "s-sub", "");
    wifiRecText.id = "wifiRecText";
    const wifiRecLinks = el("div", "s-wifi-links");
    const wifiMdnsLink = document.createElement("a");
    wifiMdnsLink.id = "wifiMdnsLink";
    wifiMdnsLink.className = "s-ds-link";
    wifiMdnsLink.textContent = "Open mDNS address";
    const wifiApLink = document.createElement("a");
    wifiApLink.id = "wifiApLink";
    wifiApLink.className = "s-ds-link";
    wifiApLink.href = "http://192.168.4.1/";
    wifiApLink.textContent = "Fallback portal (192.168.4.1)";
    wifiRecLinks.append(wifiMdnsLink, wifiApLink);
    wifiRecovery.append(wifiRecText, wifiRecLinks);

    wifiPanel.append(wifiKv, wifiBtns, wifiNetList, wifiSsidInput, wifiHiddenLabel, wifiPwRow, wifiConnectRow, wifiMsg, wifiRecovery);
    connSec.append(connToggle, wifiPanel);

    sBody.append(swSec, themeSec, voiceSec, aiSec, rtSec, memSec, dsSec, connSec, buildUpdateSection(), histSec, lockSec);
    sheet.append(sHead, sBody);
    backdrop.appendChild(sheet);
    document.body.appendChild(backdrop);
  }

// Renderers: pure state-in, DOM-out after every SSE update or user action. No renderer talks to the network.
  function showError(msg) {
    $("errText").textContent = msg;
    $("errBanner").classList.add("show");
  }

  function clearError() {
    $("errBanner").classList.remove("show");
  }

  function setTheme(t, persist = false) {
    state.theme = t;
    document.documentElement.setAttribute("data-theme", t);
    $("segLight").classList.toggle("active", t === "light");
    $("segDark").classList.toggle("active", t === "dark");
    const meta = $("ryvo-theme-color");
    if (meta) meta.content = t === "dark" ? "#10110f" : "#f3f0ea";
    const btn = $("themeBtn");
    btn.textContent = "";
    btn.appendChild(
      svgEl(
        t === "dark"
          ? '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4m11.4-11.4 1.4-1.4"/>'
          : '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/>'
      )
    );
    if (persist) {
      const r = saveLocalVerified("ryvo_theme", t);
      showToast(r.ok ? "Saved" : `Couldn't save theme: ${r.error}`, r.ok ? "ok" : "err");
    }
  }

  function setConn(status, label) {
    state.conn = status;
    const pill = $("connPill");
    pill.className = "conn-pill" + (status === "live" ? "" : status === "offline" ? " offline" : " warn");
    $("connText").textContent = label;
    const jd = $("juneDot");
    jd.className = "june-dot" + (status === "live" ? " live" : status === "offline" ? " offline" : "");
    jd.title = status === "live" ? "Connected" : (status === "offline" ? "Reconnecting" : "Connecting");
  }

  function fmtUptime(sec) {
    if (sec === null || sec === undefined) return "";
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    return h > 0 ? `Up ${h}h ${m}m` : `Up ${m}m`;
  }

  function fmtClock(sec) {
    const s = Math.max(0, Math.round(sec));
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const r = s % 60;
    if (h > 0) return `${h}h ${m}m ${r}s`;
    if (m > 0) return `${m}m ${String(r).padStart(2, "0")}s`;
    return `${r}s`;
  }

  function isValidNum(v) {
    return typeof v === "number" && Number.isFinite(v);
  }

  function getPhysicalSnapshot() {
    return {
      bmeConnected: state.bmeConnected,
      temperature: state.temp,
      humidity: state.hum,
      pressure: state.press,
      timestamps: state.sensorAt,
    };
  }

  function renderResolvedMetric(reading, valId, srcId, subId) {
    const valEl = $(valId);
    const srcEl = $(srcId);
    const subEl = $(subId);
    if (!valEl) return;
    if (reading && reading.available) {
      valEl.textContent = sources.formatValue(reading);
      valEl.className = "metric-val";
      if (srcEl) {
        srcEl.textContent = reading.source === "phone_weather" ? "Weather" : "BME280";
      }
      if (subEl) {
        subEl.textContent = sources.describeSource(reading);
      }
    } else {
      const rsn = reading ? reading.reason : "unavailable";
      valEl.textContent = rsn === "connecting" ? "connecting…" : (rsn === "disconnected" ? "not connected" : "Unavailable");
      valEl.className = "metric-val missing";
      if (srcEl) {
        const mode = sources.getPrefs().modes[reading && reading.parameter];
        srcEl.textContent = mode === "phone_weather" ? "Weather" : (mode === "bme280" ? "BME280" : "Auto");
      }
      if (subEl) {
        if (rsn === "stale" && reading.lastKnown) {
          const age = sources.formatAge(reading.lastKnown.timestamp);
          subEl.textContent = `${reading.isCached ? "Cached · " : ""}Stale${age ? " · " + age : ""}`;
        } else if (rsn === "no_location") {
          subEl.textContent = "Set location in Settings";
        } else if (rsn === "disconnected") {
          subEl.textContent = "BME280 · Indoor";
        } else {
          subEl.textContent = rsn === "connecting" ? "Indoor" : "Unavailable";
        }
      }
    }
  }

  function renderResolvedDetail(reading, valId, subId, wrapId, showWhenWx) {
    const wrap = wrapId ? $(wrapId) : null;
    if (wrap) wrap.classList.toggle("hidden", !showWhenWx);
    const valEl = $(valId);
    const subEl = $(subId);
    if (!valEl) return;
    if (reading && reading.available) {
      valEl.textContent = sources.formatValue(reading);
      valEl.className = "";
      if (subEl) subEl.textContent = sources.describeSource(reading);
    } else {
      const rsn = reading ? reading.reason : "unavailable";
      valEl.textContent = rsn === "connecting" ? "—" : (rsn === "disconnected" ? "not connected" : "Unavailable");
      valEl.className = rsn === "connecting" ? "" : "missing";
      if (subEl) {
        if (rsn === "stale" && reading.lastKnown) {
          const age = sources.formatAge(reading.lastKnown.timestamp);
          subEl.textContent = `${reading.isCached ? "Cached · " : ""}Stale${age ? " · " + age : ""}`;
        } else if (rsn === "no_location") {
          subEl.textContent = "Set location in Settings";
        } else if (rsn === "disconnected") {
          subEl.textContent = "BME280 · Indoor";
        } else if (rsn === "disabled") {
          subEl.textContent = "Off";
        } else {
          subEl.textContent = rsn === "connecting" ? "" : "Unavailable";
        }
      }
    }
  }

  function renderTelemetry() {
    const resolved = sources.resolveAll(getPhysicalSnapshot());
    const dsStatus = sources.getStatus();
    const wxActive = dsStatus.hasLocation || dsStatus.fetchedAt > 0;
    const modes = sources.getPrefs().modes;

    renderResolvedMetric(resolved.temperature, "mTemp", "mTempSrc", "mTempSub");
    renderResolvedMetric(resolved.humidity, "mHum", "mHumSrc", "mHumSub");
    renderResolvedDetail(resolved.pressure, "dPress", "dPressSub", null, true);

    renderResolvedDetail(resolved.wind_speed, "dWxWindSpeed", "dWxWindSpeedSub", "dWxWindSpeedWrap", wxActive && modes.wind_speed !== "off");
    renderResolvedDetail(resolved.wind_direction, "dWxWindDir", "dWxWindDirSub", "dWxWindDirWrap", wxActive && modes.wind_direction !== "off");
    renderResolvedDetail(resolved.uv_index, "dWxUv", "dWxUvSub", "dWxUvWrap", wxActive && modes.uv_index !== "off");
    renderResolvedDetail(resolved.rain_probability, "dWxRain", "dWxRainSub", "dWxRainWrap", wxActive && modes.rain_probability !== "off");

    if (state.motion === true) {
      $("mMotion").textContent = "Motion";
      $("mMotion").className = "metric-val motion-on";
      $("mMotionSub").textContent = "detected";
    } else if (state.motion === false) {
      $("mMotion").textContent = "Clear";
      $("mMotion").className = "metric-val";
      $("mMotionSub").textContent = "idle";
    } else {
      $("mMotion").textContent = "—";
      $("mMotion").className = "metric-val missing";
      $("mMotionSub").textContent = "waiting…";
    }

    if (isValidNum(state.mq2)) {
      $("mGas").textContent = state.mq2.toFixed(2) + " V";
      $("mGas").className = "metric-val";
    } else {
      $("mGas").textContent = state.gotAnyState ? "not connected" : "—";
      $("mGas").className = "metric-val missing";
    }

    $("dBme").textContent = state.bmeConnected === true ? "connected" : (state.bmeConnected === false ? "not connected" : "—");
    $("dBme").className = state.bmeConnected === false ? "missing" : "";
    $("dMcp").textContent = state.mcpConnected === true ? "connected" : (state.mcpConnected === false ? "not connected" : "—");
    $("dMcp").className = state.mcpConnected === false ? "missing" : "";
    $("dWifi").textContent = isValidNum(state.rssi) ? Math.round(state.rssi) + " dBm" : "—";
    $("dFanThresh").textContent = isValidNum(state.fanThresh) ? state.fanThresh.toFixed(1) + " °C" : "—";
    $("dMotTimeout").textContent = isValidNum(state.motionTimeout) ? Math.round(state.motionTimeout) + " s" : "—";

    const autoOn = state.autoMode === true;
    $("autoToggle").setAttribute("aria-pressed", String(autoOn));
    $("autoStateTag").textContent = state.autoMode === null ? "—" : (autoOn ? "ON · Auto" : "OFF · Manual");
    if (state.uptime !== null) {
      $("footLeft").textContent = `ESPHome 2026.6.5 · ${fmtUptime(state.uptime)}`;
    }
  }

  function renderTimers(forceRebuild = false) {
    const strip = $("timersStrip");
    const list = $("timersList");
    const jBar = $("juneTimerBar");
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    const active = state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
    strip.classList.toggle("show", active.length > 0);
    const cancelAllBtn = $("cancelAllTimersBtn");
    cancelAllBtn.style.display = active.length > 1 ? "inline" : "none";
    cancelAllBtn.disabled = state.timersBusy;

    // Compact June timer bar (shows next soonest timer cleanly)
    jBar.classList.toggle("show", active.length > 0);
    if (active.length > 0) {
      const soonest = [...active].sort((a, b) => a.rem - b.rem)[0];
      const nm = state.names[soonest.ch - 1] || RELAY_NAMES[soonest.ch - 1];
      const extra = active.length > 1 ? ` (+${active.length - 1} more)` : "";
      $("juneTimerText").textContent = `${nm} ${soonest.act === 1 ? "on" : "off"} in ${fmtClock(soonest.rem)}${extra}`;
      $("juneTimerCancel").disabled = state.timersBusy;
      $("juneTimerCancel").dataset.ch = String(active.length > 1 ? 9 : soonest.ch);
      $("juneTimerCancel").textContent = active.length > 1 ? "Cancel all" : "Cancel";
    }

    const sig = active.map((t) => `${t.ch}:${t.act}:${state.names[t.ch - 1] || ""}`).join("|") + `:${state.timersBusy}`;
    if (!forceRebuild && sig === state.timerSig && list.children.length === active.length) {
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        const name = state.names[t.ch - 1] || RELAY_NAMES[t.ch - 1];
        const actWord = t.act === 1 ? "ON" : "OFF";
        const span = list.children[i].querySelector(".timer-text");
        if (span) span.textContent = `${name} ${actWord} in ${fmtClock(t.rem)}`;
      }
      return;
    }

    state.timerSig = sig;
    list.textContent = "";
    for (const t of active) {
      const row = el("div", "timer-row");
      const name = state.names[t.ch - 1] || RELAY_NAMES[t.ch - 1];
      const actWord = t.act === 1 ? "ON" : "OFF";
      const txt = el("span", "timer-text", `${name} ${actWord} in ${fmtClock(t.rem)}`);
      const btn = el("button", "timer-cancel-btn", state.timersBusy ? "…" : "Cancel");
      btn.type = "button";
      btn.disabled = state.timersBusy;
      btn.addEventListener("click", async () => {
        const res = await cancelTimerCmd(t.ch);
        if (!res.ok) showError(res.error);
      });
      row.append(txt, btn);
      list.appendChild(row);
    }
  }

  function renderPlate() {
    const plate = $("switchPlate");
    plate.textContent = "";
    let visibleCount = 0;
    let onCount = 0;
    for (let i = 0; i < SWITCH_COUNT; i++) {
      if (!state.editing && state.hidden[i]) continue;
      visibleCount++;
      if (state.relays[i] === true) onCount++;
    }
    $("activeCount").textContent = `${onCount} / ${visibleCount} ON`;
    $("editHint").classList.toggle("show", state.editing);
    $("editNamesBtn").classList.toggle("active", state.editing);
    $("editNamesBtn").textContent = state.editing ? "Done" : "Rename";

    for (let i = 0; i < SWITCH_COUNT; i++) {
      if (!state.editing && state.hidden[i]) continue;
      const isOn = state.relays[i] === true;
      const isUnknown = state.relays[i] === null;
      const tile = el(state.editing ? "div" : "button", "sw-tile" + (isOn ? " on" : "") + (state.busy[i] ? " busy" : ""));
      if (!state.editing) {
        tile.type = "button";
        tile.disabled = state.busy[i];
        tile.addEventListener("click", () => toggleRelay(i));
      }

      const top = el("div", "sw-top");
      top.append(el("span", "sw-ch", String(i + 1).padStart(2, "0")), el("span", "led"));
      const mid = el("div", "sw-mid");

      if (state.editing) {
        const inp = document.createElement("input");
        inp.className = "sw-rename-input";
        inp.value = state.draftNames[i];
        inp.maxLength = 22;
        inp.setAttribute("aria-label", `Name for switch ${i + 1}`);
        inp.addEventListener("input", () => {
          state.draftNames[i] = inp.value;
        });
        mid.appendChild(inp);
      } else {
        const nm = el("span", "sw-name", state.names[i]);
        const st = el("span", "sw-state", state.busy[i] ? "…" : (isUnknown ? "—" : (isOn ? "ON" : "OFF")));
        mid.append(nm, st);
      }
      tile.append(top, mid);
      plate.appendChild(tile);
    }
  }

  function renderSwitchEditor() {
    const wrap = $("swEditor");
    wrap.textContent = "";
    for (let i = 0; i < SWITCH_COUNT; i++) {
      const row = el("div", "s-sw-row");
      row.appendChild(el("span", "s-sw-num", String(i + 1)));
      const inp = document.createElement("input");
      inp.className = "s-field";
      inp.value = state.draftNames[i];
      inp.maxLength = 22;
      inp.setAttribute("aria-label", `Switch ${i + 1} name`);
      inp.addEventListener("input", () => {
        state.draftNames[i] = inp.value;
      });
      const vis = el("button", "s-vis-btn" + (state.draftHidden[i] ? "" : " shown"), state.draftHidden[i] ? "Hidden" : "Shown");
      vis.type = "button";
      vis.addEventListener("click", () => {
        state.draftHidden[i] = !state.draftHidden[i];
        vis.className = "s-vis-btn" + (state.draftHidden[i] ? "" : " shown");
        vis.textContent = state.draftHidden[i] ? "Hidden" : "Shown";
      });
      row.append(inp, vis);
      wrap.appendChild(row);
    }
  }

  function syncDataSourcesInputs() {
    const p = sources.getPrefs();
    const latEl = $("dsLat");
    const lonEl = $("dsLon");
    if (latEl) latEl.value = p.location ? String(p.location.lat) : "";
    if (lonEl) lonEl.value = p.location ? String(p.location.lon) : "";
  }

  function renderDataSourcesSettings() {
    const list = $("dsParamList");
    if (!list) return;
    const st = sources.getStatus();
    const prefs = sources.getPrefs();
    const resolved = sources.resolveAll(getPhysicalSnapshot());

    const badge = $("dsBadge");
    if (badge) {
      if (st.inFlight) {
        badge.textContent = "Updating…";
        badge.className = "s-badge warn";
      } else if (!st.needsWeather) {
        badge.textContent = "BME280";
        badge.className = "s-badge ok";
      } else if (!st.hasLocation) {
        badge.textContent = "No location";
        badge.className = "s-badge";
      } else if (!st.online) {
        badge.textContent = st.isFresh ? "Offline · Cached" : "Offline";
        badge.className = "s-badge warn";
      } else if (st.lastError && !st.isFresh) {
        badge.textContent = "Weather error";
        badge.className = "s-badge err";
      } else if (st.isFresh) {
        badge.textContent = st.isCached ? "Cached" : "Weather OK";
        badge.className = st.isCached ? "s-badge warn" : "s-badge ok";
      } else if (st.isStale) {
        badge.textContent = "Stale";
        badge.className = "s-badge warn";
      } else {
        badge.textContent = "Ready";
        badge.className = "s-badge";
      }
    }

    const statusEl = $("dsStatus");
    if (statusEl) {
      const parts = [];
      if (st.location) {
        const locLabel = st.locationSource === "geolocation" ? "Phone location" : "Manual location";
        parts.push(`${locLabel} (${st.location.lat}, ${st.location.lon})`);
      } else {
        parts.push("No weather location set.");
      }
      if (st.fetchedAt) {
        const age = sources.formatAge(st.fetchedAt);
        parts.push(`${st.isCached ? "Cached" : "Updated"}${age ? " " + age : ""}`);
      }
      if (st.lastError) parts.push(st.lastError);
      statusEl.textContent = parts.join(" · ");
    }

    const refreshBtn = $("dsRefreshBtn");
    if (refreshBtn) refreshBtn.disabled = st.inFlight || !st.hasLocation;
    const clearBtn = $("dsClearBtn");
    if (clearBtn) clearBtn.disabled = !st.hasLocation;

    list.textContent = "";
    for (const def of sources.PARAMS) {
      const r = resolved[def.key];
      const row = el("div", "s-ds-row");
      const meta = el("div", "s-ds-meta");
      const top = el("div", "s-ds-top");
      top.appendChild(el("span", "s-ds-name", def.label));
      const valText = r && r.available ? sources.formatValue(r) : (r && r.reason === "disabled" ? "Off" : "Unavailable");
      top.appendChild(el("span", "s-ds-val" + (r && r.available ? "" : " missing"), valText));
      const subParts = [sources.describeSource(r)];
      if (r && r.available && r.isFallback) subParts.push("Fallback");
      if (r && !r.available && r.reason === "stale" && r.lastKnown) {
        const age = sources.formatAge(r.lastKnown.timestamp);
        subParts.push(`Last: ${sources.formatValue({ ...r.lastKnown, available: true })}${age ? " (" + age + ")" : ""}`);
      }
      meta.append(top, el("div", "s-sub", subParts.join(" · ")));

      const sel = document.createElement("select");
      sel.className = "s-field s-ds-sel";
      sel.setAttribute("aria-label", `${def.label} data source`);
      for (const m of def.allowedModes) {
        const opt = document.createElement("option");
        opt.value = m;
        opt.textContent = sources.MODE_LABELS[m] || m;
        if (prefs.modes[def.key] === m) opt.selected = true;
        sel.appendChild(opt);
      }
      sel.addEventListener("change", () => {
        const res = sources.setMode(def.key, sel.value);
        if (!res.ok) {
          showToast(res.error || "Couldn't save source", "err");
        } else {
          showToast("Saved in this browser", "ok");
        }
        renderTelemetry();
        renderDataSourcesSettings();
        maybeRefreshWeather();
      });
      row.append(meta, sel);
      list.appendChild(row);
    }
  }

  let wifiSelectedLock = false;

  function renderWifiSettings() {
    const panel = $("wifiPanel");
    if (!panel) return;
    const snap = wifiMgr.getSnapshot();
    const st = snap.status;

    const badge = $("wifiBadge");
    if (badge) {
      if (snap.connecting || (st && (st.state === "connecting" || st.state === "restoring"))) {
        badge.textContent = st && st.state === "restoring" ? "Restoring…" : "Connecting…";
        badge.className = "s-badge warn";
      } else if (snap.scanning) {
        badge.textContent = "Scanning…";
        badge.className = "s-badge warn";
      } else if (st && st.connected) {
        badge.textContent = st.ssid || "Connected";
        badge.className = "s-badge ok";
      } else if (st && !st.connected) {
        badge.textContent = st.apActive ? "Fallback AP" : "Disconnected";
        badge.className = "s-badge err";
      } else {
        badge.textContent = "Wi-Fi";
        badge.className = "s-badge";
      }
    }

    if ($("wfState")) {
      $("wfState").textContent = st
        ? (st.state === "restoring" ? "Restoring…" : (snap.connecting || st.state === "connecting" ? "Connecting…" : (st.connected ? "Connected" : "Disconnected")))
        : "—";
      $("wfState").className = st && !st.connected ? "missing" : "";
    }
    if ($("wfSsid")) $("wfSsid").textContent = st && st.ssid ? st.ssid : "—";
    if ($("wfRssi")) {
      if (st && st.rssi !== null) {
        const q = Wifi.signalQuality(st.rssi);
        $("wfRssi").textContent = `${st.rssi} dBm (${q.label})`;
      } else {
        $("wfRssi").textContent = "—";
      }
    }
    if ($("wfIp")) $("wfIp").textContent = st && st.ip ? st.ip : "—";
    if ($("wfMdns")) $("wfMdns").textContent = st && st.mdns ? st.mdns : "—";
    if ($("wfCred")) {
      const c = st ? st.credSource : "none";
      $("wfCred").textContent = c === "saved" ? "Saved on Ryvo" : (c === "default" ? "Factory default" : "Not set");
    }

    const busy = snap.connecting || snap.scanning;
    if ($("wifiScanBtn")) $("wifiScanBtn").disabled = busy;
    if ($("wifiRefreshBtn")) $("wifiRefreshBtn").disabled = snap.connecting;
    if ($("wifiConnectBtn")) $("wifiConnectBtn").disabled = snap.connecting;
    if ($("wifiCancelBtn")) $("wifiCancelBtn").classList.toggle("hidden", !snap.connecting);

    const list = $("wifiNetList");
    if (list) {
      list.textContent = "";
      if (snap.networks.length) {
        for (const n of snap.networks) {
          const item = el("button", "s-wifi-net");
          item.type = "button";
          const current = $("wifiSsidInput") && $("wifiSsidInput").value.trim() === n.ssid;
          if (current) item.classList.add("selected");
          const left = el("span", "s-wifi-ssid", n.ssid);
          const right = el("span", "s-wifi-meta", `${n.rssi !== null ? n.rssi + " dBm · " : ""}${n.lock ? "Secured" : "Open"}`);
          item.append(left, right);
          item.addEventListener("click", () => {
            if ($("wifiSsidInput")) $("wifiSsidInput").value = n.ssid;
            if ($("wifiHiddenChk")) $("wifiHiddenChk").checked = false;
            wifiSelectedLock = n.lock;
            if ($("wifiPassInput")) {
              $("wifiPassInput").placeholder = n.lock ? "Enter Wi-Fi password" : "Open network (no password)";
              $("wifiPassInput").focus();
            }
            renderWifiSettings();
          });
          list.appendChild(item);
        }
        if (snap.hiddenCount > 0) {
          list.appendChild(el("div", "s-sub", `${snap.hiddenCount} hidden network${snap.hiddenCount === 1 ? "" : "s"} detected — tick Hidden network to enter manually.`));
        }
      }
    }

    const msgEl = $("wifiMsg");
    if (msgEl) {
      msgEl.textContent = snap.message || (st && st.apSsid ? `Fallback hotspot: ${st.apSsid} (192.168.4.1)` : "");
      msgEl.className = "s-sub" + (snap.messageKind === "err" ? " s-wifi-err" : (snap.messageKind === "ok" ? " s-wifi-ok" : ""));
    }

    const rec = $("wifiRecovery");
    if (rec) {
      const showRec = Boolean(snap.recoveryHint || (st && st.apActive));
      rec.classList.toggle("show", showRec);
      const mdnsUrl = snap.recovery.mdnsUrl;
      if ($("wifiRecText")) {
        $("wifiRecText").textContent = snap.recoveryHint
          ? `If Ryvo moved to another router or IP, try ${mdnsUrl || "your router's DHCP client list"}. If connection failed, reconnect to "${snap.recovery.apSsid}".`
          : `Fallback AP "${snap.recovery.apSsid}" is active for recovery.`;
      }
      if ($("wifiMdnsLink")) {
        $("wifiMdnsLink").style.display = mdnsUrl ? "inline" : "none";
        if (mdnsUrl) {
          $("wifiMdnsLink").href = mdnsUrl;
          $("wifiMdnsLink").textContent = mdnsUrl;
        }
      }
    }
  }

// Routine list + editor. Validation mirrors the firmware wire format; the ESP32 re-validates everything anyway.
  // ----- Routines (ESP32) -----
  function routineScheduleText(r) {
    if (!r.time) return "Manual";
    return `${NLU.daysDesc(r.days)} ${NLU.fmt12(r.time)}`;
  }

  function renderRoutines() {
    const list = $("rtList");
    if (!list) return;
    const badge = $("rtSyncBadge");
    if (badge) {
      if (state.timeSynced === true) {
        badge.textContent = state.nodeClock ? `Synced · ${state.nodeClock} IST` : "Time synced";
        badge.className = "s-badge ok";
      } else if (state.timeSynced === false) {
        badge.textContent = "Time not synced";
        badge.className = "s-badge err";
      } else {
        badge.textContent = "…";
        badge.className = "s-badge";
      }
    }
    const sub = $("rtSub");
    if (sub) {
      sub.textContent = state.timeSynced === false
        ? "Warning: Ryvo's clock isn't synced, so daily schedules won't run yet. It syncs on its own over the internet. Routines run on Ryvo with this page closed, can never turn everything on, and after a restart nothing switches on by itself."
        : "Saved on Ryvo and run there, even with this page closed. Only switches and delays: a routine can never turn everything on. After a restart nothing switches on by itself and missed schedules are skipped.";
    }
    const rl = $("rtRunLine");
    if (rl) {
      const run = state.routineRunning;
      const showLine = !!run || state.routineQueued > 0;
      rl.classList.toggle("show", showLine);
      if (run) {
        const nm = (state.routines[run.slot] && state.routines[run.slot].name) || run.name || "Routine";
        $("rtRunText").textContent = `Running "${nm}" — step ${Math.min(run.step + 1, run.of || run.step + 1)} of ${run.of || "?"}${run.wait > 0 ? `, ${fmtClock(run.wait)} left` : ""}${state.routineQueued > 0 ? ` · ${state.routineQueued} queued` : ""}`;
      } else if (showLine) {
        $("rtRunText").textContent = state.routineQueued === 1 ? "1 routine queued" : `${state.routineQueued} routines queued`;
      }
    }
    list.textContent = "";
    for (let i = 0; i < 6; i++) {
      const r = state.routines[i];
      const row = el("div", "s-rt-row");
      if (!r) {
        row.appendChild(el("span", "s-rt-empty", `Slot ${i + 1} · empty`));
        list.appendChild(row);
        continue;
      }
      const meta = el("div", "s-rt-meta");
      meta.appendChild(el("span", "s-rt-name", r.name));
      meta.appendChild(el("span", "s-rt-sched", routineScheduleText(r)));
      meta.appendChild(el("span", "s-rt-steps", NLU.describeSteps(r.steps, state.names)));
      const acts = el("div", "s-rt-actions");
      const runBtn = el("button", "s-btn s-btn-secondary", "Run");
      runBtn.type = "button";
      runBtn.addEventListener("click", async () => { await runRoutineCmd(i); });
      const editBtn = el("button", "s-btn s-btn-secondary", "Edit");
      editBtn.type = "button";
      editBtn.addEventListener("click", () => { openRtEditor(i); });
      const delBtn = el("button", "s-btn-danger", "Delete");
      delBtn.type = "button";
      delBtn.addEventListener("click", async () => {
        if (delBtn.dataset.armed === "1") {
          await deleteRoutineCmd(i);
        } else {
          delBtn.dataset.armed = "1";
          delBtn.textContent = "Confirm?";
          setTimeout(() => { delBtn.dataset.armed = ""; delBtn.textContent = "Delete"; }, 2500);
        }
      });
      acts.append(runBtn, editBtn, delBtn);
      row.append(meta, acts);
      list.appendChild(row);
    }
  }

  async function runRoutineCmd(i) {
    if (state.routineBusy) return;
    state.routineBusy = true;
    try {
      await apiFetch(BUTTON_URL.run(i), { method: "POST", body: "" });
      clearError();
      showToast("Routine started", "ok");
    } catch (err) {
      showError(`Could not start the routine: ${err.message}`);
    } finally {
      state.routineBusy = false;
    }
  }

  async function deleteRoutineCmd(i) {
    try {
      await setTextRaw(`Routine Slot ${i + 1}`, "");
      state.routineSlots[i] = "";
      state.routines[i] = null;
      renderRoutines();
      showToast("Routine deleted", "ok");
    } catch (err) {
      showError(`Could not delete the routine: ${err.message}`);
    }
  }

  function openRtEditor(slot) {
    const r = slot >= 0 ? state.routines[slot] : null;
    state.rtEditSlot = slot;
    state.rtDraft = {
      name: r ? r.name : "",
      steps: NLU.routineToDraftSteps(r ? r.steps : null),
      sched: r && r.time
        ? { on: true, time: r.time, days: r.days == null ? 127 : r.days }
        : { on: false, time: "22:00", days: 127 },
    };
    renderRtForm();
    $("rtForm").classList.add("open");
    $("rtNameInput").focus();
  }

  function closeRtEditor() {
    $("rtForm").classList.remove("open");
    state.rtEditSlot = -1;
    state.rtDraft = null;
  }

  function renderRtForm() {
    const d = state.rtDraft;
    if (!d) return;
    $("rtNameInput").value = d.name;
    const wrap = $("rtStepList");
    wrap.textContent = "";
    d.steps.forEach((st, idx) => {
      wrap.appendChild(rtStepRow(st, idx));
    });
    $("rtSchedToggle").classList.toggle("on", d.sched.on);
    $("rtSchedToggle").setAttribute("aria-pressed", String(d.sched.on));
    $("rtTimeInput").value = d.sched.time;
    $("rtTimeInput").disabled = !d.sched.on;
    $("rtDayWrap").classList.toggle("dim", !d.sched.on);
    [...$("rtDayWrap").children].forEach((chip) => {
      const i = Number(chip.dataset.day || "0");
      chip.classList.toggle("on", !!(d.sched.days & (1 << i)));
    });
  }

  function rtStepRow(st, idx) {
    const d = state.rtDraft;
    const row = el("div", "s-step-row");
    const kind = document.createElement("select");
    kind.className = "s-field s-step-kind";
    [["switch", "Switch"], ["alloff", "All off"], ["wait", "Wait"]].forEach(([v, t]) => {
      const o = document.createElement("option");
      o.value = v;
      o.textContent = t;
      if (st.kind === v) o.selected = true;
      kind.appendChild(o);
    });
    kind.addEventListener("change", () => {
      const nv = kind.value;
      d.steps[idx] = nv === "wait" ? { kind: "wait", sec: 60 } : nv === "alloff" ? { kind: "alloff" } : { kind: "switch", ch: 1, act: 0 };
      renderRtForm();
    });
    const mid = el("div", "s-step-mid");
    if (st.kind === "switch") {
      const chSel = document.createElement("select");
      chSel.className = "s-field";
      for (let c = 1; c <= 8; c++) {
        const o = document.createElement("option");
        o.value = String(c);
        o.textContent = `${c}. ${state.names[c - 1]}`;
        if (st.ch === c) o.selected = true;
        chSel.appendChild(o);
      }
      chSel.addEventListener("change", () => { st.ch = Number(chSel.value) || 1; });
      const actSel = document.createElement("select");
      actSel.className = "s-field";
      [["1", "On"], ["0", "Off"]].forEach(([v, t]) => {
        const o = document.createElement("option");
        o.value = v;
        o.textContent = t;
        if (String(st.act) === v) o.selected = true;
        actSel.appendChild(o);
      });
      actSel.addEventListener("change", () => { st.act = Number(actSel.value); });
      mid.append(chSel, actSel);
    } else if (st.kind === "wait") {
      const secIn = document.createElement("input");
      secIn.type = "number";
      secIn.className = "s-field s-step-sec";
      secIn.min = "1";
      secIn.max = "86400";
      secIn.value = String(st.sec || 60);
      secIn.setAttribute("aria-label", "Wait seconds");
      secIn.addEventListener("input", () => { st.sec = Math.max(1, Math.min(86400, Math.round(Number(secIn.value) || 60))); });
      mid.append(secIn, el("span", "s-step-note", "seconds (exact, survives edit)"));
    } else {
      mid.appendChild(el("span", "s-step-note", "Turns all 8 switches off"));
    }
    const del = el("button", "s-step-del", "×");
    del.type = "button";
    del.setAttribute("aria-label", "Remove step");
    del.addEventListener("click", () => {
      if (d.steps.length > 1) {
        d.steps.splice(idx, 1);
        renderRtForm();
      }
    });
    row.append(kind, mid, del);
    return row;
  }

  async function saveRtEditor() {
    const d = state.rtDraft;
    if (!d) return;
    const name = $("rtNameInput").value.replace(/[|"/\\]/g, " ").replace(/\s+/g, " ").trim().slice(0, 24);
    if (!name) { showToast("Give the routine a name", "err"); return; }
    if (!d.steps.length) { showToast("Add at least one step", "err"); return; }
    const steps = NLU.draftStepsToWire(d.steps);
    if (!steps) { showToast("Fix the steps first (waits are 1 to 86400 seconds, max 16 steps)", "err"); return; }
    const schedOn = d.sched.on && /^\d{2}:\d{2}$/.test(d.sched.time);
    if (schedOn && !(d.sched.days & 127)) {
      // A schedule with no days selected would save but never fire (R3).
      showToast("Pick at least one day for the schedule", "err");
      return;
    }
    const enc = NLU.encodeRoutine({
      name,
      steps,
      time: schedOn ? d.sched.time : null,
      days: schedOn ? (d.sched.days | 0) & 127 : null,
    });
    if (!enc) { showToast("That routine is too long to save", "err"); return; }
    let slot = state.rtEditSlot;
    if (slot < 0) {
      slot = state.routines.findIndex((r) => !r);
      if (slot < 0) { showToast("All 6 routine slots are full. Delete one first.", "err"); return; }
    }
    try {
      await setTextRaw(`Routine Slot ${slot + 1}`, enc);
      state.routineSlots[slot] = enc;
      state.routines[slot] = NLU.decodeRoutine(enc);
      closeRtEditor();
      renderRoutines();
      showToast("Saved to Ryvo", "ok");
    } catch (err) {
      showError(`Could not save the routine: ${err.message}`);
    }
  }

// June's memory list (browser-local; never sent to the device except through chat context).
  // ----- June's memory (this browser) -----
  function renderMemoryList() {
    const wrap = $("memList");
    if (!wrap) return;
    wrap.textContent = "";
    if (!state.memories.length) {
      wrap.appendChild(el("div", "s-sub", "Nothing saved yet. Say \"remember that the fan is above my desk\"."));
      return;
    }
    state.memories.forEach((m, i) => {
      const row = el("div", "s-rt-row");
      const txt = el("span", "s-mem-text", m.text);
      const acts = el("div", "s-rt-actions");
      const editBtn = el("button", "s-btn s-btn-secondary", "Edit");
      editBtn.type = "button";
      editBtn.addEventListener("click", () => {
        const inp = document.createElement("input");
        inp.type = "text";
        inp.className = "s-field";
        inp.value = m.text;
        inp.maxLength = 300;
        const save = el("button", "s-btn s-btn-secondary", "Save");
        save.type = "button";
        const cancel = el("button", "s-btn s-btn-secondary", "Cancel");
        cancel.type = "button";
        const editRow = el("div", "s-step-row");
        editRow.append(inp, save, cancel);
        row.textContent = "";
        row.appendChild(editRow);
        inp.focus();
        cancel.addEventListener("click", () => renderMemoryList());
        save.addEventListener("click", () => {
          const res = memory.editAt(i, inp.value);
          if (res.ok) {
            state.memories = res.list;
            renderMemoryList();
            updateMemoryCount();
            showToast("Saved in this browser", "ok");
          } else if (res.reason === "secret") {
            showToast("June won't store passwords or keys", "err");
          } else {
            showToast(res.error || "Couldn't save", "err");
          }
        });
      });
      const delBtn = el("button", "s-btn-danger", "Delete");
      delBtn.type = "button";
      delBtn.addEventListener("click", () => {
        if (delBtn.dataset.armed === "1") {
          const res = memory.removeAt(i);
          if (res.ok) {
            state.memories = res.list;
            renderMemoryList();
            updateMemoryCount();
          }
        } else {
          delBtn.dataset.armed = "1";
          delBtn.textContent = "Confirm?";
          setTimeout(() => { delBtn.dataset.armed = ""; delBtn.textContent = "Delete"; }, 2500);
        }
      });
      acts.append(editBtn, delBtn);
      row.append(txt, acts);
      wrap.appendChild(row);
    });
  }

  function updateMemoryCount() {
    const c = $("memCount");
    if (c) c.textContent = `${state.memories.length} of ${Memory.MAX_MEMORIES} saved`;
  }

  function addMemoryFromInput() {
    const v = $("memInput").value.trim();
    if (!v) return;
    const res = memory.add(v);
    if (res.ok) {
      state.memories = res.list;
      $("memInput").value = "";
      renderMemoryList();
      updateMemoryCount();
      showToast("Saved in this browser", "ok");
    } else if (res.reason === "secret") {
      showToast("June won't store passwords or keys", "err");
    } else if (res.reason === "full") {
      showToast("Memory is full. Delete something first.", "err");
    } else {
      showToast(res.error || "Couldn't save", "err");
    }
  }

// REST layer: one helper per ESPHome entity type, all through apiFetch (Basic Auth, timeout, JSON errors).
  async function apiFetch(path, options = {}) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), CMD_TIMEOUT_MS);
    try {
      const res = await fetch(path, {
        ...options,
        credentials: "same-origin",
        signal: ctrl.signal,
      });
      if (!res.ok) {
        if (res.status === 401) {
          throw new Error("Login required. Refresh the page to sign in again.");
        }
        throw new Error(`Node returned HTTP ${res.status}.`);
      }
      return res;
    } catch (err) {
      if (err && err.name === "AbortError") {
        throw new Error("Request timed out. Check Wi-Fi connection.");
      }
      throw new Error(err && err.message ? err.message : "Network error reaching Ryvo.");
    } finally {
      clearTimeout(timer);
    }
  }

  async function switchCmd(entityName, action, label) {
    const url = `/switch/${encodeURIComponent(entityName)}/${action}`;
    try {
      await apiFetch(url, { method: "POST", body: "" });
      clearError();
      return { ok: true };
    } catch (err) {
      const message = `Could not ${action.replace("_", " ")} ${label}: ${err.message}`;
      showError(message);
      return { ok: false, error: message };
    }
  }

  async function setNumberRaw(entityName, value) {
    return apiFetch(`/number/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(value)}`, {
      method: "POST",
      body: "",
    });
  }

  async function setTextRaw(entityName, value) {
    return apiFetch(`/text/${encodeURIComponent(entityName)}/set?value=${encodeURIComponent(value)}`, {
      method: "POST",
      body: "",
    });
  }

  async function saveSwitchesToEsp(namesDraft, hiddenDraft) {
    const cleanNames = namesDraft.map((s, i) => cleanSwitchName(s, i));
    const namesStr = namesToStr(cleanNames);
    // ESPHome silently drops text values over max_length (200 BYTES) while
    // still returning HTTP 200, so the limit must be enforced before saving
    // (B5). Bengali/Hindi names take up to 3 bytes per character.
    if (NLU.byteLen(namesStr) > 200) {
      const msg = "Names are too long for Ryvo (200-byte limit; native-script names use up to 3 bytes per character). Shorten them.";
      showToast(msg, "err");
      showError(`Couldn't save switches: ${msg}`);
      return { ok: false, error: msg };
    }
    const mask = hiddenToMask(hiddenDraft);
    const btn = $("saveSwitchesBtn");
    if (btn) btn.disabled = true;
    try {
      await setTextRaw(ENTITY.switchNames, namesStr);
      await setNumberRaw(ENTITY.hiddenSwitches, mask);
      state.names = cleanNames;
      state.hidden = hiddenDraft.map(Boolean);
      state.draftNames = [...state.names];
      state.draftHidden = [...state.hidden];
      renderPlate();
      renderTimers(true);
      showToast("Saved to Ryvo", "ok");
      return { ok: true };
    } catch (err) {
      const msg = `Couldn't save switches: ${err.message}`;
      showError(msg);
      showToast("Couldn't save switches", "err");
      return { ok: false, error: msg };
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  function setTimerCmd(target, action, seconds) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        // B6: one atomic POST. The legacy 3-number register + Timer Apply
        // flow could interleave between two phones and arm the wrong slot.
        await setTextRaw(ENTITY.timerCommand, `${target}|${action}|${seconds}`);
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not set timer: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function cancelTimerCmd(target) {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        // B6: seconds 0 cancels the target (9 = all), applied atomically.
        await setTextRaw(ENTITY.timerCommand, `${target}|0|0`);
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not cancel timer: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  function cancelAllTimersCmd() {
    return runTimerOp(async () => {
      state.timersBusy = true;
      renderTimers(true);
      try {
        await apiFetch(BUTTON_URL.timerCancelAll, { method: "POST", body: "" });
        clearError();
        return { ok: true };
      } catch (err) {
        const message = `Could not cancel timers: ${err.message}`;
        showError(message);
        return { ok: false, error: message };
      } finally {
        state.timersBusy = false;
        renderTimers(true);
      }
    });
  }

  async function refreshWeatherNow(manual = false) {
    const p = sources.fetchWeather({ manual });
    renderDataSourcesSettings();
    const res = await p;
    renderTelemetry();
    renderDataSourcesSettings();
    if (manual) {
      if (res.ok) showToast("Weather updated", "ok");
      else if (res.skipped && res.reason === "cooldown") showToast("Just updated — try again shortly", "ok");
      else if (!res.skipped) showToast(res.error || "Weather unavailable", "err");
    }
    return res;
  }

  function maybeRefreshWeather() {
    if (sources.shouldAutoRefresh()) {
      refreshWeatherNow(false);
    }
  }

  async function requestWeatherLocation() {
    const btn = $("dsGeoBtn");
    if (btn) btn.disabled = true;
    try {
      const res = await sources.requestLocation();
      if (!res.ok) {
        renderDataSourcesSettings();
        showToast(res.error || "Location unavailable", "err");
        return res;
      }
      syncDataSourcesInputs();
      renderDataSourcesSettings();
      showToast("Location saved", "ok");
      await refreshWeatherNow(true);
      return res;
    } finally {
      if (btn) btn.disabled = false;
    }
  }

// Switch actions. All Off cancels the routine queue explicitly (B10) and is idempotent per relay.
  function setMasterBusy(busy) {
    state.allBusy = busy;
    $("allOffBtn").disabled = busy;
    $("allOnBtn").disabled = busy;
    $("allOnYes").disabled = busy;
  }

  async function toggleRelay(i) {
    if (state.busy[i]) return;
    state.busy[i] = true;
    renderPlate();
    const action = state.relays[i] === true ? "turn_off" : "turn_on";
    const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
    if (res.ok) {
      state.relays[i] = action === "turn_on";
      state.juneMemory.lastRelays = [i];
      state.juneMemory.lastAction = action;
    }
    state.busy[i] = false;
    renderPlate();
  }

  async function setAllRelays(turnOn, fromRoomPlate = false) {
    if (state.allBusy) return { ok: false, failed: [], message: "Another all-switch command is already running." };
    setMasterBusy(true);
    if (!turnOn) {
      // Human "all off" (All Off button, June voice, Gemini tool): cancel
      // pending routines EXPLICITLY. The firmware clears the queue only on
      // this press or Routine Stop — relays merely becoming all off (a
      // routine's own all-off step, a timer, Auto Mode, one switch flipped)
      // must never cancel it. Best effort: if the press fails we still turn
      // everything off; the queue then simply survives.
      try {
        await apiFetch(BUTTON_URL.queueCancel, { method: "POST", body: "" });
      } catch (e) {
        console.warn("Routine Queue Cancel press failed:", e);
      }
    }
    const action = turnOn ? "turn_on" : "turn_off";
    const succeeded = [];
    const failed = [];
    let abortMsg = "";
    try {
      for (let i = 0; i < SWITCH_COUNT; i++) {
        state.busy[i] = true;
        renderPlate();
        const res = await switchCmd(RELAY_NAMES[i], action, state.names[i]);
        state.busy[i] = false;
        if (res.ok) {
          state.relays[i] = turnOn;
          succeeded.push(state.names[i]);
        } else {
          failed.push(state.names[i]);
          if (/timed out|Network error|Login required/i.test(res.error || "")) {
            abortMsg = res.error;
            for (let j = i + 1; j < SWITCH_COUNT; j++) failed.push(state.names[j]);
            break;
          }
        }
      }
      if (fromRoomPlate && succeeded.length > 0 && failed.length === 0) {
        state.juneMemory.lastRelays = [0, 1, 2, 3, 4, 5, 6, 7];
        state.juneMemory.lastAction = turnOn ? "all_on" : "all_off";
      }
    } finally {
      setMasterBusy(false);
      renderPlate();
    }
    if (failed.length) {
      const msg = abortMsg
        ? (succeeded.length
            ? `Turned ${turnOn ? "on" : "off"} ${succeeded.join(", ")}, then stopped. ${abortMsg}`
            : abortMsg)
        : `Turned ${turnOn ? "on" : "off"} ${succeeded.length} switches. Failed: ${failed.join(", ")}.`;
      showError(msg);
      return { ok: false, succeeded, failed, message: msg };
    }
    return { ok: true, succeeded, failed: [] };
  }

  async function adjustNumber(entityName, current, delta, minV, maxV) {
    const base = isValidNum(current) ? current : (entityName === ENTITY.fanThreshold ? 28.0 : 60);
    const next = Math.min(maxV, Math.max(minV, Math.round((base + delta) * 10) / 10));
    try {
      await setNumberRaw(entityName, next);
      if (entityName === ENTITY.fanThreshold) state.fanThresh = next;
      if (entityName === ENTITY.motionTimeout) state.motionTimeout = next;
      clearError();
      renderTelemetry();
      showToast("Saved", "ok");
    } catch (err) {
      showError(`Could not update ${entityName}: ${err.message}`);
      showToast("Couldn't save", "err");
    }
  }

// Firmware Update UI: check for GitHub releases, install them, and
// manually upload a .bin as the zero-internet fallback.
//
// Contract notes (ESPHome 2026.6.5, verified against source):
//   - /update/Firmware%20Update?detail=all returns: state, value (latest),
//     current_version, title, summary (<=256 B), release_url.
//   - ota_github publishes Update Download Progress (0-100) and
//     Update Status ("Downloading", "Installing - restarting", "Aborted",
//     "Error <code>"). No separate MD5/signature sub-steps are reported.
//   - POST /update returns HTTP 200 even on failure, with body text
//     "Update Successful!" or "Update Failed!" (no error code over HTTP).
//   - Success is shown ONLY after reconnecting and confirming the new
//     current_version reported by the device.
  const UPD = {
    UNKNOWN: "UNKNOWN",
    NO_UPDATE: "NO UPDATE",
    AVAILABLE: "UPDATE AVAILABLE",
    INSTALLING: "INSTALLING",
  };

  // Exact numeric error codes from ESPHome ota_http_request.h / ota_backend.h.
  const UPD_ERROR_HINTS = {
    16: "Invalid or missing MD5 checksum.",
    17: "Invalid firmware download URL.",
    18: "Connection error while downloading firmware.",
    128: "Invalid firmware image header.",
    129: "Could not prepare flash partition for update.",
    130: "OTA authentication rejected.",
    131: "Failed writing firmware data to flash.",
    132: "Failed finalizing the update on device.",
    133: "Invalid bootstrapping state.",
    134: "Current flash configuration mismatch.",
    135: "New firmware flash configuration mismatch.",
    136: "Not enough flash space.",
    137: "Not enough flash space on ESP32.",
    138: "No OTA update partition found.",
    139: "MD5 checksum mismatch.",
    140: "Not enough flash space.",
    141: "Invalid firmware signature.",
    142: "Unsupported OTA image type.",
    143: "Partition table verification failed.",
    144: "Partition table update failed.",
    145: "Bootloader verification failed.",
    146: "Bootloader update failed.",
    255: "Unknown OTA error.",
  };

  // Poll cadence and limits: a check fetches the manifest over the
  // internet, so give it room; an install polls local sensors.
  const UPD_CHECK_POLL_MS = 2000;
  const UPD_CHECK_TIMEOUT_MS = 30000;
  const UPD_INSTALL_POLL_MS = 1000;
  const UPD_INSTALL_TIMEOUT_MS = 600000;
  const UPD_START_TIMEOUT_MS = 15000;
  const UPD_RECONNECT_POLL_MS = 2000;
  const UPD_RECONNECT_TIMEOUT_MS = 120000;
  const UPD_REBOOT_WAIT_MS = 4000;

  const UPD_ICONS = {
    idle: '<circle cx="12" cy="12" r="9"/><path d="M12 8v4m0 4h.01"/>',
    checking: '<path d="M21 12a9 9 0 1 1-3-6.7"/><path d="M21 4v5h-5"/>',
    ok: '<circle cx="12" cy="12" r="9"/><path d="m8.5 12.5 2.5 2.5 4.5-5"/>',
    available: '<circle cx="12" cy="12" r="9"/><path d="M12 8v7m0 0-3-3m3 3 3-3"/>',
    installing: '<path d="M12 3v12m0 0-4-4m4 4 4-4"/><path d="M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>',
    err: '<circle cx="12" cy="12" r="9"/><path d="m9.5 9.5 5 5m0-5-5 5"/>',
    warn: '<path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0Z"/><path d="M12 9v4m0 4h.01"/>',
  };

  let updTimer = null;
  let updBusy = false;
  let updPhase = "idle"; // idle | checking | up_to_date | available | installing | updated | unconfirmed | failed
  let updLastInfo = null;
  let updConfirmedVer = "";
  let updPrevVer = "";
  let updActiveMode = ""; // "" | "ota" | "upload"

  function updClearTimer() {
    if (updTimer !== null) {
      clearInterval(updTimer);
      updTimer = null;
    }
  }

  function updSafeUrl(raw) {
    if (typeof raw !== "string") return "";
    const trimmed = raw.trim();
    return /^https?:\/\//i.test(trimmed) ? trimmed : "";
  }

  function updFormatBytes(n) {
    if (!Number.isFinite(n) || n < 0) return "";
    if (n < 1024) return `${Math.round(n)} B`;
    if (n < 1024 * 1024) return `${Math.round(n / 1024)} KB`;
    return `${(n / (1024 * 1024)).toFixed(2)} MB`;
  }

  function updParseDeviceError(raw) {
    const text = typeof raw === "string" ? raw.trim() : "";
    if (!text) return null;
    if (text === "Aborted") {
      return { raw: text, hint: "The device reported that the update was aborted." };
    }
    const m = /^Error\s+(\d+)$/.exec(text);
    if (m) {
      const code = Number(m[1]);
      return { raw: text, hint: UPD_ERROR_HINTS[code] || "" };
    }
    return null;
  }

  function updSetBadge(kind, text) {
    const badge = $("updBadge");
    if (!badge) return;
    badge.className = "s-badge" + (kind ? " " + kind : "");
    badge.textContent = text;
  }

  function updSetCardTone(tone) {
    const card = $("updCard");
    if (!card) return;
    card.className = "upd-card" + (tone ? " " + tone : "");
  }

  function updSetHero(iconKey, title, desc) {
    const icon = $("updIcon");
    if (icon) {
      icon.className = "upd-icon" + (iconKey ? " " + iconKey : "");
      icon.textContent = "";
      icon.appendChild(svgEl(UPD_ICONS[iconKey] || UPD_ICONS.idle));
    }
    const head = $("updHeadline");
    if (head) head.textContent = title || "";
    const sub = $("updStatusMsg");
    if (sub) {
      sub.textContent = desc || "";
      sub.classList.toggle("hidden-el", !desc);
    }
  }

  function updSetVersions(installedLabel, installedVal, latestLabel, latestVal, latestCls) {
    const cLabel = $("updCurrentLabel");
    const cVal = $("updCurrentVersion");
    const lLabel = $("updLatestLabel");
    const lVal = $("updLatest");
    if (cLabel) cLabel.textContent = installedLabel;
    if (cVal) cVal.textContent = installedVal || "—";
    if (lLabel) lLabel.textContent = latestLabel;
    if (lVal) {
      lVal.textContent = latestVal || "—";
      lVal.className = "upd-ver-val" + (latestCls ? " " + latestCls : "");
    }
  }

  function updShowError(raw, hint) {
    const box = $("updErrBox");
    const rawEl = $("updErrRaw");
    const hintEl = $("updErrHint");
    if (!box) return;
    if (!raw && !hint) {
      box.classList.add("hidden-el");
      return;
    }
    if (rawEl) {
      rawEl.textContent = raw || "";
      rawEl.classList.toggle("hidden-el", !raw);
    }
    if (hintEl) {
      hintEl.textContent = hint || "";
      hintEl.classList.toggle("hidden-el", !hint);
    }
    box.classList.remove("hidden-el");
  }

  function updHideMeta() {
    const notes = $("updNotesBox");
    const warn = $("updWarnBox");
    const confirm = $("updConfirmRow");
    if (notes) notes.classList.add("hidden-el");
    if (warn) warn.classList.add("hidden-el");
    if (confirm) confirm.classList.remove("show");
  }

  function updRenderNotes(info) {
    const box = $("updNotesBox");
    const body = $("updNotesText");
    const link = $("updReleaseLink");
    if (!box || !body || !link) return;
    const summary = info && typeof info.summary === "string" ? info.summary.trim() : "";
    body.textContent = summary || "No release notes provided in the manifest.";
    body.classList.toggle("is-empty", !summary);
    const url = updSafeUrl(info && info.release_url);
    if (url) {
      link.href = url;
      link.classList.remove("hidden-el");
    } else {
      link.removeAttribute("href");
      link.classList.add("hidden-el");
    }
    box.classList.remove("hidden-el");
  }

  // Only render steps the device / transfer actually observes.
  // items: [{ label, state: "pending"|"active"|"done"|"warn"|"fail", detail }]
  function updSetSteps(items) {
    const list = $("updSteps");
    if (!list) return;
    list.textContent = "";
    if (!items || !items.length) {
      list.classList.add("hidden-el");
      return;
    }
    for (const step of items) {
      const row = el("li", "upd-step is-" + (step.state || "pending"));
      row.appendChild(el("span", "upd-step-dot"));
      row.appendChild(el("span", "upd-step-label", step.label));
      row.appendChild(el("span", "upd-step-detail", step.detail || ""));
      list.appendChild(row);
    }
    list.classList.remove("hidden-el");
  }

  function updSetBar(pct, text, opts = {}) {
    const wrap = $("updProgWrap");
    const bar = $("updBar");
    const fill = $("updBarFill");
    const label = $("updBarLabel");
    const pctEl = $("updBarPct");
    if (wrap) wrap.classList.remove("hidden-el");
    if (bar && fill) {
      bar.classList.add("show");
      bar.classList.toggle("is-indet", Boolean(opts.indeterminate));
      bar.classList.toggle("is-ok", opts.tone === "ok");
      bar.classList.toggle("is-err", opts.tone === "err");
      bar.classList.toggle("is-warn", opts.tone === "warn");
      if (opts.indeterminate) {
        fill.style.width = "";
      } else {
        const p = Math.max(0, Math.min(100, Number(pct) || 0));
        fill.style.width = p.toFixed(0) + "%";
      }
    }
    if (label) label.textContent = text || "";
    if (pctEl) {
      if (opts.hidePct || opts.indeterminate || pct === null || !Number.isFinite(Number(pct))) {
        pctEl.textContent = "";
      } else {
        pctEl.textContent = `${Math.round(Math.max(0, Math.min(100, Number(pct))))}%`;
      }
    }
  }

  function updHideProgress() {
    const wrap = $("updProgWrap");
    const bar = $("updBar");
    if (wrap) wrap.classList.add("hidden-el");
    if (bar) bar.classList.remove("show", "is-indet", "is-ok", "is-err", "is-warn");
    updSetSteps([]);
  }

  function updSetActions(opts = {}) {
    const checkBtn = $("updCheckBtn");
    const installBtn = $("updInstallBtn");
    const uploadBtn = $("updUploadBtn");
    const fileInput = $("updFileInput");
    if (checkBtn) checkBtn.disabled = Boolean(opts.checkDisabled);
    if (installBtn) {
      installBtn.classList.toggle("hidden-el", !opts.showInstall);
      installBtn.disabled = Boolean(opts.installDisabled);
      installBtn.textContent = opts.installLabel || "Install update";
    }
    if (uploadBtn) {
      const hasFile = Boolean(fileInput && fileInput.files && fileInput.files[0]);
      uploadBtn.disabled = Boolean(opts.uploadDisabled) || !hasFile;
    }
    if (fileInput) fileInput.disabled = Boolean(opts.uploadDisabled);
  }

  function updOtaSteps(dlState, dlDetail, rstState, rstDetail, verState, verDetail) {
    return [
      { label: "Download", state: dlState, detail: dlDetail },
      { label: "Restart", state: rstState, detail: rstDetail },
      { label: "Confirm version", state: verState, detail: verDetail },
    ];
  }

  function updUploadSteps(upState, upDetail, repState, repDetail, verState, verDetail) {
    return [
      { label: "Upload", state: upState, detail: upDetail },
      { label: "Device reply", state: repState, detail: repDetail },
      { label: "Confirm version", state: verState, detail: verDetail },
    ];
  }

  function updSyncConfirmCopy(info) {
    const copy = $("updConfirmText");
    if (!copy) return;
    const ver = info && info.value ? info.value : "this update";
    copy.textContent = `Install ${ver} and restart Ryvo? All switches turn off during restart and stay off afterward.`;
  }

  function updRenderStatus(j, lastStatusText) {
    if (!j) return;
    updLastInfo = j;
    const curVer = j.current_version || "";
    const latestVer = j.value || "";

    updHideProgress();
    updHideMeta();
    updShowError("", "");

    const devErr = lastStatusText ? updParseDeviceError(lastStatusText) : null;

    switch (j.state) {
      case UPD.AVAILABLE:
        updPhase = "available";
        updSetBadge("warn", "Update available");
        updSetCardTone("is-avail");
        updSetHero(
          "available",
          "Update available",
          latestVer
            ? `${j.title ? j.title + " · " : ""}Version ${latestVer} is ready to install.`
            : "A newer firmware version is ready to install."
        );
        updSetVersions("Installed", curVer || "—", "Available", latestVer || "—", "is-accent");
        updRenderNotes(j);
        if ($("updWarnBox")) $("updWarnBox").classList.remove("hidden-el");
        updSyncConfirmCopy(j);
        if (devErr) {
          updShowError(`Last reported status: ${devErr.raw}`, devErr.hint);
        }
        updSetActions({ showInstall: true, installLabel: "Install update" });
        break;
      case UPD.NO_UPDATE:
        updPhase = "up_to_date";
        updSetBadge("ok", "Up to date");
        updSetCardTone("is-ok");
        updSetHero("ok", "Up to date", "Ryvo is running the latest version from the last check.");
        updSetVersions("Installed", curVer || "—", "Latest", latestVer || curVer || "—", "is-ok");
        updSetActions({ showInstall: false });
        break;
      case UPD.INSTALLING:
        updPhase = "installing";
        updSetBadge("warn", "Installing");
        updSetCardTone("is-active");
        updSetHero("installing", "Update in progress", "Ryvo reported that an update is currently installing.");
        updSetVersions("Installed", curVer || "—", "Target", latestVer || "—", "is-accent");
        updSetBar(null, "Waiting for device progress…", { indeterminate: true });
        updSetSteps(updOtaSteps("active", "In progress", "pending", "Waiting", "pending", "Waiting"));
        updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });
        break;
      default:
        updPhase = "idle";
        updSetBadge("", "Not checked");
        updSetCardTone("");
        updSetHero("idle", "Check for updates", "Manual check only. Ryvo never checks in the background.");
        updSetVersions("Installed", curVer || "—", "Latest", latestVer || "—", "");
        if (devErr) {
          updShowError(`Last reported status: ${devErr.raw}`, devErr.hint);
        }
        updSetActions({ showInstall: false });
    }
  }

  async function updFetchStatusJson() {
    const res = await apiFetch(UPDATE_URL.status);
    return res.json();
  }

  async function updReadAux() {
    // Progress % and status text (including "Error <code>" / "Aborted").
    // Treat null/empty/NaN as absent rather than coercing to 0%.
    const out = { pct: null, text: "" };
    await Promise.allSettled([
      apiFetch(UPDATE_URL.progress)
        .then((r) => r.json())
        .then((j) => {
          if (j && j.value !== null && typeof j.value !== "undefined" && j.value !== "") {
            const n = Number(j.value);
            if (Number.isFinite(n)) out.pct = n;
          }
        }),
      apiFetch(UPDATE_URL.statusText)
        .then((r) => r.json())
        .then((j) => {
          if (j && j.value !== null && typeof j.value !== "undefined") {
            out.text = String(j.value);
          }
        }),
    ]);
    return out;
  }

  async function refreshUpdateStatus() {
    if (updBusy) return;
    if (updPhase === "updated" && updConfirmedVer) return;
    try {
      const [j, aux] = await Promise.all([updFetchStatusJson(), updReadAux()]);
      updRenderStatus(j, aux.text);
      if (j && j.state === UPD.INSTALLING) {
        updResumeInstallMonitor(j, aux);
      }
    } catch {
      // Not fatal: show unknown state honestly without inventing errors.
      updRenderStatus({ state: UPD.UNKNOWN }, "");
    }
  }

  function updFail(opts) {
    updPhase = "failed";
    updSetBadge("err", opts.badge || "Failed");
    updSetCardTone("is-err");
    updSetHero("err", opts.title || "Update failed", opts.desc || "");
    if (opts.steps) {
      updSetSteps(opts.steps);
      if (opts.barPct !== undefined) {
        updSetBar(opts.barPct, opts.barLabel || "Stopped", { tone: "err", hidePct: opts.hidePct });
      }
    } else {
      updHideProgress();
    }
    updHideMeta();
    updShowError(opts.raw || "", opts.hint || "");
    const canRetryOta = Boolean(opts.canRetryOta && updLastInfo && updLastInfo.state === UPD.AVAILABLE);
    if (canRetryOta) updSyncConfirmCopy(updLastInfo);
    updSetActions({
      checkDisabled: false,
      showInstall: canRetryOta,
      installLabel: "Try again",
      uploadDisabled: false,
    });
  }

  function updSucceed(mode, newVer, prevVer, doneDetail) {
    updPhase = "updated";
    updConfirmedVer = newVer;
    updPrevVer = prevVer || "";
    updSetBadge("ok", "Updated");
    updSetCardTone("is-ok");
    updSetHero(
      "ok",
      "Firmware updated",
      prevVer && prevVer !== newVer
        ? `Confirmed ${newVer} after reconnecting (was ${prevVer}). All switches stayed off after restart.`
        : `Confirmed ${newVer} after reconnecting. All switches stayed off after restart.`
    );
    updSetVersions("Installed", newVer, prevVer ? "Previous" : "Status", prevVer || "Confirmed", "is-ok");
    updHideMeta();
    updShowError("", "");
    updSetBar(100, `Confirmed ${newVer}`, { tone: "ok" });
    updSetSteps(
      mode === "upload"
        ? updUploadSteps("done", doneDetail || "Sent", "done", "Update Successful!", "done", newVer)
        : updOtaSteps("done", "100%", "done", "Reconnected", "done", newVer)
    );
    updSetActions({ checkDisabled: false, showInstall: false, uploadDisabled: false });
    showToast(`Updated to ${newVer}`, "ok");
  }

  function updUnconfirmed(ver, uploadDetail, prevVer) {
    updPhase = "unconfirmed";
    updSetBadge("warn", "Unconfirmed");
    updSetCardTone("is-avail");
    const hasPrev = Boolean(prevVer);
    updSetHero(
      "warn",
      hasPrev ? "Reconnected — version unchanged" : "Reconnected — version unconfirmed",
      hasPrev
        ? `Ryvo restarted and still reports ${ver || "the same version"}. Manual uploads do not carry a target version, so confirm your build manually.`
        : `Ryvo restarted and reports ${ver || "an unknown version"}. The previous version was unknown, so a change could not be confirmed.`
    );
    updSetVersions("Installed", ver || "—", hasPrev ? "Previous" : "Target", hasPrev ? prevVer : "Unknown", "");
    updHideMeta();
    updShowError(
      `Reported version after reconnect: ${ver || "unknown"}`,
      hasPrev
        ? "A rebuild with the same version string cannot be distinguished from a rollback."
        : "Check for updates or inspect your build version manually."
    );
    updSetBar(100, hasPrev ? "Version unchanged" : "Change unconfirmed", { tone: "warn", hidePct: true });
    updSetSteps(
      updUploadSteps(
        "done",
        uploadDetail || "Sent",
        "done",
        "Update Successful!",
        "warn",
        hasPrev ? (ver ? `Still ${ver}` : "Unchanged") : (ver || "Unknown")
      )
    );
    updSetActions({ checkDisabled: false, showInstall: false, uploadDisabled: false });
  }

  // Reconnect loop shared by GitHub OTA and manual upload. Confirms the
  // running version from ?detail=all only after a real reboot/version change.
  async function updWaitForReconnectAndConfirm(cfg) {
    const mode = cfg.mode; // "ota" | "upload"
    const targetVer = cfg.targetVer || "";
    const prevVer = cfg.prevVer || "";
    const preUptime = cfg.preUptime;
    const preStatusText = cfg.preStatusText || "";
    const uploadDetail = cfg.uploadDetail || "Sent";
    const restartDetail = cfg.deviceText || (cfg.sawDisconnect ? "Reconnecting…" : "Restarting…");
    const t0 = Date.now();
    let sawDisconnect = Boolean(cfg.sawDisconnect);

    updSetBadge("warn", "Reconnecting…");
    updSetHero(
      "installing",
      sawDisconnect ? "Waiting for Ryvo…" : "Restarting Ryvo…",
      "All switches turn off during restart. This page waits to confirm the running version."
    );
    updSetBar(100, cfg.deviceText || (sawDisconnect ? "Waiting for Ryvo to reconnect…" : "Waiting for restart…"), {
      indeterminate: true,
      hidePct: true,
    });
    updSetSteps(
      mode === "upload"
        ? updUploadSteps("done", uploadDetail, "done", "Update Successful!", "pending", "Waiting")
        : updOtaSteps("done", "100%", "active", restartDetail, "pending", "Waiting")
    );

    while (Date.now() - t0 < UPD_RECONNECT_TIMEOUT_MS) {
      await sleep(UPD_RECONNECT_POLL_MS);
      let j = null;
      try {
        j = await updFetchStatusJson();
      } catch {
        sawDisconnect = true;
        updSetHero(
          "installing",
          "Waiting for Ryvo…",
          "Connection dropped while restarting. Waiting for Ryvo to come back online."
        );
        updSetBar(100, "Waiting for Ryvo to reconnect…", { indeterminate: true, hidePct: true });
        updSetSteps(
          mode === "upload"
            ? updUploadSteps("done", uploadDetail, "done", "Update Successful!", "active", "Reconnecting…")
            : updOtaSteps("done", "100%", "active", "Reconnecting…", "pending", "Waiting")
        );
        continue;
      }

      const reportedVer = j && typeof j.current_version === "string" ? j.current_version : "";
      const uptimeReset = isValidNum(preUptime) && isValidNum(state.uptime) && state.uptime < preUptime;

      // If the device is back and still reports INSTALLING, keep waiting.
      if (j && j.state === UPD.INSTALLING) continue;

      // For GitHub OTA, surface a fresh device error if it stayed online.
      if (mode === "ota" && !sawDisconnect && !uptimeReset) {
        const aux = await updReadAux();
        const errInfo = updParseDeviceError(aux.text);
        if (errInfo && aux.text !== preStatusText) {
          updFail({
            title: "Update failed",
            desc: "Ryvo stopped the update and stayed on the current version.",
            raw: `Device reported: ${errInfo.raw}`,
            hint: errInfo.hint,
            barPct: 0,
            barLabel: errInfo.raw,
            hidePct: true,
            steps: updOtaSteps("fail", errInfo.raw, "pending", "Not started", "pending", "Not reached"),
            canRetryOta: true,
          });
          return;
        }
      }

      // Immediate indisputable confirmation: version actually changed to target (or changed after upload).
      if (mode === "ota" && targetVer && reportedVer === targetVer && targetVer !== prevVer) {
        updLastInfo = j;
        updSucceed("ota", reportedVer, prevVer);
        return;
      }
      if (mode === "upload" && reportedVer && prevVer && reportedVer !== prevVer) {
        updLastInfo = j;
        updSucceed("upload", reportedVer, prevVer, uploadDetail);
        return;
      }

      // Wait until we observed a reboot (disconnect or uptime reset) plus the
      // minimum reboot window before evaluating an unchanged version string.
      if ((sawDisconnect || uptimeReset) && Date.now() - t0 >= UPD_REBOOT_WAIT_MS) {
        updLastInfo = j;
        if (mode === "ota") {
          if (targetVer && reportedVer === targetVer) {
            updSucceed("ota", reportedVer, prevVer);
          } else {
            updFail({
              title: "New version not confirmed",
              desc: "Ryvo reconnected, but it is not running the expected firmware version.",
              raw: `Reported: ${reportedVer || "unknown"} · Expected: ${targetVer || "unknown"}`,
              hint: "The update did not apply or the board rolled back to the previous image.",
              barPct: 100,
              barLabel: "Version mismatch",
              hidePct: true,
              steps: updOtaSteps("done", "100%", "done", "Reconnected", "fail", reportedVer || "Mismatch"),
              canRetryOta: true,
            });
          }
          return;
        }
        // Manual upload with unchanged or unknown previous version: do NOT claim success.
        updUnconfirmed(reportedVer, uploadDetail, prevVer);
        return;
      }
    }

    updFail({
      badge: "Timed out",
      title: "Could not confirm update",
      desc: "Ryvo did not reconnect with a confirmed new version within 2 minutes.",
      raw: "Reconnect confirmation timed out",
      hint: "If Ryvo changed IP or is still booting, refresh the page and check the installed version.",
      barPct: 100,
      barLabel: "Confirmation timed out",
      hidePct: true,
      steps:
        mode === "upload"
          ? updUploadSteps("done", uploadDetail, "done", "Update Successful!", "fail", "Timed out")
          : updOtaSteps("done", "100%", "fail", "Timed out", "pending", "Not reached"),
      canRetryOta: false,
    });
  }

  async function checkForUpdates() {
    if (updBusy) return;
    updBusy = true;
    updConfirmedVer = "";
    updPhase = "checking";
    updHideMeta();
    updShowError("", "");
    updSetBadge("warn", "Checking…");
    updSetCardTone("is-active");
    updSetHero("checking", "Checking for updates…", "Waiting for Ryvo to read the release manifest.");
    updSetBar(null, "Requesting manifest…", { indeterminate: true });
    updSetSteps([]);
    updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });
    updClearTimer();
    const t0 = Date.now();
    try {
      await apiFetch(UPDATE_URL.check, { method: "POST", body: "" });
      // The board fetches the manifest on its own schedule; poll until
      // the update entity reports a definite state.
      await new Promise((resolve) => {
        updTimer = setInterval(async () => {
          if (Date.now() - t0 > UPD_CHECK_TIMEOUT_MS) {
            updClearTimer();
            updFail({
              badge: "Check failed",
              title: "Could not check for updates",
              desc: "Ryvo did not return an updated status within 30 seconds.",
              raw: "Check timed out",
              hint: "Ryvo does not report manifest-fetch error details over this API. Check internet access and try again.",
              canRetryOta: false,
            });
            showToast("Could not check for updates", "err");
            resolve();
            return;
          }
          try {
            const j = await updFetchStatusJson();
            if (j.state === UPD.AVAILABLE || j.state === UPD.NO_UPDATE) {
              updClearTimer();
              const aux = await updReadAux();
              updRenderStatus(j, aux.text);
              if (j.state === UPD.AVAILABLE) showToast("A new version is available", "ok");
              else showToast("Ryvo is up to date", "ok");
              resolve();
            }
          } catch {
            /* transient - keep polling */
          }
        }, UPD_CHECK_POLL_MS);
      });
    } catch (err) {
      updFail({
        badge: "Check failed",
        title: "Could not check for updates",
        desc: "The update check request could not be sent.",
        raw: err && err.message ? err.message : "Network error",
        hint: "",
        canRetryOta: false,
      });
      showToast(`Could not check for updates: ${err.message}`, "err");
    } finally {
      updClearTimer();
      updBusy = false;
      if (updPhase !== "available") {
        updSetActions({ checkDisabled: false, showInstall: false, uploadDisabled: false });
      }
    }
  }

  function updResumeInstallMonitor(info, preAux) {
    if (updBusy) return;
    updBusy = true;
    updActiveMode = "ota";
    updConfirmedVer = "";
    const targetVer = (info && info.value) || "";
    const prevVer = (info && info.current_version) || "";
    const preUptime = state.uptime;
    const preStatusText = (preAux && preAux.text) || "";
    const prePct = preAux && preAux.pct !== null ? preAux.pct : null;
    updMonitorOtaLoop({ targetVer, prevVer, preUptime, preStatusText, prePct, alreadyStarted: true })
      .finally(() => {
        updClearTimer();
        updBusy = false;
        updActiveMode = "";
      });
  }

  async function updMonitorOtaLoop(ctx) {
    const targetVer = ctx.targetVer || "";
    const prevVer = ctx.prevVer || "";
    const preUptime = ctx.preUptime;
    const preStatusText = ctx.preStatusText || "";
    const prePct = ctx.prePct !== undefined ? ctx.prePct : null;
    const t0 = Date.now();
    let sawActivity = Boolean(ctx.alreadyStarted);
    let lastPct = null;
    let quiet = 0;

    // Single poll loop for GitHub OTA download -> triggers reconnect confirmation.
    const outcome = await new Promise((resolve) => {
      updTimer = setInterval(async () => {
        if (Date.now() - t0 > UPD_INSTALL_TIMEOUT_MS) {
          updClearTimer();
          resolve({ kind: "timeout" });
          return;
        }
        try {
          const aux = await updReadAux();
          const isStalePreErr = !sawActivity && preStatusText && aux.text === preStatusText && Boolean(updParseDeviceError(aux.text));
          const isStalePrePct = isStalePreErr && aux.pct !== null && aux.pct === prePct;
          const hasPct = aux.pct !== null && !isStalePrePct;
          const errInfo = !isStalePreErr ? updParseDeviceError(aux.text) : null;

          if (errInfo) {
            updClearTimer();
            resolve({ kind: "error", errInfo, pct: lastPct });
            return;
          }

          if (aux.text === "Installing - restarting") {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: false, deviceText: aux.text });
            return;
          }

          if (aux.text === "Downloading" || hasPct) {
            quiet = 0;
            sawActivity = true;
            if (hasPct) lastPct = aux.pct;
            const pctText = hasPct ? `${Math.round(aux.pct)}%` : "Downloading…";
            updSetHero("installing", "Installing update", "Keep Ryvo powered while the firmware downloads.");
            updSetBar(hasPct ? aux.pct : null, aux.text || `Downloading ${pctText}`, {
              indeterminate: !hasPct,
            });
            updSetSteps(updOtaSteps("active", pctText, "pending", "Waiting", "pending", "Waiting"));
            return;
          }

          // No status change yet — check the update entity itself.
          const st = await updFetchStatusJson();
          if (st && targetVer && st.current_version === targetVer && targetVer !== prevVer) {
            updClearTimer();
            updLastInfo = st;
            resolve({ kind: "confirmed", version: st.current_version });
            return;
          }
          if (st && st.state === UPD.INSTALLING) {
            quiet = 0;
            sawActivity = true;
            updSetBar(lastPct, lastPct !== null ? "Downloading…" : "Waiting for device progress…", {
              indeterminate: lastPct === null,
            });
            updSetSteps(updOtaSteps("active", lastPct !== null ? `${Math.round(lastPct)}%` : "Starting…", "pending", "Waiting", "pending", "Waiting"));
            return;
          }

          if (!sawActivity && Date.now() - t0 > UPD_START_TIMEOUT_MS) {
            updClearTimer();
            resolve({ kind: "not_started", state: st ? st.state : UPD.UNKNOWN });
            return;
          }

          quiet++;
          if (sawActivity && quiet > 5) {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: false });
          }
        } catch {
          quiet++;
          if (sawActivity && quiet >= 2) {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: true });
          } else if (!sawActivity && Date.now() - t0 > UPD_START_TIMEOUT_MS) {
            updClearTimer();
            resolve({ kind: "restarting", sawDisconnect: true });
          }
        }
      }, UPD_INSTALL_POLL_MS);
    });

    if (outcome.kind === "confirmed") {
      updSucceed("ota", outcome.version, prevVer);
      return;
    }
    if (outcome.kind === "restarting") {
      await updWaitForReconnectAndConfirm({
        mode: "ota",
        targetVer,
        prevVer,
        preUptime,
        preStatusText,
        sawDisconnect: outcome.sawDisconnect,
        deviceText: outcome.deviceText || "",
      });
      return;
    }
    if (outcome.kind === "error") {
      updFail({
        title: "Update failed",
        desc: "Ryvo reported an error while installing the update.",
        raw: `Device reported: ${outcome.errInfo.raw}`,
        hint: outcome.errInfo.hint,
        barPct: outcome.pct !== null ? outcome.pct : 0,
        barLabel: outcome.errInfo.raw,
        hidePct: outcome.pct === null,
        steps: updOtaSteps("fail", outcome.errInfo.raw, "pending", "Not started", "pending", "Not reached"),
        canRetryOta: true,
      });
      showToast(`Update failed: ${outcome.errInfo.raw}`, "err");
      return;
    }
    if (outcome.kind === "not_started") {
      updFail({
        title: "Update did not start",
        desc: "Ryvo did not enter the installing state after the install request.",
        raw: `Reported state: ${outcome.state || UPD.UNKNOWN}`,
        hint: "Check for updates again and retry.",
        canRetryOta: true,
      });
      return;
    }
    updFail({
      badge: "Timed out",
      title: "Update timed out",
      desc: "Stopped waiting for progress updates after 10 minutes.",
      raw: "Install monitor timed out",
      hint: "Refresh the page to check which firmware version is currently running.",
      barPct: lastPct !== null ? lastPct : 0,
      barLabel: "Timed out",
      hidePct: lastPct === null,
      steps: updOtaSteps("fail", "Timed out", "pending", "Unknown", "pending", "Unknown"),
      canRetryOta: false,
    });
  }

  async function installUpdate() {
    if (updBusy) return;
    updBusy = true;
    updActiveMode = "ota";
    updConfirmedVer = "";
    updPhase = "installing";
    const targetVer = (updLastInfo && updLastInfo.value) || "";
    const prevVer = (updLastInfo && updLastInfo.current_version) || "";
    const preUptime = state.uptime;

    updHideMeta();
    updShowError("", "");
    updSetBadge("warn", "Installing");
    updSetCardTone("is-active");
    updSetHero("installing", "Installing update", "Keep Ryvo powered while the firmware downloads.");
    updSetVersions("Installed", prevVer || "—", "Target", targetVer || "—", "is-accent");
    updSetBar(0, "Starting download…", { indeterminate: true });
    updSetSteps(updOtaSteps("active", "Starting…", "pending", "Waiting", "pending", "Waiting"));
    updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });

    let preStatusText = "";
    let prePct = null;
    try {
      const preAux = await updReadAux();
      preStatusText = preAux.text || "";
      prePct = preAux.pct !== null ? preAux.pct : null;
    } catch {
      /* proceed even if pre-read fails */
    }

    try {
      await apiFetch(UPDATE_URL.install, { method: "POST", body: "" });
      await updMonitorOtaLoop({ targetVer, prevVer, preUptime, preStatusText, prePct, alreadyStarted: false });
    } catch (err) {
      updFail({
        title: "Could not start update",
        desc: "The install request did not succeed.",
        raw: err && err.message ? err.message : "Network error",
        hint: "",
        barPct: 0,
        barLabel: "Install request failed",
        hidePct: true,
        steps: updOtaSteps("fail", "Request failed", "pending", "Not started", "pending", "Not reached"),
        canRetryOta: true,
      });
      showToast(`Could not install: ${err.message}`, "err");
    } finally {
      updClearTimer();
      updBusy = false;
      updActiveMode = "";
    }
  }

  function updUpdateFileLabel() {
    const input = $("updFileInput");
    const nameEl = $("updFileName");
    const metaEl = $("updFileMeta");
    const file = input && input.files && input.files[0];
    if (nameEl) nameEl.textContent = file ? file.name : "Choose .bin firmware file";
    if (metaEl) metaEl.textContent = file ? updFormatBytes(file.size) : "";
    const uploadBtn = $("updUploadBtn");
    if (uploadBtn) uploadBtn.disabled = updBusy || !file;
  }

  function uploadFirmware() {
    const input = $("updFileInput");
    const file = input && input.files && input.files[0];
    if (!file) {
      showToast("Choose a .bin file first", "err");
      return;
    }
    if (updBusy) return;
    updBusy = true;
    updActiveMode = "upload";
    updConfirmedVer = "";
    updPhase = "installing";

    const prevVer = (updLastInfo && updLastInfo.current_version) || "";
    const preUptime = state.uptime;
    const sizeText = updFormatBytes(file.size);

    updHideMeta();
    updShowError("", "");
    updSetBadge("warn", "Uploading");
    updSetCardTone("is-active");
    updSetHero("installing", "Uploading firmware", `Sending ${file.name} over local Wi-Fi.`);
    updSetVersions("Installed", prevVer || "—", "Target", "From file", "is-accent");
    updSetBar(0, `Uploading ${file.name}…`);
    updSetSteps(updUploadSteps("active", "0%", "pending", "Waiting", "pending", "Waiting"));
    updSetActions({ checkDisabled: true, showInstall: false, uploadDisabled: true });

    const xhr = new XMLHttpRequest();
    xhr.open("POST", UPDATE_URL.upload);
    xhr.timeout = 0;
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable) {
        const pct = (e.loaded / e.total) * 100;
        const sent = `${updFormatBytes(e.loaded)} / ${updFormatBytes(e.total)}`;
        updSetBar(pct, `Uploading ${Math.round(pct)}%`);
        updSetSteps(updUploadSteps("active", sent, "pending", "Waiting", "pending", "Waiting"));
      }
    };
    xhr.onload = async () => {
      const body = String(xhr.responseText || "").trim();
      const succeeded = xhr.status === 200 && /Update Successful/i.test(body);
      const explicitFail = /Update Failed/i.test(body);
      if (succeeded) {
        const upDetail = sizeText || "100%";
        updSetBar(100, "Update Successful! — waiting for restart", { tone: "ok" });
        updSetSteps(updUploadSteps("done", upDetail, "done", "Update Successful!", "pending", "Waiting"));
        try {
          await updWaitForReconnectAndConfirm({
            mode: "upload",
            targetVer: "",
            prevVer,
            preUptime,
            uploadDetail: upDetail,
            sawDisconnect: false,
          });
        } finally {
          updBusy = false;
          updActiveMode = "";
          updUpdateFileLabel();
        }
        return;
      }

      // ESPHome web_server OTA returns HTTP 200 even with "Update Failed!".
      const rawMsg = explicitFail
        ? `Device reported: ${body}`
        : `HTTP ${xhr.status}${body ? ": " + body : ""}`;
      updFail({
        badge: "Upload failed",
        title: "Upload failed",
        desc: "Ryvo rejected the firmware file and did not restart.",
        raw: rawMsg,
        hint: explicitFail
          ? "No error code is returned over HTTP for manual uploads."
          : "",
        barPct: 100,
        barLabel: explicitFail ? "Update Failed!" : `Upload rejected (HTTP ${xhr.status})`,
        hidePct: true,
        steps: updUploadSteps("done", sizeText || "Sent", "fail", explicitFail ? "Update Failed!" : `HTTP ${xhr.status}`, "pending", "Not reached"),
        canRetryOta: false,
      });
      showToast("Ryvo rejected the upload", "err");
      updBusy = false;
      updActiveMode = "";
      updUpdateFileLabel();
    };
    xhr.onerror = () => {
      updFail({
        badge: "Upload failed",
        title: "Upload failed",
        desc: "The connection dropped before Ryvo replied.",
        raw: "Network error during upload",
        hint: "Check that your phone is still connected to Ryvo's Wi-Fi.",
        barPct: 0,
        barLabel: "Upload failed",
        hidePct: true,
        steps: updUploadSteps("fail", "Connection error", "pending", "No reply", "pending", "Not reached"),
        canRetryOta: false,
      });
      showToast("Upload failed", "err");
      updBusy = false;
      updActiveMode = "";
      updUpdateFileLabel();
    };
    const fd = new FormData();
    fd.append("file", file, file.name);
    xhr.send(fd);
  }

  function initUpdateUi() {
    $("updCheckBtn").addEventListener("click", checkForUpdates);
    $("updInstallBtn").addEventListener("click", () => {
      $("updConfirmRow").classList.add("show");
    });
    $("updConfirmYes").addEventListener("click", installUpdate);
    $("updConfirmNo").addEventListener("click", () => {
      $("updConfirmRow").classList.remove("show");
    });
    $("updFileInput").addEventListener("change", updUpdateFileLabel);
    $("updUploadBtn").addEventListener("click", uploadFirmware);
    updUpdateFileLabel();
  }

  // DOM for the Settings sheet, built once by 20_ui_build.js.
  function buildUpdateSection() {
    const updSec = el("div", "s-sec");
    const updHead = el("div", "s-head");
    updHead.appendChild(el("span", "s-title", "Firmware"));
    const updBadge = el("span", "s-badge", "Not checked");
    updBadge.id = "updBadge";
    updHead.appendChild(updBadge);

    const card = el("div", "upd-card");
    card.id = "updCard";

    const hero = el("div", "upd-hero");
    const icon = el("span", "upd-icon idle");
    icon.id = "updIcon";
    icon.setAttribute("aria-hidden", "true");
    icon.appendChild(svgEl(UPD_ICONS.idle));
    const heroText = el("div", "upd-hero-text");
    const headline = el("div", "upd-headline", "Check for updates");
    headline.id = "updHeadline";
    const statusMsg = el("div", "s-sub", "Manual check only. Ryvo never checks in the background.");
    statusMsg.id = "updStatusMsg";
    heroText.append(headline, statusMsg);
    hero.append(icon, heroText);

    const verRow = el("div", "upd-ver-row");
    const mkVer = (label, labelId, valId) => {
      const box = el("div", "upd-ver-cell");
      const lb = el("span", "upd-ver-label", label);
      lb.id = labelId;
      const v = el("strong", "upd-ver-val", "—");
      v.id = valId;
      box.append(lb, v);
      return box;
    };
    verRow.append(
      mkVer("Installed", "updCurrentLabel", "updCurrentVersion"),
      mkVer("Latest", "updLatestLabel", "updLatest")
    );

    // Release notes (only shown when update is available)
    const notesBox = el("div", "upd-notes hidden-el");
    notesBox.id = "updNotesBox";
    notesBox.appendChild(el("div", "upd-mini-title", "Release notes"));
    const notesText = el("div", "upd-notes-text", "");
    notesText.id = "updNotesText";
    const relLink = document.createElement("a");
    relLink.id = "updReleaseLink";
    relLink.className = "upd-rel-link hidden-el";
    relLink.target = "_blank";
    relLink.rel = "noopener noreferrer";
    relLink.textContent = "Full release details";
    notesBox.append(notesText, relLink);

    // Restart warning (always visible when update is available)
    const warnBox = el("div", "upd-warn hidden-el");
    warnBox.id = "updWarnBox";
    const warnIcon = el("span", "upd-warn-icon");
    warnIcon.setAttribute("aria-hidden", "true");
    warnIcon.appendChild(svgEl(UPD_ICONS.warn));
    const warnText = el("span", "", "Restart warning: Ryvo restarts during installation. All switches turn off and stay off afterward.");
    warnBox.append(warnIcon, warnText);

    // Error / unconfirmed detail box (only real device reports)
    const errBox = el("div", "upd-err-box hidden-el");
    errBox.id = "updErrBox";
    errBox.setAttribute("role", "alert");
    const errRaw = el("div", "upd-err-raw", "");
    errRaw.id = "updErrRaw";
    const errHint = el("div", "upd-err-hint", "");
    errHint.id = "updErrHint";
    errBox.append(errRaw, errHint);

    // Progress meter + live observable steps
    const progWrap = el("div", "upd-prog hidden-el");
    progWrap.id = "updProgWrap";
    const barMeta = el("div", "upd-bar-meta");
    const barLabel = el("span", "upd-bar-label", "");
    barLabel.id = "updBarLabel";
    const barPct = el("span", "upd-bar-pct", "");
    barPct.id = "updBarPct";
    barMeta.append(barLabel, barPct);
    const bar = el("div", "upd-bar");
    bar.id = "updBar";
    const barFill = el("div", "upd-bar-fill");
    barFill.id = "updBarFill";
    bar.appendChild(barFill);
    const steps = el("ol", "upd-steps hidden-el");
    steps.id = "updSteps";
    progWrap.append(barMeta, bar, steps);

    // Actions row
    const btnRow = el("div", "s-btn-row");
    const checkBtn = el("button", "s-btn-secondary", "Check for updates");
    checkBtn.id = "updCheckBtn";
    checkBtn.type = "button";
    const installBtn = el("button", "s-btn-primary hidden-el", "Install update");
    installBtn.id = "updInstallBtn";
    installBtn.type = "button";
    btnRow.append(checkBtn, installBtn);

    // Explicit human confirmation before installing
    const confirmRow = el("div", "upd-confirm");
    confirmRow.id = "updConfirmRow";
    const confirmText = el("div", "upd-confirm-copy", "Ryvo downloads the new firmware and restarts. Continue?");
    confirmText.id = "updConfirmText";
    const confirmBtns = el("div", "s-btn-row");
    const confirmNo = el("button", "s-btn-secondary", "Not now");
    confirmNo.id = "updConfirmNo";
    confirmNo.type = "button";
    const confirmYes = el("button", "s-btn-primary", "Install & restart");
    confirmYes.id = "updConfirmYes";
    confirmYes.type = "button";
    confirmBtns.append(confirmNo, confirmYes);
    confirmRow.append(confirmText, confirmBtns);

    card.append(hero, verRow, notesBox, warnBox, progWrap, errBox, btnRow, confirmRow);

    // Install from a file (offline local .bin upload)
    const fileCard = el("div", "upd-file-card");
    const fileHead = el("div", "s-head");
    fileHead.appendChild(el("span", "upd-file-title", "Install from a file"));
    fileHead.appendChild(el("span", "s-badge", "Offline"));
    const fileSub = el("div", "s-sub", "Upload a .bin file over local Wi-Fi. Ryvo restarts with all switches off.");
    const fileRow = el("div", "upd-file-row");
    const fileLabel = document.createElement("label");
    fileLabel.className = "upd-file-pick";
    fileLabel.setAttribute("for", "updFileInput");
    const fileInput = document.createElement("input");
    fileInput.type = "file";
    fileInput.id = "updFileInput";
    fileInput.className = "upd-file-input";
    fileInput.accept = ".bin";
    fileInput.setAttribute("aria-label", "Firmware file");
    const fileName = el("span", "upd-file-name", "Choose .bin firmware file");
    fileName.id = "updFileName";
    const fileMeta = el("span", "upd-file-meta", "");
    fileMeta.id = "updFileMeta";
    fileLabel.append(fileInput, fileName, fileMeta);
    const uploadBtn = el("button", "s-btn s-btn-secondary", "Upload");
    uploadBtn.id = "updUploadBtn";
    uploadBtn.type = "button";
    uploadBtn.disabled = true;
    fileRow.append(fileLabel, uploadBtn);
    fileCard.append(fileHead, fileSub, fileRow);

    updSec.append(updHead, card, fileCard);
    return updSec;
  }
// Live state: the SSE stream + zombie-connection recovery (R1). The only place network data mutates state.
  function applyEntityState(msg) {
    state.gotAnyState = true;
    state.lastSeen = Date.now();
    const id = msg.name_id || msg.id || "";
    const val = msg.value;
    const rawState = msg.state;
    const num = typeof val === "number" ? val : parseFloat(rawState);

    if (id.startsWith("switch/Relay ")) {
      const idx = parseInt(id.slice("switch/Relay ".length), 10) - 1;
      if (idx >= 0 && idx < SWITCH_COUNT) {
        state.relays[idx] = Boolean(val);
        if (!state.editing) renderPlate();
        return;
      }
    }
    if (id === "text/Switch Names") {
      const raw = typeof rawState === "string" && rawState ? rawState : (typeof val === "string" ? val : "");
      if (raw) {
        state.names = parseNamesStr(raw);
        if (!state.editing && !$("settingsBackdrop").classList.contains("open")) {
          state.draftNames = [...state.names];
        }
        if (!state.editing) renderPlate();
        renderTimers(true);
      }
      return;
    }
    if (id === "number/Hidden Switches") {
      if (Number.isFinite(num)) {
        state.hidden = maskToHidden(num);
        if (!$("settingsBackdrop").classList.contains("open")) {
          state.draftHidden = [...state.hidden];
        }
        if (!state.editing) renderPlate();
      }
      return;
    }
    if (id === "text_sensor/Active Timers") {
      try {
        const parsed = JSON.parse(typeof rawState === "string" && rawState ? rawState : (val || "[]"));
        if (Array.isArray(parsed)) {
          state.timers = parsed.filter(
            (t) => t && typeof t === "object" && Number.isFinite(t.ch) && Number.isFinite(t.act) && Number.isFinite(t.rem)
          );
          state.timersSyncedAt = Date.now();
          renderTimers(true);
        }
      } catch {}
      return;
    }
    if (id.startsWith("text/Routine Slot ")) {
      const idx = parseInt(id.slice("text/Routine Slot ".length), 10) - 1;
      if (idx >= 0 && idx < 6) {
        const raw = typeof rawState === "string" ? rawState : (typeof val === "string" ? val : "");
        state.routineSlots[idx] = raw;
        state.routines[idx] = NLU.decodeRoutine(raw);
        renderRoutines();
      }
      return;
    }
    if (id === "text_sensor/Routine State") {
      try {
        const parsed = JSON.parse(typeof rawState === "string" && rawState ? rawState : (val || "{}"));
        if (parsed && typeof parsed === "object") {
          state.timeSynced = parsed.sync === 1 ? true : parsed.sync === 0 ? false : null;
          state.nodeClock = typeof parsed.clk === "string" ? parsed.clk : "";
          state.routineStateAt = Date.now();
          state.routineQueued = Number.isFinite(Number(parsed.q)) ? Math.max(0, Math.min(8, Number(parsed.q) || 0)) : 0;
          state.routineRunning = parsed.run && typeof parsed.run === "object" && Number.isFinite(parsed.run.slot) && parsed.run.slot >= 0 && parsed.run.slot < 6
            ? { slot: parsed.run.slot, name: String(parsed.run.name || ""), step: Number(parsed.run.step) || 0, of: Number(parsed.run.of) || 0, wait: Number(parsed.run.wait) || 0 }
            : null;
          renderRoutines();
        }
      } catch {}
      return;
    }
    if (id === "switch/Auto Mode") {
      state.autoMode = Boolean(val);
    } else if (id === "sensor/Room Temperature") {
      state.temp = Number.isFinite(num) ? num : null;
      state.sensorAt.temperature = Number.isFinite(num) ? Date.now() : 0;
    } else if (id === "sensor/Room Humidity") {
      state.hum = Number.isFinite(num) ? num : null;
      state.sensorAt.humidity = Number.isFinite(num) ? Date.now() : 0;
    } else if (id === "sensor/Room Pressure") {
      state.press = Number.isFinite(num) ? num : null;
      state.sensorAt.pressure = Number.isFinite(num) ? Date.now() : 0;
    } else if (id === "sensor/MQ-2 Voltage") {
      state.mq2 = Number.isFinite(num) ? num : null;
    } else if (id === "sensor/WiFi Signal") {
      state.rssi = Number.isFinite(num) ? num : null;
    } else if (id === "binary_sensor/Motion") {
      state.motion = Boolean(val);
    } else if (id === "binary_sensor/BME280 Connected") {
      state.bmeConnected = Boolean(val);
    } else if (id === "binary_sensor/MCP23017 Connected") {
      state.mcpConnected = Boolean(val);
    } else if (id === "number/Fan Temp Threshold") {
      state.fanThresh = Number.isFinite(num) ? num : null;
    } else if (id === "number/Motion Light Timeout") {
      state.motionTimeout = Number.isFinite(num) ? num : null;
    }
    renderTelemetry();
  }

  let eventSrc = null;
  let lastKickAt = 0;
  let refreshRunning = false;

  function kickConnection() {
    // After a phone lock, background suspend, bfcache restore or silent
    // network loss, the browser can keep a zombie EventSource: no error,
    // no events, UI stuck on "Connection lost" forever (R1). Closing and
    // recreating the stream is the only reliable revival.
    if (Date.now() - lastKickAt < KICK_THROTTLE_MS) return;
    lastKickAt = Date.now();
    if (eventSrc) {
      try { eventSrc.close(); } catch {}
      eventSrc = null;
    }
    startSSE();
  }

  function reviveIfStale() {
    const staleMs = state.lastSeen ? Date.now() - state.lastSeen : 0;
    if (state.gotAnyState && staleMs > SSE_STALE_MS) kickConnection();
    if (!state.gotAnyState || staleMs > REFRESH_STALE_MS) sequentialFallbackRefresh();
  }

  function startSSE() {
    if (!("EventSource" in window)) {
      setConn("offline", "No SSE");
      sequentialFallbackRefresh();
      setInterval(sequentialFallbackRefresh, 10000);
      return;
    }
    if (eventSrc) {
      try { eventSrc.close(); } catch {}
      eventSrc = null;
    }
    const es = new EventSource("/events");
    eventSrc = es;
    es.addEventListener("ping", (ev) => {
      state.lastSeen = Date.now();
      setConn("live", "Live · SSE");
      try {
        const d = JSON.parse(ev.data);
        if (d.title) $("roomTag").textContent = d.title.replace(/^Ryvo\s+/i, "") || d.title;
        if (typeof d.uptime === "number") state.uptime = d.uptime;
        renderTelemetry();
      } catch {}
    });
    es.addEventListener("state", (ev) => {
      setConn("live", "Live · SSE");
      try {
        applyEntityState(JSON.parse(ev.data));
      } catch {}
    });
    es.onerror = () => {
      setConn("offline", "Reconnecting…");
    };
  }

  async function sequentialFallbackRefresh() {
    if (refreshRunning) return; // one poll loop at a time
    refreshRunning = true;
    const items = [
      ["text", ENTITY.switchNames],
      ["number", ENTITY.hiddenSwitches],
      ...RELAY_NAMES.map((n) => ["switch", n]),
      ["switch", ENTITY.autoMode],
      ["text_sensor", "Active Timers"],
      ...Array.from({ length: 6 }, (_, i) => ["text", `Routine Slot ${i + 1}`]),
      ["text_sensor", "Routine State"],
      ["binary_sensor", "BME280 Connected"],
      ["binary_sensor", "MCP23017 Connected"],
      ["binary_sensor", "Motion"],
      ["sensor", "Room Temperature"],
      ["sensor", "Room Humidity"],
      ["sensor", "Room Pressure"],
      ["sensor", "MQ-2 Voltage"],
      ["sensor", "WiFi Signal"],
      ["number", ENTITY.fanThreshold],
      ["number", ENTITY.motionTimeout],
    ];
    try {
      for (const [dom, name] of items) {
        try {
          const r = await apiFetch(`/${dom}/${encodeURIComponent(name)}`);
          const d = await r.json();
          applyEntityState({ ...d, name_id: `${dom}/${name}` });
        } catch {
          setConn("offline", "Offline");
          return;
        }
      }
      setConn("live", "Live · Polled");
    } finally {
      refreshRunning = false;
    }
  }

  // Voice & AI settings sync
// Voice/AI settings sync + chat DOM. Keys stay in this browser; the Gemini key only ever goes to the Gemini endpoint.
  function verifyVoiceSaved() {
    try {
      const ok = Boolean(localStorage.getItem("ryvo_voice_prefs"));
      showToast(ok ? "Saved" : "Couldn't save voice settings", ok ? "ok" : "err");
    } catch {
      showToast("Couldn't save voice settings", "err");
    }
  }

  function updateSpeakToggle() {
    const muted = voice.getPrefs().muted;
    $("speakToggle").classList.toggle("on", !muted);
    $("speakToggle").setAttribute("aria-pressed", String(!muted));
  }

  function populateVoices() {
    const sel = $("voiceSelect");
    const note = $("voiceNote");
    if (!voice.isSupported()) {
      sel.disabled = true;
      $("previewVoiceBtn").disabled = true;
      note.textContent = "Speech playback isn't supported in this browser.";
      return;
    }
    const list = voice.getVoices();
    const selected = voice.getSelectedVoice();
    sel.textContent = "";
    if (!list.length) {
      const opt = document.createElement("option");
      opt.value = "";
      opt.textContent = "Loading phone voices…";
      sel.appendChild(opt);
      note.textContent = "Waiting for your phone's voice list.";
      return;
    }
    sel.disabled = false;
    $("previewVoiceBtn").disabled = false;
    for (const v of list) {
      const opt = document.createElement("option");
      opt.value = v.voiceURI;
      const tags = [];
      if (v.isEnIn) tags.push("Indian English");
      else if (v.lang) tags.push(v.lang);
      if (v.isNatural) tags.push("natural");
      opt.textContent = tags.length ? `${v.name} (${tags.join(", ")})` : v.name;
      if (selected && v.voiceURI === selected.voiceURI) opt.selected = true;
      sel.appendChild(opt);
    }
    note.textContent = selected && selected.isEnIn
      ? `Using ${selected.name}. Saved in this browser.`
      : "No Indian English voice found. Pick any voice above.";
  }

  function syncVoiceControls() {
    const prefs = voice.getPrefs();
    $("rateSlider").value = String(prefs.rate);
    $("rateReadout").textContent = prefs.rate.toFixed(2) + "×";
    $("pitchSlider").value = String(prefs.pitch);
    $("pitchReadout").textContent = prefs.pitch.toFixed(2);
    updateSpeakToggle();
    populateVoices();
  }

  function syncAiControls() {
    const status = gemini.getAiStatus();
    const model = gemini.getModel();
    $("aiModelInput").value = model;
    $("aiRemoveBtn").disabled = status === "off";
    $("aiKeyInput").placeholder = status === "off"
      ? "Paste Gemini API key"
      : "Key saved (paste to replace)";
    const badge = $("aiBadge");
    if (status === "connected") {
      badge.textContent = "Connected";
      badge.className = "s-badge ok";
    } else if (status === "error") {
      badge.textContent = "Check key";
      badge.className = "s-badge err";
    } else if (status === "saved") {
      badge.textContent = "Key saved";
      badge.className = "s-badge warn";
    } else {
      badge.textContent = "Off";
      badge.className = "s-badge";
    }
  }

  function updateHistCount() {
    const n = state.chatHistory.length;
    $("histCount").textContent = `${n} of ${MAX_CHAT_HISTORY} messages saved in this browser`;
  }

  function persistChatHistory() {
    const trimmed = state.chatHistory.slice(-MAX_CHAT_HISTORY);
    state.chatHistory = trimmed;
    updateHistCount();
    const r = saveLocalVerified(CHAT_KEY, JSON.stringify(trimmed));
    if (!r.ok && storageAvailable) {
      showToast(`Chat not saved: ${r.error}`, "err");
    }
  }

  function appendMsgDom(role, text, confirmLabel = "", cancelLabel = "Cancel") {
    const box = el("div", "msg " + role);
    box.appendChild(el("div", "", text));
    if (confirmLabel) {
      const row = el("div", "msg-confirm-row");
      const y = el("button", "s-btn-primary", confirmLabel);
      const n = el("button", "s-btn-secondary", cancelLabel);
      y.type = "button";
      n.type = "button";
      const disable = () => { y.disabled = true; n.disabled = true; row.style.opacity = "0.45"; };
      y.addEventListener("click", () => {
        disable();
        handleJune("yes", true);
      });
      n.addEventListener("click", () => {
        disable();
        handleJune("cancel", true);
      });
      row.append(y, n);
      box.appendChild(row);
    }
    $("chatLog").appendChild(box);
    $("chatLog").scrollTop = $("chatLog").scrollHeight;
    return box;
  }

  function addMsg(role, text, confirmLabel = "", speakIt = true, persist = true, cancelLabel = "Cancel") {
    const box = appendMsgDom(role, text, confirmLabel, cancelLabel);
    if (persist) {
      state.chatHistory.push({ role, text: String(text || "").slice(0, 600) });
      persistChatHistory();
    }
    if (role === "bot" && speakIt) voice.speak(text);
    return box;
  }

  function renderChatHistory() {
    const log = $("chatLog");
    log.textContent = "";
    if (state.chatHistory.length === 0) {
      appendMsgDom("bot", "Hi, I'm June. Ask me to switch things, set a timer, or chat about anything.");
    } else {
      for (const m of state.chatHistory) {
        appendMsgDom(m.role, m.text);
      }
    }
    updateHistCount();
  }

// June engine: Gemini tools, NLU context, action dispatch, chat handling, mic.
  async function executeGeminiTool(call) {
    const { name, args } = call;
    if (name === "set_switch") {
      const idx = args.channel - 1;
      const action = args.state === "on" ? "turn_on" : "turn_off";
      state.busy[idx] = true;
      if (!state.editing) renderPlate();
      const res = await switchCmd(RELAY_NAMES[idx], action, state.names[idx]);
      state.busy[idx] = false;
      if (res.ok) {
        state.relays[idx] = args.state === "on";
        state.juneMemory.lastRelays = [idx];
        state.juneMemory.lastAction = action;
      }
      if (!state.editing) renderPlate();
      return res.ok
        ? { ok: true, channel: args.channel, name: state.names[idx], state: args.state }
        : { ok: false, error: res.error };
    }
    if (name === "all_off") {
      const res = await setAllRelays(false, false);
      if (res.ok) {
        state.juneMemory.lastRelays = [0, 1, 2, 3, 4, 5, 6, 7];
        state.juneMemory.lastAction = "all_off";
      }
      return res.ok
        ? { ok: true, all_switches: "off" }
        : { ok: false, error: res.message };
    }
    if (name === "get_status") {
      return {
        ok: true,
        switches: state.names.map((nm, i) => ({
          channel: i + 1,
          name: nm,
          state: state.relays[i] === true ? "on" : (state.relays[i] === false ? "off" : "unknown"),
        })),
        auto_mode: state.autoMode === true ? "on" : (state.autoMode === false ? "off" : "unknown"),
        sensors: {
          bme280: state.bmeConnected === true ? "connected" : "not connected",
          mcp23017: state.mcpConnected === true ? "connected" : "not connected",
          temperature_c: state.bmeConnected === true && isValidNum(state.temp) ? state.temp : null,
          humidity_pct: state.bmeConnected === true && isValidNum(state.hum) ? state.hum : null,
          motion: state.motion,
          mq2_voltage_v: isValidNum(state.mq2) ? state.mq2 : null,
          mq2_note: "uncalibrated indicator only, not a safety alarm, controls nothing",
        },
        active_timers: currentTimers().map((t) => ({
          channel: t.ch,
          name: state.names[t.ch - 1],
          action: t.act === 1 ? "on" : "off",
          remaining_seconds: t.rem,
        })),
      };
    }
    if (name === "set_timer") {
      const actNum = args.state === "on" ? 1 : 0;
      const res = await setTimerCmd(args.target, actNum, args.seconds);
      if (res.ok) state.juneMemory.lastTimerRelays = [args.target];
      return res.ok
        ? { ok: true, target: args.target, state: args.state, seconds: args.seconds }
        : { ok: false, error: res.error };
    }
    if (name === "cancel_timer") {
      const res = args.target === 9 ? await cancelAllTimersCmd() : await cancelTimerCmd(args.target);
      return res.ok
        ? { ok: true, target: args.target, cancelled: true }
        : { ok: false, error: res.error };
    }
    return { ok: false, error: "Tool not allowed." };
  }

  function currentTimers() {
    const elapsed = state.timersSyncedAt ? Math.floor((Date.now() - state.timersSyncedAt) / 1000) : 0;
    return state.timers
      .map((t) => ({ ch: t.ch, act: t.act, rem: Math.max(0, t.rem - elapsed) }))
      .filter((t) => t.ch >= 1 && t.ch <= 8 && t.rem > 0);
  }

  function buildNluCtx() {
    return {
      names: state.names,
      relays: state.relays,
      autoMode: state.autoMode,
      bmeConnected: state.bmeConnected,
      mcpConnected: state.mcpConnected,
      temp: state.temp,
      hum: state.hum,
      press: state.press,
      mq2: state.mq2,
      motion: state.motion,
      rssi: state.rssi,
      timers: currentTimers(),
      memory: state.juneMemory,
      // B12: prefer the ESP32's SNTP clock while it is fresh (the firmware
      // republishes Routine State every minute when idle), so a wrong phone
      // clock does not give a wrong time answer.
      now: (() => {
        const d = new Date();
        if (state.timeSynced === true && state.nodeClock && Date.now() - state.routineStateAt < 120000) {
          NLU.applyNodeClock(d, state.nodeClock);
        }
        return d;
      })(),
      memories: state.memories.map((m) => m && m.text ? m.text : "").filter(Boolean),
      routines: state.routines,
      runningRoutine: state.routineRunning,
    };
  }

  async function executeActions(actions) {
    const succeeded = [];
    const failed = [];
    const okRelays = [];
    let memBlocked = null;
    for (const a of actions) {
      if (a.type === "switch") {
        state.busy[a.idx] = true;
        if (!state.editing) renderPlate();
        const r = await switchCmd(RELAY_NAMES[a.idx], a.action, state.names[a.idx]);
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.relays[a.idx] === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent(RELAY_NAMES[a.idx])}`);
                const fd = await fr.json();
                state.relays[a.idx] = Boolean(fd.value);
              } catch {}
            } else {
              state.relays[a.idx] = !state.relays[a.idx];
            }
          } else {
            state.relays[a.idx] = a.action === "turn_on";
          }
          succeeded.push(state.names[a.idx]);
          okRelays.push(a.idx);
        } else {
          failed.push(r.error);
        }
        state.busy[a.idx] = false;
        if (!state.editing) renderPlate();
      } else if (a.type === "all_switches") {
        const r = await setAllRelays(a.action === "turn_on", false);
        if (r.ok) succeeded.push("all switches");
        else failed.push(r.message);
      } else if (a.type === "auto_mode") {
        const r = await switchCmd(ENTITY.autoMode, a.action, ENTITY.autoMode);
        if (r.ok) {
          if (a.action === "toggle") {
            if (state.autoMode === null) {
              try {
                const fr = await apiFetch(`/switch/${encodeURIComponent(ENTITY.autoMode)}`);
                const fd = await fr.json();
                state.autoMode = Boolean(fd.value);
              } catch {}
            } else {
              state.autoMode = !state.autoMode;
            }
          } else {
            state.autoMode = a.action === "turn_on";
          }
          succeeded.push(ENTITY.autoMode);
          renderTelemetry();
        } else {
          failed.push(r.error);
        }
      } else if (a.type === "timer_set") {
        const r = await setTimerCmd(a.target, a.action, a.seconds);
        if (r.ok) succeeded.push("timer");
        else failed.push(r.error);
      } else if (a.type === "timer_cancel") {
        const r = await cancelTimerCmd(a.target);
        if (r.ok) succeeded.push("timer cancel");
        else failed.push(r.error);
      } else if (a.type === "timer_cancel_all") {
        const r = await cancelAllTimersCmd();
        if (r.ok) succeeded.push("cancel all timers");
        else failed.push(r.error);
      } else if (a.type === "memory_add") {
        const res = memory.add(a.text);
        if (res.ok) {
          state.memories = res.list;
          renderMemoryList();
          updateMemoryCount();
          succeeded.push("memory");
        } else {
          memBlocked = res.reason === "secret" ? "secret" : res.reason;
          failed.push(res.reason === "secret" ? "That looks like a password or key, so I won't store it."
            : res.reason === "full" ? "My memory is full. Delete something first."
            : (res.error || "Couldn't save that memory."));
        }
      } else if (a.type === "memory_del") {
        const res = memory.removeAt(a.idx);
        if (res.ok) {
          state.memories = res.list;
          renderMemoryList();
          updateMemoryCount();
          succeeded.push("memory");
        } else {
          failed.push("Couldn't delete that memory.");
        }
      } else if (a.type === "memory_del_last") {
        const res = memory.removeLast();
        if (res.ok) {
          state.memories = res.list;
          renderMemoryList();
          updateMemoryCount();
          succeeded.push("memory");
        } else {
          failed.push("Nothing to forget.");
        }
      } else if (a.type === "routine_save") {
        try {
          await setTextRaw(`Routine Slot ${a.slot + 1}`, a.encoded);
          state.routineSlots[a.slot] = a.encoded;
          state.routines[a.slot] = NLU.decodeRoutine(a.encoded);
          renderRoutines();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not save the routine: ${err.message}`);
        }
      } else if (a.type === "routine_delete") {
        try {
          await setTextRaw(`Routine Slot ${a.slot + 1}`, "");
          state.routineSlots[a.slot] = "";
          state.routines[a.slot] = null;
          renderRoutines();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not delete the routine: ${err.message}`);
        }
      } else if (a.type === "routine_run") {
        try {
          await apiFetch(BUTTON_URL.run(a.slot), { method: "POST", body: "" });
          clearError();
          succeeded.push("routine");
        } catch (err) {
          failed.push(`Could not start the routine: ${err.message}`);
        }
      } else if (a.type === "routine_stop") {
        try {
          await apiFetch(BUTTON_URL.stop, { method: "POST", body: "" });
          clearError();
          succeeded.push("routine stop");
        } catch (err) {
          failed.push(`Could not stop the routine: ${err.message}`);
        }
      }
    }
    return { succeeded, failed, okRelays, memBlocked };
  }

  function replyBot(text, confirmLabel, cancelLabel, lang) {
    let speakIt = true;
    let langTag = null;
    if (lang === "hi" || lang === "bn") {
      langTag = lang === "hi" ? "hi-IN" : "bn-IN";
      if (voice.hasVoiceFor && !voice.hasVoiceFor(langTag)) {
        text = `${text} ${Lang.voiceNote(lang)}`;
        speakIt = false;
        langTag = null;
      }
    }
    addMsg("bot", text, confirmLabel, false, true, cancelLabel || "Cancel");
    if (speakIt) voice.speak(text, false, langTag);
  }

  async function handleJune(raw, fromConfirmBtn = false) {
    const msg = String(raw || "").trim().slice(0, 320);
    if (!msg) return;
    voice.stop();
    disableAllConfirmButtons();
    if (!fromConfirmBtn) addMsg("user", msg, "", false, true);

    const prevMemory = state.juneMemory;
    const ctx = buildNluCtx();
    const routed = Lang && Lang.route ? Lang.route(msg, ctx) : { lang: "en", text: msg, meta: null };
    const isNonEn = routed.lang === "hi" || routed.lang === "bn";
    let out = null;
    if (routed.text) out = NLU.process(routed.text, ctx);

    if ((!out || !out.handled) && gemini.hasKey()) {
      state.juneMemory = { ...prevMemory, pendingConfirm: null };
      const thinkingBox = appendMsgDom("bot", routed.lang === "bn" ? "ভাবছি…" : (routed.lang === "hi" ? "सोच रही हूँ…" : "Thinking…"));
      const aiRes = await gemini.chat(msg, ctx, executeGeminiTool);
      if (thinkingBox && thinkingBox.parentNode) thinkingBox.parentNode.removeChild(thinkingBox);
      syncAiControls();
      let confirmLabel = "";
      let cancelLabel = "Cancel";
      if (aiRes.needsConfirmation) {
        state.juneMemory.pendingConfirm = {
          ...aiRes.needsConfirmation,
          expiresAt: Date.now() + 60000,
        };
        confirmLabel = aiRes.needsConfirmation.type === "timer_all_on"
          ? "Schedule all 8 on"
          : "Turn all 8 on";
      }
      replyBot(aiRes.reply || "I couldn't get a reply right now.", confirmLabel, cancelLabel, routed.lang);
      return;
    }

    if (!out) {
      // Input that translated to nothing ("karo" alone): reply with the
      // localized fallback instead of an empty bubble (B8). handled:false
      // makes Lang.render produce its "fb" message in the routed language.
      const rr = Lang.render({ handled: false, actions: [], memory: ctx.memory }, {}, ctx, routed.lang);
      replyBot(rr.text || "I didn't catch that. Try light on or status.", "", "Cancel", routed.lang);
      return;
    }

    if (isNonEn && routed.meta && routed.meta.memTextRaw) {
      (out.actions || []).forEach((a) => {
        if (a && a.type === "memory_add") a.text = routed.meta.memTextRaw;
      });
    }

    if (out.actions && out.actions.length > 0) {
      const { succeeded, failed, okRelays, memBlocked } = await executeActions(out.actions);
      if (memBlocked === "secret") {
        state.juneMemory = out.memory;
        replyBot(isNonEn ? Lang.secretRefusal(routed.lang) : "I won't store passwords or keys in my memory.", "", "Cancel", routed.lang);
        return;
      }
      if (failed.length > 0) {
        if (succeeded.length > 0) {
          state.juneMemory = {
            ...out.memory,
            lastRelays: okRelays.length ? okRelays : prevMemory.lastRelays,
          };
          addMsg("bot", `Done for ${succeeded.join(", ")}. Something else failed. ${failed[0]}`);
        } else {
          state.juneMemory = { ...prevMemory, pendingConfirm: null };
          addMsg("bot", `Nothing changed. ${failed[0]}`);
        }
        return;
      }
    }
    state.juneMemory = out.memory;
    if (isNonEn) {
      const rr = Lang.render(out, routed.meta || {}, ctx, routed.lang);
      replyBot(rr.text, rr.confirmLabel, rr.cancelLabel || "Cancel", routed.lang);
    } else {
      const reply = !out.handled && !gemini.hasKey()
        ? `${out.reply} Add a Gemini key in Settings to chat about anything.`
        : out.reply;
      replyBot(reply, out.needsConfirmation ? (out.confirmLabel || "Turn all 8 on") : "", "Cancel", "en");
    }
  }

  function setupMic() {
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!window.isSecureContext || !SpeechRec) return;
    const micBtn = $("micBtn");
    micBtn.classList.remove("hidden");
    const rec = new SpeechRec();
    rec.lang = "en-IN";
    rec.interimResults = false;
    rec.maxAlternatives = 1;
    let listening = false;
    rec.onstart = () => { voice.stop(); listening = true; micBtn.classList.add("listening"); micBtn.textContent = "Stop"; };
    rec.onend = () => { listening = false; micBtn.classList.remove("listening"); micBtn.textContent = "Mic"; };
    rec.onerror = () => { showToast("Use keyboard mic for voice typing", "err"); };
    rec.onresult = (ev) => {
      const tr = ev.results && ev.results[0] && ev.results[0][0] ? ev.results[0][0].transcript : "";
      if (tr) handleJune(tr);
    };
    micBtn.addEventListener("click", () => {
      if (listening) rec.stop();
      else {
        try { rec.start(); } catch {}
      }
    });
  }

// Event wiring: every listener. Nothing renders here; actions are called and renderers re-run.
  function openSettings() {
    state.draftNames = [...state.names];
    state.draftHidden = [...state.hidden];
    renderSwitchEditor();
    syncVoiceControls();
    syncAiControls();
    updateHistCount();
    renderRoutines();
    renderMemoryList();
    updateMemoryCount();
    syncDataSourcesInputs();
    renderDataSourcesSettings();
    renderWifiSettings();
    wifiMgr.refreshStatus();
    refreshUpdateStatus();
    $("settingsBackdrop").classList.add("open");
  }

  function closeSettings() {
    $("settingsBackdrop").classList.remove("open");
  }

  function wireEvents() {
    // Room Plate controls (unchanged behavior; Rename now saves to ESP32 NVS)
    $("themeBtn").addEventListener("click", () => setTheme(state.theme === "light" ? "dark" : "light", true));
    $("editNamesBtn").addEventListener("click", async () => {
      if (!state.editing) {
        state.draftNames = [...state.names];
        state.editing = true;
        renderPlate();
      } else {
        state.editing = false;
        await saveSwitchesToEsp(state.draftNames, state.hidden);
      }
    });
    $("resetNamesBtn").addEventListener("click", async () => {
      state.editing = false;
      await saveSwitchesToEsp(DEFAULT_NAMES, state.hidden);
    });
    $("autoToggle").addEventListener("click", async () => {
      const action = state.autoMode === true ? "turn_off" : "turn_on";
      const res = await switchCmd(ENTITY.autoMode, action, ENTITY.autoMode);
      if (res.ok) {
        state.autoMode = action === "turn_on";
        renderTelemetry();
      }
    });
    $("cancelAllTimersBtn").addEventListener("click", async () => {
      const res = await cancelAllTimersCmd();
      if (!res.ok) showError(res.error);
    });
    $("juneTimerCancel").addEventListener("click", async () => {
      const ch = Number($("juneTimerCancel").dataset.ch || "0");
      const res = ch === 9 ? await cancelAllTimersCmd() : await cancelTimerCmd(ch);
      if (res.ok) showToast("Timer cancelled", "ok");
    });
    $("detailsToggle").addEventListener("click", () => {
      const open = $("detailsBody").classList.toggle("open");
      $("detailsArrow").textContent = open ? "−" : "+";
    });
    $("allOffBtn").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(false, true);
    });
    $("allOnBtn").addEventListener("click", () => $("allOnConfirm").classList.add("show"));
    $("allOnCancel").addEventListener("click", () => $("allOnConfirm").classList.remove("show"));
    $("allOnYes").addEventListener("click", () => {
      $("allOnConfirm").classList.remove("show");
      setAllRelays(true, true);
    });
    $("errClose").addEventListener("click", clearError);
    $("authBtn").addEventListener("click", () => {
      showToast("Protected by Ryvo login", "ok");
    });

    // Unified Settings sheet
    $("openSettingsBtn").addEventListener("click", openSettings);
    $("closeSettingsBtn").addEventListener("click", closeSettings);
    $("settingsBackdrop").addEventListener("click", (e) => {
      if (e.target === $("settingsBackdrop")) closeSettings();
    });
    initUpdateUi();
    $("saveSwitchesBtn").addEventListener("click", () => saveSwitchesToEsp(state.draftNames, state.draftHidden));
    $("resetSwitchesBtn").addEventListener("click", async () => {
      state.draftNames = [...DEFAULT_NAMES];
      state.draftHidden = Array(8).fill(false);
      renderSwitchEditor();
      await saveSwitchesToEsp(state.draftNames, state.draftHidden);
    });
    $("segLight").addEventListener("click", () => setTheme("light", true));
    $("segDark").addEventListener("click", () => setTheme("dark", true));

    // Voice controls
    $("speakToggle").addEventListener("click", () => {
      const nextMuted = !voice.getPrefs().muted;
      voice.setPrefs({ muted: nextMuted });
      updateSpeakToggle();
      verifyVoiceSaved();
    });
    $("voiceSelect").addEventListener("change", () => {
      voice.setPrefs({ voiceURI: $("voiceSelect").value });
      populateVoices();
      verifyVoiceSaved();
    });
    $("rateSlider").addEventListener("input", () => {
      const r = Number($("rateSlider").value);
      $("rateReadout").textContent = r.toFixed(2) + "×";
      voice.setPrefs({ rate: r });
    });
    $("rateSlider").addEventListener("change", verifyVoiceSaved);
    $("pitchSlider").addEventListener("input", () => {
      const p = Number($("pitchSlider").value);
      $("pitchReadout").textContent = p.toFixed(2);
      voice.setPrefs({ pitch: p });
    });
    $("pitchSlider").addEventListener("change", verifyVoiceSaved);
    $("previewVoiceBtn").addEventListener("click", () => voice.preview());
    $("stopSpeechBtn").addEventListener("click", () => voice.stop());
    voice.onVoicesChange(populateVoices);

    // AI controls
    $("aiSaveBtn").addEventListener("click", () => {
      const k = $("aiKeyInput").value.trim();
      const savedModel = gemini.setModel($("aiModelInput").value);
      $("aiModelInput").value = savedModel;
      const modelErr = gemini.getLastStorageError();
      if (k) {
        const ok = gemini.setKey(k);
        if (ok) {
          $("aiKeyInput").value = "";
          $("aiNote").textContent = "Key saved in this browser. Calls go straight to Google over HTTPS.";
          showToast("Saved in this browser", "ok");
        } else {
          $("aiNote").textContent = gemini.getLastStorageError() || "Couldn't save API key.";
          showToast("Couldn't save key", "err");
        }
      } else if (modelErr) {
        $("aiNote").textContent = modelErr;
        showToast("Couldn't save model", "err");
      } else {
        $("aiNote").textContent = gemini.hasKey()
          ? `Model saved (${savedModel}).`
          : "Paste a Gemini API key to turn on AI chat.";
        showToast("Saved", "ok");
      }
      syncAiControls();
    });
    $("aiRemoveBtn").addEventListener("click", () => {
      const ok = gemini.removeKey();
      $("aiKeyInput").value = "";
      $("aiNote").textContent = ok
        ? "API key removed from this browser."
        : (gemini.getLastStorageError() || "Couldn't remove key.");
      showToast(ok ? "Key removed" : "Couldn't remove key", ok ? "ok" : "err");
      syncAiControls();
    });

    // Routines controls
    $("rtNewBtn").addEventListener("click", () => {
      if (state.routines.every((r) => r)) {
        showToast("All 6 routine slots are full. Delete one first.", "err");
        return;
      }
      openRtEditor(-1);
    });
    $("rtAddStepBtn").addEventListener("click", () => {
      if (state.rtDraft && state.rtDraft.steps.length < 16) {
        state.rtDraft.steps.push({ kind: "switch", ch: 1, act: 0 });
        renderRtForm();
      } else if (state.rtDraft) {
        showToast("Keep it to 16 steps or fewer", "err");
      }
    });
    $("rtSaveBtn").addEventListener("click", () => saveRtEditor());
    $("rtCancelBtn").addEventListener("click", () => closeRtEditor());
    $("rtNameInput").addEventListener("input", () => {
      if (state.rtDraft) state.rtDraft.name = $("rtNameInput").value;
    });
    $("rtSchedToggle").addEventListener("click", () => {
      if (!state.rtDraft) return;
      state.rtDraft.sched.on = !state.rtDraft.sched.on;
      renderRtForm();
    });
    $("rtTimeInput").addEventListener("input", () => {
      if (state.rtDraft) state.rtDraft.sched.time = $("rtTimeInput").value || "22:00";
    });
    $("rtStopBtn").addEventListener("click", async () => {
      try {
        await apiFetch(BUTTON_URL.stop, { method: "POST", body: "" });
        clearError();
        showToast("Routine stopped", "ok");
      } catch (err) {
        showError(`Could not stop the routine: ${err.message}`);
      }
    });

    // June's memory controls
    $("memAddBtn").addEventListener("click", () => addMemoryFromInput());
    $("memInput").addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        addMemoryFromInput();
      }
    });

    // Data Sources controls (browser-local preferences + phone weather)
    const saveManualLocation = async () => {
      const res = sources.setLocation($("dsLat").value, $("dsLon").value, "manual");
      if (!res.ok) {
        showToast(res.error || "Invalid coordinates", "err");
        renderDataSourcesSettings();
        return;
      }
      syncDataSourcesInputs();
      renderTelemetry();
      renderDataSourcesSettings();
      showToast("Location saved", "ok");
      if (res.changed || !sources.getStatus().isFresh) {
        await refreshWeatherNow(true);
      }
    };
    $("dsLocSaveBtn").addEventListener("click", saveManualLocation);
    $("dsLat").addEventListener("keydown", (e) => {
      if (e.key === "Enter") { e.preventDefault(); saveManualLocation(); }
    });
    $("dsLon").addEventListener("keydown", (e) => {
      if (e.key === "Enter") { e.preventDefault(); saveManualLocation(); }
    });
    $("dsGeoBtn").addEventListener("click", () => requestWeatherLocation());
    $("dsRefreshBtn").addEventListener("click", () => refreshWeatherNow(true));
    $("dsClearBtn").addEventListener("click", () => {
      const res = sources.clearLocation();
      syncDataSourcesInputs();
      renderTelemetry();
      renderDataSourcesSettings();
      showToast(res.ok ? "Location cleared" : (res.error || "Couldn't clear location"), res.ok ? "ok" : "err");
    });

    // Connectivity -> Wi-Fi controls (never store password in localStorage or state)
    $("connToggle").addEventListener("click", () => {
      const open = $("wifiPanel").classList.toggle("open");
      $("connToggle").setAttribute("aria-expanded", String(open));
      $("connArrow").textContent = open ? "−" : "+";
      if (open) {
        renderWifiSettings();
        wifiMgr.refreshStatus();
      }
    });
    $("wifiScanBtn").addEventListener("click", () => wifiMgr.startScan());
    $("wifiRefreshBtn").addEventListener("click", () => wifiMgr.refreshStatus());
    $("wifiCancelBtn").addEventListener("click", () => wifiMgr.cancel());
    $("wifiPwToggle").addEventListener("click", () => {
      const inp = $("wifiPassInput");
      const show = inp.type === "password";
      inp.type = show ? "text" : "password";
      $("wifiPwToggle").textContent = show ? "Hide" : "Show";
    });
    $("wifiSsidInput").addEventListener("input", () => {
      wifiSelectedLock = false;
    });
    $("wifiConnectBtn").addEventListener("click", async () => {
      const ssid = $("wifiSsidInput").value;
      const password = $("wifiPassInput").value;
      const hidden = $("wifiHiddenChk").checked;
      // Clear password field immediately after reading so credentials do not linger in the DOM.
      $("wifiPassInput").value = "";
      $("wifiPassInput").type = "password";
      $("wifiPwToggle").textContent = "Show";
      const res = await wifiMgr.connect({ ssid, password, hidden, lock: wifiSelectedLock });
      if (res && res.ok) {
        showToast("Wi-Fi connected & saved", "ok");
      } else if (res && res.error && !res.recoveryHint) {
        showToast(res.message || "Wi-Fi connection failed", "err");
      }
    });

    // Clear chat history
    $("clearChatBtn").addEventListener("click", () => {
      state.chatHistory = [];
      gemini.clearHistory();
      try {
        localStorage.removeItem(CHAT_KEY);
        updateHistCount();
        renderChatHistory();
        showToast("Chat cleared", "ok");
      } catch {
        showToast("Couldn't clear saved chat", "err");
      }
    });

    // Composer
    $("chatSend").addEventListener("click", () => {
      const v = $("chatInput").value;
      $("chatInput").value = "";
      handleJune(v);
    });
    $("chatInput").addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        const v = $("chatInput").value;
        $("chatInput").value = "";
        handleJune(v);
      }
    });

    // Mobile view switch
    function setView(v) {
      state.view = v;
      $("tabRoom").classList.toggle("active", v === "room");
      $("tabJune").classList.toggle("active", v === "june");
      $("roomPane").classList.toggle("hidden-pane", v !== "room");
      $("junePane").classList.toggle("hidden-pane", v !== "june");
      if (v === "june") {
        $("chatLog").scrollTop = $("chatLog").scrollHeight;
      }
    }
    $("tabRoom").addEventListener("click", () => setView("room"));
    $("tabJune").addEventListener("click", () => setView("june"));
  }

// Boot: build, wire, then keep the connection honest (staleness poll + revival hooks).
  function start() {
    buildUI();
    setTheme(state.theme, false);
    syncVoiceControls();
    syncAiControls();
    renderTelemetry();
    renderPlate();
    renderTimers();
    renderChatHistory();
    wireEvents();
    setupMic();
    startSSE();

    setTimeout(() => {
      if (!state.gotAnyState) sequentialFallbackRefresh();
    }, FALLBACK_FIRST_WAIT_MS);

    maybeRefreshWeather();
    setInterval(maybeRefreshWeather, WEATHER_POLL_MS);

    setInterval(() => {
      if (state.timers.length > 0) renderTimers();
    }, TIMER_RENDER_MS);

    setInterval(() => {
      if (state.lastSeen && Date.now() - state.lastSeen > SSE_STALE_MS) {
        setConn("offline", "Connection lost");
        // A zombie stream never fires onerror; recreate it while visible (R1).
        if (document.visibilityState === "visible") kickConnection();
      }
    }, STALE_POLL_MS);

    // Phone unlock / tab return: the stream is often dead without any error.
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible") reviveIfStale();
    });
    // Network came back (e.g. Wi-Fi re-associated after being away).
    window.addEventListener("online", () => {
      state.lastSeen = 0;
      kickConnection();
      sequentialFallbackRefresh();
      maybeRefreshWeather();
    });
    // Page restored from the back/forward cache (typical lock-then-return).
    window.addEventListener("pageshow", (e) => {
      if (e.persisted) {
        state.lastSeen = 0;
        kickConnection();
        sequentialFallbackRefresh();
      }
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();
