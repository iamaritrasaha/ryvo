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
fb:"Try a switch, sensor, or timer.|Not sure what you mean.|Try light on or status."
};
const SIT=[
[/\b(?:good ?night|going to (?:sleep|bed)|bedtime|sleep time|i'?m sleepy)\b/,-1,"turn_off","sleep"],
[/\b(?:leaving the room|heading out|going out|i'?m leaving)\b/,-1,"turn_off","leave"],
[/\b(?:(?:dark|dim) in here|(?:too|so|really|very) dark|it(?:'s|s| is) dark|can'?t see|cannot see)\b/,0,"turn_on","on"],
[/\b(?:(?:too|so|really) bright|blinding)\b/,0,"turn_off","off"],
[/\b(?:(?:hot|warm) in here|(?:too|so|really) (?:hot|warm)|it(?:'s|s| is) (?:hot|warm)|stuffy|need air)\b/,1,"turn_on","on"],
[/\b(?:cold in here|(?:too|so|really) cold|it(?:'s|s| is) cold|chilly|freezing)\b/,1,"turn_off","off"]
];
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
Object.keys(by).sort((a,b)=>b.length-a.length).forEach(k=>{const r=R(`\\b${k.replace(/[.*+?^${}()|[\]\\]/g,"\\$&")}\\b`,"g");for(let m;(m=r.exec(w));){by[k].length>1?ab={t:"n",n:ns[by[k][0]],c:by[k]}:xs.push(by[k][0]);w=w.slice(0,m.index)+sp(m[0].length)+w.slice(m.index+m[0].length);r.lastIndex=m.index+m[0].length}});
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
const cls=splitC(st),neg={},sitU=[];let pNeg=0;
for(let i=0;i<cls.length;i++){
const rc=cls[i].t,sep=i?cls[i-1].s:"",c=trm(rc.replace(/^(?:please|kindly|just|actually|instead|and|or) /g,"").replace(/ please$/,"")),h=r=>r.test(c);if(!c)continue;
if(pNeg&&(sep==="and"||sep==="or")&&!/\b(?:just|instead|only|actually)\b/.test(rc)&&!h(R_NEG)){const t=resT(c,ns);t.xs.forEach(x=>neg[x]=1);say(t.xs.length?`Leaving ${nof(t.xs,ns)} alone too.`:"Leaving that alone too.");continue}
if(h(R_NEG)){pNeg=1;const nt=resT(c,ns);if(nt.all)P("negA");else if(h(/\bauto(?:matic)? ?mode\b/))say("Leaving auto mode as is.");else if(nt.xs.length){nt.xs.forEach(x=>neg[x]=1);const x=nt.xs[0];say(pick(mem,"neg1",{n:nof(nt.xs,ns)})+(nt.xs.length===1&&(h(/\bkeep\b.*\bon\b/)&&rl[x]===false?" It is off.":h(/\bleave\b.*\boff\b/)&&rl[x]===true?" It is on.":"")))}else say("Leaving that alone.");continue}
pNeg=0;
if(h(/^(?:hi|hello|hey|yo|greetings|good (?:morning|afternoon|evening)|how are you|what'?s up)(?: there)?$/)){const m=/(morning|afternoon|evening)/.exec(c);m?P("tod",{g:m[1],G:m[1][0].toUpperCase()+m[1].slice(1)}):P(h(/how/)?"howru":"greet");continue}
if(h(/^(?:thanks|thank you|awesome|cool|great)(?: june)?$/)){P("thanks");continue}
if(h(/\b(?:help|what can you do|commands|examples)\b/)){say("Speak naturally, chain actions, say turn it off for context, set timers, check sensors, or use negations like do not touch the light. I ask before turning all eight on.");continue}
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
if(act){if(tgt.all){act==="turn_on"?say(askAll("all_on")):act==="turn_off"?(aSw("turn_off"),sL(ALL,"all_off"),P("allOff")):say("I can turn all off or ask before all on.");continue}const ef=tgt.xs.length?tgt.xs:tgt.pro?mem.lastRelays:[];if(!ef.length){P("which",{v:act.replace("_"," ")});continue}ef.forEach(x=>sw(x,act));sL(ef,act);const e=tgt.ex.length?` except ${nof(tgt.ex,ns)}`:"",n=tgt.ex.length&&ef.length===8-tgt.ex.length?"everything":nof(ef,ns);act==="toggle"?(ef.length===1&&rl[ef[0]]!==null?P("tog",{n,w:rl[ef[0]]?"off":"on"}):say(`Toggling ${n}.`)):P(act==="turn_on"?"on":"off",{n,e});continue}
if(tgt.xs.length){mem.lastRelays=[...tgt.xs];say(`Turn ${nof(tgt.xs,ns)} on or off?`);continue}
P("fb");fbHit=true;
}
const t1=a=>a.type==="switch"&&(a.action==="turn_on"||(a.action==="toggle"&&rl[a.idx]!==true));
if(Object.keys(neg).length&&sitU.length){const sup=sitU.filter(u=>neg[u.idx]);if(sup.length){actions=actions.filter(a=>!(a.type==="switch"&&neg[a.idx]&&sup.some(u=>u.idx===a.idx&&u.action===a.action)));sup.forEach(u=>rep[u.repIdx]=`Leaving ${ns[u.idx]} alone.`);mem.lastRelays=mem.lastRelays.filter(x=>!neg[x])}}
const tmOn=actions.filter(a=>a.type==="timer_set"&&a.action===1),tmSet=new Set();tmOn.forEach(a=>a.target===9?ALL.forEach(x=>tmSet.add(x)):tmSet.add(a.target-1));
if(needsConfirmation){actions=[];const p=mem.pendingConfirm;rep=[p&&p.type==="timer_all_on"?`Confirm all eight on in ${formatDuration(p.seconds)}?`:pick(mem,"askOn")]}else if(new Set(actions.filter(t1).map(a=>a.idx)).size===8){actions=[];rep=[askAll("all_on")]}else if(tmSet.size===8){actions=[];rep=[askAll("timer_all_on",tmOn[0].seconds)]}
return done(undefined,!(fbHit&&rep.length===1&&!actions.length&&!needsConfirmation));
}
G.RyvoNLU={process,createMemory,parseDuration,formatDuration};
})(typeof globalThis!=="undefined"?globalThis:window);
